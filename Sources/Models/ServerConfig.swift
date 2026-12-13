//
//  ServerConfig.swift
//  HomeAssistantTV
//
//  User-configurable connection settings for a Home Assistant server.
//

import Foundation

/// Persisted configuration describing how to reach a Home Assistant instance.
///
/// No real server address or long-lived access token is ever committed to the
/// repository; the user supplies them through the in-app settings screen and
/// they are stored locally (Keychain where available, otherwise UserDefaults).
struct ServerConfig: Codable, Equatable {
    /// Base URL as entered by the user, e.g. `http://homeassistant.local:8123`.
    var baseURLString: String
    /// Long-lived access token created from the HA user profile page.
    var token: String
    /// How often (seconds) to refresh state as a REST fallback.
    var refreshIntervalSeconds: Int
    /// Whether sensor-only entities are surfaced inside room (area) groupings.
    var showSensorsInRooms: Bool
    /// Entity IDs the user has starred as favorites.
    var favoriteEntityIDs: [String]
    /// Entity IDs the user has hidden from all lists.
    var hiddenEntityIDs: [String]
    /// Whether to display the full real Home Assistant Lovelace web dashboard (default true).
    var preferWebDashboard: Bool
    /// Web dashboard zoom scale (0.85 ... 1.35) for living-room readability.
    var webZoomScale: Double

    enum CodingKeys: String, CodingKey {
        case baseURLString
        case token
        case refreshIntervalSeconds
        case showSensorsInRooms
        case favoriteEntityIDs
        case hiddenEntityIDs
        case preferWebDashboard
        case webZoomScale
    }

    static let placeholderURL = "http://homeassistant.local:8123"

    init(
        baseURLString: String = ServerConfig.placeholderURL,
        token: String = "",
        refreshIntervalSeconds: Int = 30,
        showSensorsInRooms: Bool = false,
        favoriteEntityIDs: [String] = [],
        hiddenEntityIDs: [String] = [],
        preferWebDashboard: Bool = true,
        webZoomScale: Double = 1.0
    ) {
        self.baseURLString = baseURLString
        self.token = token
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.showSensorsInRooms = showSensorsInRooms
        self.favoriteEntityIDs = favoriteEntityIDs
        self.hiddenEntityIDs = hiddenEntityIDs
        self.preferWebDashboard = preferWebDashboard
        self.webZoomScale = webZoomScale
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.baseURLString = try c.decodeIfPresent(String.self, forKey: .baseURLString) ?? ServerConfig.placeholderURL
        self.token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
        self.refreshIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshIntervalSeconds) ?? 30
        self.showSensorsInRooms = try c.decodeIfPresent(Bool.self, forKey: .showSensorsInRooms) ?? false
        self.favoriteEntityIDs = try c.decodeIfPresent([String].self, forKey: .favoriteEntityIDs) ?? []
        self.hiddenEntityIDs = try c.decodeIfPresent([String].self, forKey: .hiddenEntityIDs) ?? []
        self.preferWebDashboard = try c.decodeIfPresent(Bool.self, forKey: .preferWebDashboard) ?? true
        self.webZoomScale = try c.decodeIfPresent(Double.self, forKey: .webZoomScale) ?? 1.0
    }

    /// Default configuration used on first launch.
    static var `default`: ServerConfig { ServerConfig() }

    /// Whether the configuration has enough information to attempt a connection.
    var isConfigured: Bool {
        !normalizedBaseURL.isEmpty && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - URL normalization helpers

    /// Trimmed base URL with any trailing slashes removed.
    var normalizedBaseURL: String {
        var s = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// A fully-formed URL for REST endpoints, or `nil` when invalid.
    var baseURL: URL? {
        let s = normalizedBaseURL
        guard !s.isEmpty else { return nil }
        // Prepend a scheme when the user typed a bare host.
        if s.hasPrefix("http://") || s.hasPrefix("https://") {
            return URL(string: s)
        }
        return URL(string: "http://" + s)
    }

    /// Normalize an arbitrary string into a WS(S) websocket URL pointing at
    /// `/api/websocket`, converting `http` -> `ws` and `https` -> `wss`.
    /// - Parameter raw: The base URL string (http/https or ws/wss, with or without scheme).
    /// - Returns: A websocket URL, or `nil` if one cannot be constructed.
    static func websocketURL(from raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return nil }

        if s.hasPrefix("wss://") {
            return URL(string: s + "/api/websocket")
        }
        if s.hasPrefix("ws://") {
            return URL(string: s + "/api/websocket")
        }
        if s.hasPrefix("https://") {
            let rest = String(s.dropFirst("https://".count))
            return URL(string: "wss://" + rest + "/api/websocket")
        }
        if s.hasPrefix("http://") {
            let rest = String(s.dropFirst("http://".count))
            return URL(string: "ws://" + rest + "/api/websocket")
        }
        // No scheme: default to insecure ws for LAN usage.
        return URL(string: "ws://" + s + "/api/websocket")
    }

    /// The websocket endpoint for this configuration.
    var websocketURL: URL? {
        ServerConfig.websocketURL(from: normalizedBaseURL)
    }

    /// Build a REST endpoint URL by appending a path beginning with `/api/...`.
    func restURL(path: String) -> URL? {
        guard let base = baseURL else { return nil }
        var p = path
        if !p.hasPrefix("/") { p = "/" + p }
        return URL(string: base.absoluteString + p)
    }
}
