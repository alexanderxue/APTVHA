//
//  PairingHTTPServer.swift
//  HomeAssistantTV
//
//  Embedded zero-dependency LAN HTTP pairing server powered by Apple's
//  Network.framework (NWListener). Lets users scan a QR code on their Apple TV
//  with an iPhone and paste a Long-Lived Access Token or log in with username
//  and password directly from mobile Safari.
//

import Foundation
import Network
import Darwin
import Combine

struct PairingAPIResponse: Codable {
    let ok: Bool
    let message: String?
    let error: String?
    let mfaRequired: Bool?
    let flowId: String?
    let clientId: String?

    enum CodingKeys: String, CodingKey {
        case ok, message, error
        case mfaRequired = "mfa_required"
        case flowId = "flow_id"
        case clientId = "client_id"
    }
}

private struct PairingAPIRequest: Decodable {
    let mode: String
    let url: String?
    let token: String?
    let username: String?
    let password: String?
    let mfaCode: String?
    let flowId: String?
    let clientId: String?

    enum CodingKeys: String, CodingKey {
        case mode, url, token, username, password
        case mfaCode = "mfa_code"
        case flowId = "flow_id"
        case clientId = "client_id"
    }
}

@MainActor
final class PairingHTTPServer: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var pairingURL: String?
    @Published private(set) var statusText: String = "配对服务未启动"

    var onReceiveToken: ((_ url: String, _ token: String) -> Void)?
    var onReceivePasswordLogin: ((_ url: String, _ username: String, _ password: String, _ mfaCode: String?, _ flowId: String?, _ clientId: String?) async -> PairingAPIResponse)?

    private var listener: NWListener?
    private let serverQueue = DispatchQueue(label: "com.homeassistant.tv.pairing.http")
    private var currentServerURL: String = ServerConfig.placeholderURL
    private static let preferredPort: UInt16 = 18123

    func start(currentServerURL: String) {
        stop()
        self.currentServerURL = currentServerURL.isEmpty ? ServerConfig.placeholderURL : currentServerURL
        statusText = "正在启动局域网配对服务…"

        let newListener: NWListener
        if let port = NWEndpoint.Port(rawValue: Self.preferredPort),
           let preferred = try? NWListener(using: .tcp, on: port) {
            newListener = preferred
        } else if let fallback = try? NWListener(using: .tcp) {
            newListener = fallback
        } else {
            statusText = "无法创建局域网监听服务"
            return
        }

        listener = newListener

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            Task { @MainActor in
                guard let self, self.listener === newListener else { return }
                switch state {
                case .ready:
                    let actualPort = newListener?.port?.rawValue ?? Self.preferredPort
                    if let ip = Self.localIPv4Address() {
                        self.pairingURL = "http://\(ip):\(actualPort)"
                        self.isRunning = true
                        self.statusText = "等待手机扫码访问中…"
                    } else {
                        self.pairingURL = nil
                        self.isRunning = false
                        self.statusText = "未检测到 Apple TV 局域网 IP"
                    }
                case .failed(let error):
                    self.isRunning = false
                    self.pairingURL = nil
                    self.statusText = "配对服务启动失败：\(error.localizedDescription)"
                case .cancelled:
                    self.isRunning = false
                default:
                    break
                }
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            self?.acceptConnection(connection)
        }

        newListener.start(queue: serverQueue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        pairingURL = nil
        statusText = "配对服务已停止"
    }

    // MARK: - Connection Handling

    nonisolated private func acceptConnection(_ connection: NWConnection) {
        let queue = DispatchQueue(label: "com.homeassistant.tv.pairing.conn")
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    nonisolated private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            // Guard against oversized payloads (64 KB max)
            if accumulated.count > 65536 {
                Self.sendRawResponse(
                    on: connection,
                    statusLine: "413 Payload Too Large",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Payload too large".utf8)
                )
                return
            }

            if let parsed = Self.tryParseHTTP(accumulated) {
                Task { @MainActor in
                    await self.handleHTTP(parsed, on: connection)
                }
                return
            }

            if isComplete {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    private func handleHTTP(_ request: ParsedHTTPRequest, on connection: NWConnection) async {
        // Handle CORS preflight
        if request.method == "OPTIONS" {
            Self.sendRawResponse(
                on: connection,
                statusLine: "204 No Content",
                contentType: "text/plain",
                body: Data()
            )
            return
        }

        // Serve mobile pairing HTML page
        if request.method == "GET" && (request.path == "/" || request.path == "/index.html") {
            let html = PairingWebPage.html(currentServerURL: currentServerURL)
            statusText = "手机已打开配对网页，等待提交…"
            Self.sendRawResponse(
                on: connection,
                statusLine: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: Data(html.utf8)
            )
            return
        }

        // Handle pairing POST API
        if request.method == "POST" && request.path == "/api/pair" {
            guard let payload = try? JSONDecoder().decode(PairingAPIRequest.self, from: request.body) else {
                let resp = PairingAPIResponse(ok: false, message: nil, error: "请求数据格式错误", mfaRequired: nil, flowId: nil, clientId: nil)
                Self.sendJSONResponse(on: connection, statusLine: "400 Bad Request", response: resp)
                return
            }

            let url = (payload.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else {
                let resp = PairingAPIResponse(ok: false, message: nil, error: "请填写 Home Assistant 地址", mfaRequired: nil, flowId: nil, clientId: nil)
                Self.sendJSONResponse(on: connection, statusLine: "400 Bad Request", response: resp)
                return
            }

            switch payload.mode {
            case "token":
                let token = (payload.token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else {
                    let resp = PairingAPIResponse(ok: false, message: nil, error: "请粘贴长期访问令牌", mfaRequired: nil, flowId: nil, clientId: nil)
                    Self.sendJSONResponse(on: connection, statusLine: "400 Bad Request", response: resp)
                    return
                }
                statusText = "已收到手机发送的令牌，正在连接…"
                onReceiveToken?(url, token)
                let resp = PairingAPIResponse(
                    ok: true,
                    message: "已发送到 Apple TV！电视正在自动连接并跳转首页。",
                    error: nil,
                    mfaRequired: nil,
                    flowId: nil,
                    clientId: nil
                )
                Self.sendJSONResponse(on: connection, statusLine: "200 OK", response: resp)

            case "password", "mfa":
                statusText = "正在验证手机提交的账号密码…"
                if let handler = onReceivePasswordLogin {
                    let resp = await handler(
                        url,
                        payload.username ?? "",
                        payload.password ?? "",
                        payload.mfaCode,
                        payload.flowId,
                        payload.clientId
                    )
                    if resp.ok {
                        statusText = "手机登录成功，Apple TV 已连接！"
                    } else if resp.mfaRequired == true {
                        statusText = "等待手机输入二步验证码…"
                    } else if let err = resp.error {
                        statusText = "登录未通过：\(err)"
                    }
                    Self.sendJSONResponse(on: connection, statusLine: "200 OK", response: resp)
                } else {
                    let resp = PairingAPIResponse(ok: false, message: nil, error: "未绑定登录处理器", mfaRequired: nil, flowId: nil, clientId: nil)
                    Self.sendJSONResponse(on: connection, statusLine: "500 Internal Server Error", response: resp)
                }

            default:
                let resp = PairingAPIResponse(ok: false, message: nil, error: "不支持的配对模式", mfaRequired: nil, flowId: nil, clientId: nil)
                Self.sendJSONResponse(on: connection, statusLine: "400 Bad Request", response: resp)
            }
            return
        }

        Self.sendRawResponse(
            on: connection,
            statusLine: "404 Not Found",
            contentType: "text/plain; charset=utf-8",
            body: Data("Not Found".utf8)
        )
    }

    // MARK: - Minimal HTTP Parser & Writer

    private struct ParsedHTTPRequest {
        let method: String
        let path: String
        let body: Data
    }

    nonisolated private static func tryParseHTTP(_ data: Data) -> ParsedHTTPRequest? {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: delimiter) else { return nil }

        let headerData = data.subdata(in: 0..<headerRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawTarget

        var contentLength = 0
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "content-length" {
                    let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    contentLength = Int(val) ?? 0
                }
            }
        }

        let bodyStart = headerRange.upperBound
        let availableBodyCount = data.count - bodyStart
        if availableBodyCount < contentLength {
            return nil
        }

        let body: Data
        if contentLength > 0 {
            body = data.subdata(in: bodyStart..<(bodyStart + contentLength))
        } else {
            body = data.subdata(in: bodyStart..<data.count)
        }
        return ParsedHTTPRequest(method: method, path: path, body: body)
    }

    nonisolated private static func sendJSONResponse(
        on connection: NWConnection,
        statusLine: String,
        response: PairingAPIResponse
    ) {
        let data = (try? JSONEncoder().encode(response)) ?? Data("{\"ok\":false}".utf8)
        sendRawResponse(
            on: connection,
            statusLine: statusLine,
            contentType: "application/json; charset=utf-8",
            body: data
        )
    }

    nonisolated private static func sendRawResponse(
        on connection: NWConnection,
        statusLine: String,
        contentType: String,
        body: Data
    ) {
        let headers = [
            "HTTP/1.1 \(statusLine)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var packet = Data(headers.utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Local IPv4 Discovery

    private static func localIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var preferred: String?
        var fallback: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if rc == 0 {
                    let ip = String(cString: hostname)
                    if !ip.hasPrefix("169.254.") {
                        let name = String(cString: current.pointee.ifa_name)
                        if name == "en0" || name == "en1" {
                            preferred = ip
                        } else if fallback == nil {
                            fallback = ip
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return preferred ?? fallback
    }
}
