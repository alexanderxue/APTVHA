//
//  HAArea.swift
//  HomeAssistantTV
//
//  Registry models: areas (rooms), devices and entity registry entries.
//

import Foundation

/// A Home Assistant area (room / zone).
struct HAArea: Identifiable, Codable, Equatable, Hashable {
    let areaId: String
    let name: String
    let floorId: String?
    let icon: String?

    var id: String { areaId }

    init(areaId: String, name: String, floorId: String? = nil, icon: String? = nil) {
        self.areaId = areaId
        self.name = name
        self.floorId = floorId
        self.icon = icon
    }

    enum CodingKeys: String, CodingKey {
        case areaId = "area_id"
        case name
        case floorId = "floor_id"
        case icon
    }
}

/// A device registry entry (a physical/logical device grouping entities).
struct HADeviceEntry: Identifiable, Codable, Equatable {
    let id: String
    let areaId: String?
    let name: String?
    let nameByUser: String?
    let manufacturer: String?
    let model: String?

    /// Display name preferring the user-assigned name.
    var displayName: String? {
        if let n = nameByUser, !n.isEmpty { return n }
        if let n = name, !n.isEmpty { return n }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case id
        case areaId = "area_id"
        case name
        case nameByUser = "name_by_user"
        case manufacturer
        case model
    }
}

/// An entity registry entry linking an entity id to an area/device.
struct HAEntityRegistryEntry: Identifiable, Codable, Equatable {
    let entityId: String
    let areaId: String?
    let deviceId: String?
    let disabledBy: String?
    let hiddenBy: String?
    let name: String?
    let originalName: String?

    var id: String { entityId }

    /// Whether the entry is disabled in the registry.
    var isDisabled: Bool { disabledBy != nil }

    /// Whether the entry is hidden in the registry.
    var isHidden: Bool { hiddenBy != nil }

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case areaId = "area_id"
        case deviceId = "device_id"
        case disabledBy = "disabled_by"
        case hiddenBy = "hidden_by"
        case name
        case originalName = "original_name"
    }
}
