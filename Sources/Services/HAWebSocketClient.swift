//
//  HAWebSocketClient.swift
//  HomeAssistantTV
//
//  Home Assistant WebSocket API client built on URLSessionWebSocketTask.
//  Handles auth handshake, registry fetches, state_changed subscription,
//  ping keep-alive and exponential-backoff reconnect.
//

import Foundation

/// Connection lifecycle state exposed to the UI.
enum HAConnectionState: Equatable {
    case disconnected
    case connecting
    case authenticating
    case connected
    case reconnecting
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    /// Short localized status label.
    var displayText: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中…"
        case .authenticating: return "认证中…"
        case .connected: return "已连接"
        case .reconnecting: return "重连中…"
        case .failed(let msg): return "连接失败：\(msg)"
        }
    }
}

/// WebSocket client that speaks the Home Assistant WS protocol.
///
/// All callbacks are delivered on the main actor so consumers (AppStore) can
/// mutate UI state safely.
@MainActor
final class HAWebSocketClient: NSObject {
    // MARK: Callbacks

    /// Fired whenever the connection state changes.
    var onStateChange: ((HAConnectionState) -> Void)?
    /// Fired with the initial full state list (from get_states).
    var onStates: (([HAEntity]) -> Void)?
    /// Fired for a single state change event.
    var onStateChanged: ((HAEntity) -> Void)?
    /// Fired when the area registry loads.
    var onAreas: (([HAArea]) -> Void)?
    /// Fired when the entity registry loads (for area/disabled/hidden filtering).
    var onEntityRegistry: (([HAEntityRegistryEntry]) -> Void)?
    /// Fired when the device registry loads (for device -> area resolution).
    var onDevices: (([HADeviceEntry]) -> Void)?

    // MARK: State

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var config: ServerConfig?
    private(set) var connectionState: HAConnectionState = .disconnected {
        didSet { onStateChange?(connectionState) }
    }

    /// In-flight request ids awaiting a `result`, keyed by id -> completion.
    private var pending: [Int: (HAWebSocketMessage) -> Void] = [:]
    private var nextId = 1

    /// Reconnect bookkeeping.
    private var reconnectAttempt = 0
    private var reconnectWorkItem: DispatchWorkItem?
    private var pingTimer: Timer?
    private var manuallyClosed = false
    private var receiveLoopActive = false

    private let maxBackoff: TimeInterval = 30
    private let pingInterval: TimeInterval = 25

    // MARK: - Public API

    /// Begin connecting to the given configuration.
    func connect(config: ServerConfig) {
        self.config = config
        self.manuallyClosed = false
        self.reconnectAttempt = 0
        openSocket()
    }

    /// Cleanly shut the socket down and stop reconnecting.
    func disconnect() {
        manuallyClosed = true
        cancelReconnect()
        stopPing()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        receiveLoopActive = false
        pending.removeAll()
        connectionState = .disconnected
    }

    // MARK: - Socket lifecycle

    private func openSocket() {
        guard let config = config, let url = config.websocketURL else {
            connectionState = .failed("无效的 WebSocket 地址")
            return
        }

        connectionState = (reconnectAttempt == 0) ? .connecting : .reconnecting

        // Tear down any previous session to avoid accumulating URLSession leaks on reconnect.
        session?.invalidateAndCancel()
        session = nil

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 20
        let newSession = URLSession(configuration: sessionConfig, delegate: self, delegateQueue: nil)
        session = newSession

        let wsTask = newSession.webSocketTask(with: url)
        // Home Assistant sends large frames: get_states (~1.17 MB) and
        // entity_registry (~1.96 MB) both exceed the default 1 MB receive
        // limit, which would otherwise silently close the socket. Raise it to 32 MB.
        wsTask.maximumMessageSize = 32 * 1024 * 1024
        task = wsTask
        receiveLoopActive = true
        wsTask.resume()
        receiveLoop()
    }

    private func receiveLoop() {
        guard let task = task else { return }
        task.receive { [weak self] result in
            guard let self = self else { return }
            Task { @MainActor in
                switch result {
                case .success(let message):
                    self.handleIncoming(message)
                    if self.receiveLoopActive { self.receiveLoop() }
                case .failure(let error):
                    self.handleDisconnect(reason: error.localizedDescription)
                }
            }
        }
    }

