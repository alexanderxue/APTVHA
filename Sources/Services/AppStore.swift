//
//  AppStore.swift
//  HomeAssistantTV
//
//  Central observable state store: connection, entity cache, registries and
//  all device-control actions.
//

import Foundation
import SwiftUI
import Combine

/// Shape of the camera image loading state.
enum CameraImageState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// The main-actor, observable application state store.
@MainActor
final class AppStore: ObservableObject {

    // MARK: - Published state

    @Published var config: ServerConfig = .default
    @Published var connectionState: HAConnectionState = .disconnected
    @Published var entities: [String: HAEntity] = [:]
    @Published var areas: [HAArea] = []
    @Published var entityAreaMap: [String: String] = [:]
    @Published var toastMessage: String?
    @Published var selectedDetailEntityId: String?

    /// Camera snapshot cache keyed by entity id.
    @Published var cameraImages: [String: Data] = [:]
    @Published var cameraImageState: [String: CameraImageState] = [:]

    // MARK: - Dependencies

    private let rest = HARestClient()
    private let ws = HAWebSocketClient()
    private let authService = HAAuthService()
    private var refreshTimer: Timer?
    private var toastDismissTask: Task<Void, Never>?
    private let configStore = ConfigStore()

    // MARK: - Registry backing stores
    private var entityRegistryEntries: [HAEntityRegistryEntry] = []
    private var deviceEntries: [HADeviceEntry] = []
    private var hiddenRegistryEntityIDs: Set<String> = []

    // MARK: - Init

    init() {
        wireWebSocket()
        loadConfig()
    }

    // MARK: - Wiring

    private func wireWebSocket() {
        ws.onStateChange = { [weak self] state in
            guard let self = self else { return }
            self.connectionState = state
            if state.isConnected {
                self.toast("已连接到 Home Assistant")
            } else if case .failed(let msg) = state {
                self.toast("连接失败：\(msg)")
            }
        }

        ws.onStates = { [weak self] states in
            guard let self = self else { return }
            var dict: [String: HAEntity] = [:]
            for entity in states {
                dict[entity.entityId] = entity
            }
            self.entities = dict
            self.recomputeEntityAreaMap()
        }

        ws.onStateChanged = { [weak self] entity in
            guard let self = self else { return }
            self.entities[entity.entityId] = entity
        }

        ws.onAreas = { [weak self] areas in
            guard let self = self else { return }
            self.areas = areas
            self.recomputeEntityAreaMap()
        }

        ws.onEntityRegistry = { [weak self] entries in
            guard let self = self else { return }
            self.applyEntityRegistry(entries)
        }
        ws.onDevices = { [weak self] devices in
            guard let self = self else { return }
            self.applyDevices(devices)
        }
    }

    // MARK: - Config persistence

    private func loadConfig() {
        if var stored = configStore.load() {
            // Restore token from Keychain if present (it is never persisted to disk).
            if let token = KeychainHelper.loadToken(), !token.isEmpty {
                stored.token = token
            }
            self.config = stored
        }
    }

    /// Persist the current configuration. The token is stored separately in
    /// the Keychain; the rest of the config is encoded to local storage.
    func saveConfig() {
        KeychainHelper.saveToken(config.token)
        var safe = config
        safe.token = "" // never write the token into the plaintext config blob
        configStore.save(safe)
    }

    // MARK: - Connection

    /// Apply a (possibly new) configuration and connect.
    func connect() {
        guard config.isConfigured else {
            toast("请先填写服务器地址与访问令牌")
            return
        }
        saveConfig()
        ws.disconnect()
        ws.connect(config: config)
        // Fetch states over REST immediately as a first-screen fallback.
        Task { await refreshStatesViaREST() }
        scheduleRefresh()
    }

    /// Disconnect from the server and stop background refresh.
    func disconnect() {
        ws.disconnect()
        cancelRefresh()
        connectionState = .disconnected
    }

