//
//  HAWebSocketMessage.swift
//  HomeAssistantTV
//
//  Decoded representation of the Home Assistant WebSocket protocol frames.
//

import Foundation

/// The kind of inbound WebSocket frame from Home Assistant.
enum HAWebSocketMessageType: String, Decodable {
    case authRequired = "auth_required"
    case authOK = "auth_ok"
    case authInvalid = "auth_invalid"
    case result
    case event
    case pong
}

/// A generic inbound WebSocket message.
///
/// Home Assistant frames share a `type` discriminator and carry the relevant
/// fields for each variant. Unknown/absent fields decode to `nil`.
struct HAWebSocketMessage: Decodable {
    let type: String
    let id: Int?
    let success: Bool?
    let result: AnyCodable?
    let error: HAWebSocketError?
    let event: HAWebSocketEvent?
    let message: String?

    /// Convenience conversion to the typed enum (unknown -> nil).
    var messageType: HAWebSocketMessageType? {
        HAWebSocketMessageType(rawValue: type)
    }

    /// Whether this is a successful `result` frame.
    var isSuccessResult: Bool {
        type == "result" && success == true
    }

    /// Decode the `result` payload into an array of states, if present.
    func decodeStates() -> [HAEntity]? {
        guard case .array(let arr)? = result else { return nil }
        let data = (try? JSONEncoder().encode(arr)) ?? Data()
        return try? JSONDecoder().decode([HAEntity].self, from: data)
    }

    /// Decode the `result` payload into an array of areas, if present.
    func decodeAreas() -> [HAArea]? {
        guard case .array(let arr)? = result else { return nil }
        let data = (try? JSONEncoder().encode(arr)) ?? Data()
        return try? JSONDecoder().decode([HAArea].self, from: data)
    }

    /// Decode the `result` payload into an array of entity registry entries.
    func decodeEntityRegistry() -> [HAEntityRegistryEntry]? {
        guard case .array(let arr)? = result else { return nil }
        let data = (try? JSONEncoder().encode(arr)) ?? Data()
        return try? JSONDecoder().decode([HAEntityRegistryEntry].self, from: data)
    }

    /// Decode the `result` payload into an array of device entries.
    func decodeDevices() -> [HADeviceEntry]? {
        guard case .array(let arr)? = result else { return nil }
        let data = (try? JSONEncoder().encode(arr)) ?? Data()
        return try? JSONDecoder().decode([HADeviceEntry].self, from: data)
    }
}

/// An error payload returned in a failed `result` frame.
struct HAWebSocketError: Decodable, Equatable {
    let code: String?
    let message: String?
}

/// The `event` payload carried by `type == "event"` frames.
struct HAWebSocketEvent: Decodable {
    let eventType: String?
    let data: HAWebSocketEventData?

    enum CodingKeys: String, CodingKey {
        case eventType = "event_type"
        case data
    }
}

/// Event data for a `state_changed` subscription.
struct HAWebSocketEventData: Decodable {
    let entityId: String?
    let newState: HAEntity?
    let oldState: HAEntity?

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case newState = "new_state"
        case oldState = "old_state"
    }
}

/// Outbound frame builder helpers (encoded as JSON dictionaries).
enum HAOutboundMessage {
    /// Authentication frame sent after `auth_required`.
    static func auth(token: String) -> [String: Any] {
        ["type": "auth", "access_token": token]
    }

    /// A request frame with an incrementing id.
    static func request(id: Int, type: String) -> [String: Any] {
        ["id": id, "type": type]
    }

    /// A subscription frame for `state_changed` events.
    static func subscribeStateChanged(id: Int) -> [String: Any] {
        ["id": id, "type": "subscribe_events", "event_type": "state_changed"]
    }

    /// A ping frame.
    static func ping(id: Int) -> [String: Any] {
        ["id": id, "type": "ping"]
    }
}