    private func handleIncoming(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let d):
            data = d
        @unknown default:
            return
        }

        guard let decoded = try? JSONDecoder().decode(HAWebSocketMessage.self, from: data) else {
            return
        }
        dispatch(decoded)
    }

    private func dispatch(_ message: HAWebSocketMessage) {
        switch message.type {
        case "auth_required":
            guard let token = config?.token else { return }
            connectionState = .authenticating
            sendJSON(HAOutboundMessage.auth(token: token))

        case "auth_ok":
            connectionState = .connected
            reconnectAttempt = 0
            startPing()
            bootstrap()

        case "auth_invalid":
            connectionState = .failed(message.message ?? "认证失败")
            manuallyClosed = true
            task?.cancel(with: .normalClosure, reason: nil)

        case "result":
            if let id = message.id, let completion = pending.removeValue(forKey: id) {
                completion(message)
            }

        case "event":
            if let data = message.event?.data,
               let newState = data.newState {
                onStateChanged?(newState)
            }

        case "pong":
            break

        default:
            break
        }
    }

    // MARK: - Bootstrap subscribes

    private func bootstrap() {
        request(type: "get_states") { [weak self] message in
            guard let self = self else { return }
            if let states = message.decodeStates() {
                self.onStates?(states)
            }
        }

        request(type: "config/area_registry/list") { [weak self] message in
            guard let self = self else { return }
            if let areas = message.decodeAreas() {
                self.onAreas?(areas)
            }
        }

        request(type: "config/entity_registry/list") { [weak self] message in
            guard let self = self else { return }
            if let entries = message.decodeEntityRegistry() {
                self.onEntityRegistry?(entries)
            }
        }

        request(type: "config/device_registry/list") { [weak self] message in
            guard let self = self else { return }
            if let devices = message.decodeDevices() {
                self.onDevices?(devices)
            }
        }

        requestSubscribeStateChanged()
    }

    private func requestSubscribeStateChanged() {
        let id = allocateId()
        let frame = HAOutboundMessage.subscribeStateChanged(id: id)
        pending[id] = { _ in }
        sendJSON(frame)
    }

    /// Send a request frame and register a one-shot completion keyed by id.
    private func request(type: String, completion: @escaping (HAWebSocketMessage) -> Void) {
        let id = allocateId()
        pending[id] = completion
        sendJSON(HAOutboundMessage.request(id: id, type: type))
    }

    private func allocateId() -> Int {
        let id = nextId
        nextId += 1
        return id
    }

    private func sendJSON(_ dict: [String: Any]) {
        guard
            let task = task,
            let data = try? JSONSerialization.data(withJSONObject: dict),
            let text = String(data: data, encoding: .utf8)
        else { return }
        task.send(.string(text)) { [weak self] error in
            guard let error = error else { return }
            Task { @MainActor in
                self?.handleDisconnect(reason: error.localizedDescription)
            }
        }
    }

    // MARK: - Ping keep-alive

    private func startPing() {
        stopPing()
        let timer = Timer.scheduledTimer(withTimeInterval: pingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let task = self.task else { return }
                task.sendPing { error in
                    if error != nil {
                        Task { @MainActor in
                            self.handleDisconnect(reason: "ping timeout")
                        }
                    }
                }
            }
        }
        pingTimer = timer
    }

    private func stopPing() {
        pingTimer?.invalidate()
        pingTimer = nil
    }

    // MARK: - Reconnect

    private func handleDisconnect(reason: String) {
        guard !manuallyClosed else { return }
        stopPing()
        receiveLoopActive = false
        task?.cancel(with: .abnormalClosure, reason: nil)
        task = nil
        pending.removeAll()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        cancelReconnect()
        let delay = backoffDelay(attempt: reconnectAttempt)
        reconnectAttempt += 1
        connectionState = .reconnecting
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.manuallyClosed else { return }
            self.openSocket()
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 2s -> 4s -> 8s -> 16s, capped at 30s.
    private func backoffDelay(attempt: Int) -> TimeInterval {
        let base = pow(2.0, Double(attempt)) * 2.0  // 2,4,8,16...
        return min(base, maxBackoff)
    }

    private func cancelReconnect() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
    }
}

// MARK: - URLSessionWebSocketDelegate

extension HAWebSocketClient: URLSessionWebSocketDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        // First frame (auth_required) will arrive via the receive loop.
    }

    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        Task { @MainActor in
            self.handleDisconnect(reason: "socket closed (\(closeCode.rawValue))")
        }
    }
}