    /// Test the configuration over REST without changing the live connection.
    func testConnection() async -> Bool {
        do {
            try await rest.testConnection(config: config)
            toast("连接成功 ✓")
            return true
        } catch {
            toast((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return false
        }
    }

    /// Pull the full state list over REST (WebSocket fallback / manual refresh).
    func refreshStatesViaREST() async {
        guard config.isConfigured else { return }
        do {
            let states = try await rest.fetchStates(config: config)
            var dict: [String: HAEntity] = [:]
            for entity in states { dict[entity.entityId] = entity }
            self.entities = dict
            self.recomputeEntityAreaMap()
        } catch {
            // REST fallback failure is non-fatal; WebSocket may still succeed.
        }
    }

    private func scheduleRefresh() {
        cancelRefresh()
        let interval = max(5, config.refreshIntervalSeconds)
        let timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                // Only rely on REST when the WebSocket is not connected.
                if !self.connectionState.isConnected {
                    await self.refreshStatesViaREST()
                }
            }
        }
        refreshTimer = timer
    }

    private func cancelRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - Registry mapping

    private func applyEntityRegistry(_ entries: [HAEntityRegistryEntry]) {
        self.entityRegistryEntries = entries
        recomputeEntityAreaMap()
    }

    private func applyDevices(_ devices: [HADeviceEntry]) {
        self.deviceEntries = devices
        recomputeEntityAreaMap()
    }

    /// Re-derive the full entity -> area map from the entity & device registries.
    ///
    /// Resolution order for each entity:
    ///   1. The entity's own area_id (entity registry overrides).
    ///   2. The area of the device the entity belongs to (device registry).
    /// Entities that are disabled or hidden in the registry are tracked in
    /// `hiddenRegistryEntityIDs` and never assigned an area.
    private func recomputeEntityAreaMap() {
        // Build device.id -> areaId lookup.
        var deviceAreaMap: [String: String] = [:]
        for device in deviceEntries {
            if let areaId = device.areaId, !areaId.isEmpty {
                deviceAreaMap[device.id] = areaId
            }
        }

        var map: [String: String] = [:]
        var hidden: Set<String> = []
        for entry in entityRegistryEntries {
            if entry.isDisabled || entry.isHidden {
                hidden.insert(entry.entityId)
                continue
            }
            let resolvedArea: String?
            if let direct = entry.areaId, !direct.isEmpty {
                resolvedArea = direct
            } else if let deviceId = entry.deviceId, let viaDevice = deviceAreaMap[deviceId] {
                resolvedArea = viaDevice
            } else {
                resolvedArea = nil
            }
            if let areaId = resolvedArea {
                map[entry.entityId] = areaId
            }
        }
        self.hiddenRegistryEntityIDs = hidden
        self.entityAreaMap = map
        objectWillChange.send()
    }

    // MARK: - Toast

    func toast(_ message: String) {
        toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.toastMessage = nil }
        }
    }

    // MARK: - Filtering helpers

    /// Entities that should be visible (not hidden in config).
    private var visibleEntities: [HAEntity] {
        let hidden = Set(config.hiddenEntityIDs)
        return entities.values.filter {
            !hidden.contains($0.entityId) && !hiddenRegistryEntityIDs.contains($0.entityId)
        }
    }

    /// Favorites (ordered by configuration order).
    var favoriteEntities: [HAEntity] {
        config.favoriteEntityIDs.compactMap { entities[$0] }
    }

    /// Scene & script entities (action triggers).
    var sceneAndScriptEntities: [HAEntity] {
        visibleEntities
            .filter { $0.domain == .scene || $0.domain == .script }
            .sorted { $0.friendlyName < $1.friendlyName }
    }

    /// Camera entities.
    var cameraEntities: [HAEntity] {
        visibleEntities
            .filter { $0.domain == .camera }
            .sorted { $0.friendlyName < $1.friendlyName }
    }

    /// The first weather entity, if any.
    var weatherEntity: HAEntity? {
        visibleEntities.first { $0.domain == .weather }
    }

    /// Count of lights that are on.
    var activeLightsCount: Int {
        visibleEntities.filter { $0.domain == .light && $0.isActive }.count
    }

    /// Areas that actually contain at least one visible entity.
    var areasWithEntities: [HAArea] {
        let areaIdsWithEntities = Set(entityAreaMap.filter { entities[$0.key] != nil }.values)
        return areas
            .filter { areaIdsWithEntities.contains($0.areaId) }
            .sorted { $0.name < $1.name }
    }

    /// Entities belonging to the given area.
    func entities(inArea areaId: String) -> [HAEntity] {
        visibleEntities
            .filter { entityAreaMap[$0.entityId] == areaId }
            .filter { entity in
                // When sensors are hidden, keep only the room's primary
                // controllable domains so the remote stays focused on real devices.
                if !config.showSensorsInRooms {
                    return Self.primaryRoomDomains.contains(entity.domain)
                }
                return true
            }
            .sorted(by: roomEntitySort)
    }

    /// Domains considered the "primary" controls of a room. Used to trim the
    /// room view to genuinely actionable devices (drops sensor/binary_sensor/
    /// select/number/update/event/button clutter).
    private static let primaryRoomDomains: Set<HADomain> = [
        .light, .climate, .cover, .fan, .mediaPlayer, .switchDomain,
        .inputBoolean, .vacuum, .camera, .scene, .script, .lock,
        .waterHeater, .alarmControlPanel
    ]

    /// Within-room ordering: primary domains first in a deliberate
    /// priority order, then alphabetically by friendly name.
    private func roomEntitySort(_ a: HAEntity, _ b: HAEntity) -> Bool {
        let rankA = Self.roomDomainRank(a.domain)
        let rankB = Self.roomDomainRank(b.domain)
        if rankA != rankB { return rankA < rankB }
        return a.friendlyName.localizedStandardCompare(b.friendlyName) == .orderedAscending
    }

    private static func roomDomainRank(_ domain: HADomain) -> Int {
        switch domain {
        case .light: return 0
        case .climate: return 1
        case .cover: return 2
        case .fan: return 3
        case .mediaPlayer: return 4
        case .switchDomain, .inputBoolean: return 5
        case .vacuum: return 6
        case .camera: return 7
        case .scene, .script: return 8
        default: return 9
        }
    }

    /// Entities within a domain group, optionally filtered by a search string.
    /// - Parameters:
    ///   - domains: The set of domains to include; empty means "all controllable".
    ///   - search: Optional case-insensitive substring filter on the friendly name.
    func entities(forDomainGroup domains: [HADomain], search: String = "") -> [HAEntity] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = visibleEntities
        if domains.isEmpty {
            result = result.filter { $0.domain.isControllable }
        } else {
            let set = Set(domains)
            result = result.filter { set.contains($0.domain) }
        }
        if !query.isEmpty {
            result = result.filter {
                $0.friendlyName.lowercased().contains(query) || $0.entityId.lowercased().contains(query)
            }
        }
        return result.sorted(by: entitySort)
    }

    /// Favorites toggle.
    func isFavorite(_ entity: HAEntity) -> Bool {
        config.favoriteEntityIDs.contains(entity.entityId)
    }

    func toggleFavorite(_ entity: HAEntity) {
        if let idx = config.favoriteEntityIDs.firstIndex(of: entity.entityId) {
            config.favoriteEntityIDs.remove(at: idx)
            toast("已取消收藏")
        } else {
            config.favoriteEntityIDs.append(entity.entityId)
            toast("已收藏")
        }
        saveConfig()
    }

    /// Shared sort predicate: rooms/actions grouping is done by callers; here
    /// we sort alphabetically by friendly name.
    private func entitySort(_ a: HAEntity, _ b: HAEntity) -> Bool {
        a.friendlyName.localizedStandardCompare(b.friendlyName) == .orderedAscending
    }

    // MARK: - Primary action

    /// The single most useful action for an entity when tapped in a grid.
    func primaryAction(for entity: HAEntity) {
        switch entity.domain {
        case .light, .switchDomain, .inputBoolean:
            callService(
                domain: entity.domain.rawValue,
                service: entity.isActive ? "turn_off" : "turn_on",
                entityId: entity.entityId
            )
        case .fan:
            toggleFan(entity)
        case .scene:
            callService(domain: "scene", service: "turn_on", entityId: entity.entityId)
            toast("已执行：\(entity.friendlyName)")
        case .script:
            callService(domain: "script", service: "turn_on", entityId: entity.entityId)
            toast("已执行：\(entity.friendlyName)")
        case .button:
            callService(domain: "button", service: "press", entityId: entity.entityId)
            toast("已执行：\(entity.friendlyName)")
        case .automation:
            callService(
                domain: "automation",
                service: entity.isActive ? "turn_off" : "turn_on",
                entityId: entity.entityId
            )
        case .cover:
            controlCover(entity, action: entity.isActive ? .close : .open)
        case .lock:
            callService(
                domain: "lock",
                service: entity.state.lowercased() == "locked" ? "unlock" : "lock",
                entityId: entity.entityId
            )
        case .mediaPlayer:
            controlMediaPlayer(entity, action: entity.isActive ? .pause : .play)
        case .vacuum:
            controlVacuum(entity, command: entity.isActive ? "return_to_base" : "start")
        case .climate, .camera, .waterHeater, .alarmControlPanel:
            selectedDetailEntityId = entity.entityId
        default:
            selectedDetailEntityId = entity.entityId
        }
    }

    // MARK: - Light controls

    func toggleLight(_ entity: HAEntity) {
        callService(
            domain: "light",
            service: entity.isActive ? "turn_off" : "turn_on",
            entityId: entity.entityId
        )
    }

    func setLightBrightness(_ entity: HAEntity, percent: Int) {
        let clamped = max(1, min(100, percent))
        let brightness = Int((Double(clamped) / 100.0 * 255.0).rounded())
        callService(
            domain: "light",
            service: "turn_on",
            data: ["brightness": brightness],
            entityId: entity.entityId
        )
    }

    func setLightColorTemp(_ entity: HAEntity, kelvin: Int) {
        var data: [String: Any] = [:]
        data["color_temp_kelvin"] = kelvin
        callService(domain: "light", service: "turn_on", data: data, entityId: entity.entityId)
    }

    func setLightRGB(_ entity: HAEntity, red: Double, green: Double, blue: Double) {
        let rgb = [
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded()),
        ]
        callService(
            domain: "light",
            service: "turn_on",
            data: ["rgb_color": rgb],
            entityId: entity.entityId
        )
    }

    // MARK: - Climate controls

    func setClimateTemperature(_ entity: HAEntity, temperature: Double) {
        callService(
            domain: "climate",
            service: "set_temperature",
            data: ["temperature": temperature],
            entityId: entity.entityId
        )
    }

    func setClimateHVACMode(_ entity: HAEntity, mode: String) {
        callService(
            domain: "climate",
            service: "set_hvac_mode",
            data: ["hvac_mode": mode],
            entityId: entity.entityId
        )
    }

    func setClimateFanMode(_ entity: HAEntity, mode: String) {
        callService(
            domain: "climate",
            service: "set_fan_mode",
            data: ["fan_mode": mode],
            entityId: entity.entityId
        )
    }

    // MARK: - Cover controls

    enum CoverAction { case open, close, stop, setPosition }

    func controlCover(_ entity: HAEntity, action: CoverAction, position: Int? = nil) {
        switch action {
        case .open:
            callService(domain: "cover", service: "open_cover", entityId: entity.entityId)
        case .close:
            callService(domain: "cover", service: "close_cover", entityId: entity.entityId)
        case .stop:
            callService(domain: "cover", service: "stop_cover", entityId: entity.entityId)
        case .setPosition:
            let pos = max(0, min(100, position ?? 50))
            callService(
                domain: "cover",
                service: "set_cover_position",
                data: ["position": pos],
                entityId: entity.entityId
            )
        }
    }

    func setCoverPosition(_ entity: HAEntity, percent: Int) {
        controlCover(entity, action: .setPosition, position: percent)
    }

    // MARK: - Media player controls

    enum MediaAction { case play, pause, next, previous, stop }

    func controlMediaPlayer(_ entity: HAEntity, action: MediaAction) {
        let service: String
        switch action {
        case .play: service = "media_play"
        case .pause: service = "media_pause"
        case .next: service = "media_next_track"
        case .previous: service = "media_previous_track"
        case .stop: service = "media_stop"
        }
        callService(domain: "media_player", service: service, entityId: entity.entityId)
    }

    func setMediaVolume(_ entity: HAEntity, level: Double) {
        let clamped = max(0.0, min(1.0, level))
        callService(
            domain: "media_player",
            service: "volume_set",
            data: ["volume_level": clamped],
            entityId: entity.entityId
        )
    }

    // MARK: - Fan controls

    func setFanPercentage(_ entity: HAEntity, percent: Int) {
        let clamped = max(1, min(100, percent))
        callService(
            domain: "fan",
            service: "set_percentage",
            data: ["percentage": clamped],
            entityId: entity.entityId
        )
    }

    func toggleFan(_ entity: HAEntity) {
        callService(
            domain: "fan",
            service: entity.isActive ? "turn_off" : "turn_on",
            entityId: entity.entityId
        )
    }

    // MARK: - Vacuum controls

    func controlVacuum(_ entity: HAEntity, command: String) {
        callService(domain: "vacuum", service: command, entityId: entity.entityId)
    }

    // MARK: - Generic service call

    /// Invoke an arbitrary service, optionally targeting a specific entity id.
    func callService(
        domain: String,
        service: String,
        data: [String: Any] = [:],
        entityId: String? = nil
    ) {
        guard config.isConfigured else {
            toast("尚未配置服务器")
            return
        }
        var payload = data
        if let entityId = entityId {
            if var current = payload["entity_id"] as? [String] {
                current.append(entityId)
                payload["entity_id"] = current
            } else {
                payload["entity_id"] = entityId
            }
        }

        let configSnapshot = config
        Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.rest.callService(
                    config: configSnapshot,
                    domain: domain,
                    service: service,
                    data: payload
                )
            } catch {
                self.toast(self.errorText(error))
            }
        }
    }

    // MARK: - Camera images

    /// Load a camera snapshot into the cache.
    func loadCameraImage(_ entity: HAEntity) async {
        let id = entity.entityId
        if cameraImageState[id] == .loading { return }
        cameraImageState[id] = .loading
        do {
            let data = try await rest.fetchCameraSnapshot(config: config, entityId: id)
            guard !data.isEmpty else {
                cameraImageState[id] = .failed("空图像")
                return
            }
            cameraImages[id] = data
            cameraImageState[id] = .loaded
        } catch {
            cameraImageState[id] = .failed(errorText(error))
        }
    }

    // MARK: - Utilities

    private func errorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: - Frontend convenience API

    /// The entity currently shown in the detail panel, if any.
    var selectedDetailEntity: HAEntity? {
        selectedDetailEntityId.flatMap { entities[$0] }
    }

    /// Auto-connect on launch when a configuration is already saved.
    func autoConnectIfConfigured() {
        if config.isConfigured && connectionState == .disconnected {
            connect()
        }
    }

    // MARK: - Native Username/Password & QR Pairing Auth

    /// Authenticate via Home Assistant username & password and auto-mint a 10-year token.
    func loginWithPassword(url: String, username: String, password: String) async throws -> HAAuthResult {
        let result = try await authService.login(
            baseURLString: url,
            username: username,
            password: password
        )
        if case .success(let longLivedToken) = result {
            applyPairedCredentials(url: url, token: longLivedToken)
        }
        return result
    }

    /// Finish a 2FA/MFA login flow and connect immediately.
    func completeMFALogin(url: String, flowId: String, clientId: String, code: String) async throws {
        guard let baseURL = ServerConfig(baseURLString: url).baseURL else {
            throw HAAuthError.invalidURL
        }
        let token = try await authService.submitMFA(
            baseURL: baseURL,
            flowId: flowId,
            clientId: clientId,
            code: code
        )
        applyPairedCredentials(url: url, token: token)
    }

    /// Apply credentials received from iPhone QR pairing or password login and connect.
    func applyPairedCredentials(url: String, token: String) {
        config.baseURLString = url.trimmingCharacters(in: .whitespacesAndNewlines)
        config.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        saveConfig()
        toast("登录凭据已同步，正在连接 Home Assistant…")
        connect()
    }

    /// Fully reset the saved server configuration and live state.
    func resetConfig() {
        disconnect()
        entities = [:]
        areas = []
        entityAreaMap = [:]
        entityRegistryEntries = []
        deviceEntries = []
        hiddenRegistryEntityIDs = []
        KeychainHelper.deleteToken()
        config = .default
        saveConfig()
        toast("已重置服务器配置")
    }

    /// Human-readable area name for an entity, if it is assigned to one.
    func areaName(for entity: HAEntity) -> String? {
        guard let areaId = entityAreaMap[entity.entityId] else { return nil }
        return areas.first { $0.areaId == areaId }?.name
    }

    /// Count of active lights in a specific area.
    func activeLightsCount(inArea areaId: String) -> Int {
        entities(inArea: areaId).filter { $0.domain == .light && $0.isActive }.count
    }

    /// A temperature reading for the area, formatted like "23.5°C", if available.
    func temperatureText(inArea areaId: String) -> String? {
        let list = visibleEntities.filter { entityAreaMap[$0.entityId] == areaId }
        // Prefer a dedicated temperature sensor (even when room sensor cards are hidden).
        for entity in list where entity.domain == .sensor {
            let deviceClass = entity.attributes["device_class"]?.stringValue
            let unit = entity.attributes["unit_of_measurement"]?.stringValue ?? ""
            if deviceClass == "temperature" || unit.contains("°") {
                if let value = Double(entity.state) {
                    return formatTemperature(value)
                }
            }
        }
        // Fall back to a climate entity's current temperature.
        for entity in list where entity.domain == .climate {
            if let current = entity.currentTemperature {
                return formatTemperature(current)
            }
        }
        return nil
    }

    private func formatTemperature(_ value: Double) -> String {
        String(format: "%.1f°C", value)
    }

    /// Controllable entities that are not assigned to any known area.
    func unassignedControllableEntities() -> [HAEntity] {
        let knownAreaIds = Set(areas.map { $0.areaId })
        return visibleEntities
            .filter { $0.domain.isControllable }
            .filter { entity in
                guard let areaId = entityAreaMap[entity.entityId] else { return true }
                return !knownAreaIds.contains(areaId)
            }
            .sorted { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
    }

    /// Toggle mute on a media_player.
    func toggleMediaMute(_ entity: HAEntity) {
        let muted = entity.attributes["is_volume_muted"]?.boolValue ?? false
        callService(
            domain: "media_player",
            service: "volume_mute",
            data: ["is_volume_muted": !muted],
            entityId: entity.entityId
        )
    }

    /// Power a media_player on/off based on its current state.
    func toggleMediaPower(_ entity: HAEntity) {
        let isOff = entity.state.lowercased() == "off"
        callService(
            domain: "media_player",
            service: isOff ? "turn_on" : "turn_off",
            entityId: entity.entityId
        )
    }

}

// MARK: - ConfigStore

/// Small helper that encodes/decodes the non-secret part of `ServerConfig`
/// to `UserDefaults` (tvOS sandbox forbids relying on Application Support for
/// user config). Kept separate so the token never lands in the plaintext blob.
struct ConfigStore {
    private static let key = "com.homeassistant.tv.serverConfig.v1"

    func save(_ config: ServerConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        UserDefaults.standard.set(data, forKey: ConfigStore.key)
    }

    func load() -> ServerConfig? {
        guard let data = UserDefaults.standard.data(forKey: ConfigStore.key) else { return nil }
        return try? JSONDecoder().decode(ServerConfig.self, from: data)
    }
}
