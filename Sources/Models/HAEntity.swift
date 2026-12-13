//
//  HAEntity.swift
//  HomeAssistantTV
//
//  Entity model, domain taxonomy and the AnyCodable value bridge.
//

import Foundation
import SwiftUI

// MARK: - AnyCodable

/// A type-erased `Codable` & `Hashable` value that faithfully round-trips
/// arbitrary JSON produced by Home Assistant's attribute dictionaries.
enum AnyCodable: Codable, Equatable, Hashable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([AnyCodable])
    case dictionary([String: AnyCodable])
    case null

    // MARK: Decoding

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        // Order matters: Bool and numbers are both JSON literals. We try Bool
        // first, then Int, then Double, then the container types.
        if let b = try? container.decode(Bool.self) {
            self = .bool(b)
            return
        }
        if let i = try? container.decode(Int.self) {
            self = .int(i)
            return
        }
        if let d = try? container.decode(Double.self) {
            self = .double(d)
            return
        }
        if let s = try? container.decode(String.self) {
            self = .string(s)
            return
        }
        if let a = try? container.decode([AnyCodable].self) {
            self = .array(a)
            return
        }
        if let dict = try? container.decode([String: AnyCodable].self) {
            self = .dictionary(dict)
            return
        }
        self = .null
    }

    // MARK: Encoding

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .dictionary(let d): try container.encode(d)
        case .null: try container.encodeNil()
        }
    }

    // MARK: Convenience readers

    /// Best-effort string representation of the wrapped value.
    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .double(let d):
            // Avoid trailing ".0" for whole numbers.
            if d == d.rounded() && abs(d) < 1e15 { return String(Int(d)) }
            return String(d)
        case .null: return nil
        default: return nil
        }
    }

    /// Numeric interpretation as `Double`.
    var doubleValue: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .string(let s): return Double(s)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    /// Numeric interpretation as `Int`.
    var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int(d)
        case .string(let s):
            if let d = Double(s) { return Int(d) } else { return nil }
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    /// Boolean interpretation; recognizes "on"/"true"/"1"/"yes".
    var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .double(let d): return d != 0
        case .string(let s):
            let lower = s.lowercased()
            if ["on", "true", "1", "yes"].contains(lower) { return true }
            if ["off", "false", "0", "no"].contains(lower) { return false }
            return nil
        default: return nil
        }
    }

    /// Array of strings, if the wrapped value is a homogeneous string array.
    var stringArrayValue: [String]? {
        guard case .array(let arr) = self else { return nil }
        let strings = arr.compactMap { $0.stringValue }
        return strings.count == arr.count ? strings : strings
    }

    /// Array of ints, if the wrapped values can all be coerced.
    var intArrayValue: [Int]? {
        guard case .array(let arr) = self else { return nil }
        return arr.compactMap { $0.intValue }
    }
}

// MARK: - Domain

/// Taxonomy of Home Assistant entity domains the app understands.
enum HADomain: Equatable, Hashable {
    case light
    case switchDomain          // "switch"
    case climate
    case cover
    case fan
    case mediaPlayer           // "media_player"
    case camera
    case scene
    case script
    case button
    case vacuum
    case automation
    case inputBoolean          // "input_boolean"
    case weather
    case sensor
    case binarySensor          // "binary_sensor"
    case alarmControlPanel     // "alarm_control_panel"
    case waterHeater           // "water_heater"
    case lock
    case other(String)

    /// The raw Home Assistant domain string.
    var rawValue: String {
        switch self {
        case .light: return "light"
        case .switchDomain: return "switch"
        case .climate: return "climate"
        case .cover: return "cover"
        case .fan: return "fan"
        case .mediaPlayer: return "media_player"
        case .camera: return "camera"
        case .scene: return "scene"
        case .script: return "script"
        case .button: return "button"
        case .vacuum: return "vacuum"
        case .automation: return "automation"
        case .inputBoolean: return "input_boolean"
        case .weather: return "weather"
        case .sensor: return "sensor"
        case .binarySensor: return "binary_sensor"
        case .alarmControlPanel: return "alarm_control_panel"
        case .waterHeater: return "water_heater"
        case .lock: return "lock"
        case .other(let s): return s
        }
    }

    /// Construct a domain from a raw string (e.g. the prefix of an entity id).
    init(rawValue: String) {
        switch rawValue {
        case "light": self = .light
        case "switch": self = .switchDomain
        case "climate": self = .climate
        case "cover": self = .cover
        case "fan": self = .fan
        case "media_player": self = .mediaPlayer
        case "camera": self = .camera
        case "scene": self = .scene
        case "script": self = .script
        case "button": self = .button
        case "vacuum": self = .vacuum
        case "automation": self = .automation
        case "input_boolean": self = .inputBoolean
        case "weather": self = .weather
        case "sensor": self = .sensor
        case "binary_sensor": self = .binarySensor
        case "alarm_control_panel": self = .alarmControlPanel
        case "water_heater": self = .waterHeater
        case "lock": self = .lock
        default: self = .other(rawValue)
        }
    }

    /// A localized (Chinese) category label suitable for section headers.
    var categoryName: String {
        switch self {
        case .light: return "灯光"
        case .switchDomain: return "开关"
        case .climate: return "空调 / 温控"
        case .cover: return "窗帘 / 门"
        case .fan: return "风扇"
        case .mediaPlayer: return "媒体播放器"
        case .camera: return "摄像头"
        case .scene: return "场景"
        case .script: return "脚本"
        case .button: return "按钮"
        case .vacuum: return "扫地机器人"
        case .automation: return "自动化"
        case .inputBoolean: return "布尔开关"
        case .weather: return "天气"
        case .sensor: return "传感器"
        case .binarySensor: return "二元传感器"
        case .alarmControlPanel: return "安防面板"
        case .waterHeater: return "热水器"
        case .lock: return "门锁"
        case .other: return "其他"
        }
    }

    /// Default SF Symbol used when an entity has no explicit icon.
    var defaultSFSymbol: String {
        switch self {
        case .light: return "lightbulb.fill"
        case .switchDomain: return "switch.2"
        case .climate: return "thermometer.medium"
        case .cover: return "blinds.horizontal.closed"
        case .fan: return "fanblades.fill"
        case .mediaPlayer: return "play.tv.fill"
        case .camera: return "video.fill"
        case .scene: return "sparkles"
        case .script: return "scroll.fill"
        case .button: return "button.programmable"
        case .vacuum: return "aqi.medium"
        case .automation: return "gearshape.2.fill"
        case .inputBoolean: return "togglepower"
        case .weather: return "cloud.sun.fill"
        case .sensor: return "gauge.medium"
        case .binarySensor: return "circle.fill"
        case .alarmControlPanel: return "shield.fill"
        case .waterHeater: return "drop.fill"
        case .lock: return "lock.fill"
        case .other: return "square.grid.2x2"
        }
    }

    /// Whether the entity represents something with an on/off or level control.
    var isControllable: Bool {
        switch self {
        case .light, .switchDomain, .climate, .cover, .fan, .mediaPlayer,
             .vacuum, .inputBoolean, .waterHeater, .lock, .alarmControlPanel:
            return true
        case .scene, .script, .button, .automation, .camera, .weather,
             .sensor, .binarySensor, .other:
            return false
        }
    }

    /// Whether the entity is a momentary trigger (invoked, never "on").
    var isActionOnly: Bool {
        switch self {
        case .scene, .script, .button:
            return true
        default:
            return false
        }
    }
}

// MARK: - Entity

/// A single Home Assistant entity together with its latest state & attributes.
struct HAEntity: Identifiable, Codable, Equatable {
    let entityId: String
    let state: String
    let attributes: [String: AnyCodable]
    let lastChanged: String?
    let lastUpdated: String?

    enum CodingKeys: String, CodingKey {
        case entityId = "entity_id"
        case state
        case attributes
        case lastChanged = "last_changed"
        case lastUpdated = "last_updated"
    }

    var id: String { entityId }

    // MARK: Raw helpers

    /// Attribute lookup by key.
    func attribute(_ key: String) -> AnyCodable? { attributes[key] }

    /// Domain parsed from the entity id prefix.
    var domain: HADomain {
        let prefix = entityId.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return HADomain(rawValue: prefix)
    }

    /// Human friendly name from attributes, falling back to the entity id.
    var friendlyName: String {
        if let name = attributes["friendly_name"]?.stringValue, !name.isEmpty {
            return name
        }
        return entityId
    }

    // MARK: State classification

    /// Whether the entity is currently "active"/on.
    var isActive: Bool {
        let s = state.lowercased()
        switch domain {
        case .light, .switchDomain, .fan, .inputBoolean, .automation, .binarySensor:
            return s == "on"
        case .lock:
            return s == "locked"
        case .cover:
            return s == "open" || s == "opening" || (coverPosition ?? 0) > 0
        case .mediaPlayer:
            return s == "playing"
        case .vacuum:
            return s == "cleaning"
        case .climate:
            return s != "off" && s != "unavailable"
        case .waterHeater:
            return s != "off" && s != "unavailable"
        default:
            return s == "on" || s == "open" || s == "home" || s == "playing"
        }
    }

    /// Whether the entity is currently unreachable/unavailable.
    var isUnavailable: Bool {
        let s = state.lowercased()
        return s == "unavailable" || s == "unknown"
    }

    /// A concise, human-readable display string for the current state.
    var stateDisplayText: String {
        if isUnavailable { return state == "unknown" ? "未知" : "不可用" }

        switch domain {
        case .light:
            if let pct = brightnessPercent, state.lowercased() == "on" {
                return "\(pct)%"
            }
            return state.lowercased() == "on" ? "开" : "关"
        case .switchDomain, .inputBoolean, .automation:
            return state.lowercased() == "on" ? "开" : "关"
        case .fan:
            if state.lowercased() == "on", let pct = fanPercentage {
                return "\(pct)%"
            }
            return state.lowercased() == "on" ? "开" : "关"
        case .climate:
            if let current = currentTemperature, let target = targetTemperature {
                return "\(fmt(current))° → \(fmt(target))°"
            }
            if let target = targetTemperature { return "\(fmt(target))°" }
            return hvacModeDisplay
        case .cover:
            if let pos = coverPosition { return "\(pos)%" }
            return stateLabelZh
        case .mediaPlayer:
            if let title = mediaTitle { return title }
            return stateLabelZh
        case .lock:
            return state.lowercased() == "locked" ? "已上锁" : "已解锁"
        case .sensor:
            if let unit = attributes["unit_of_measurement"]?.stringValue {
                return "\(state) \(unit)"
            }
            return state
        case .binarySensor:
            return isActive ? "开" : "关"
        case .weather:
            if let temp = attributes["temperature"]?.doubleValue {
                return "\(fmt(temp))° \(stateLabelZh)"
            }
            return stateLabelZh
        case .vacuum:
            return stateLabelZh
        case .scene, .script, .button:
            return "执行"
        case .camera:
            return isActive ? "录制中" : "空闲"
        case .waterHeater:
            return stateLabelZh
        default:
            return state
        }
    }

    /// A lightweight Chinese label for the raw state string.
    private var stateLabelZh: String {
        switch state.lowercased() {
        case "on": return "开"
        case "off": return "关"
        case "open": return "打开"
        case "opening": return "打开中"
        case "closed": return "关闭"
        case "closing": return "关闭中"
        case "playing": return "播放中"
        case "paused": return "已暂停"
        case "idle": return "空闲"
        case "standby": return "待机"
        case "docked": return "已回充"
        case "cleaning": return "清扫中"
        case "returning": return "返回中"
        case "cool": return "制冷"
        case "heat": return "制热"
        case "heat_cool": return "自动"
        case "auto": return "自动"
        case "dry": return "除湿"
        case "fan_only": return "送风"
        case "off_": return "关"
        case "home": return "在家"
        case "not_home": return "离家"
        default: return state
        }
    }

    /// SF Symbol preferring an explicit attribute icon, then domain default.
    var sfSymbol: String {
        if let icon = attributes["icon"]?.stringValue, !icon.isEmpty {
            // HA icons look like "mdi:sofa"; we can't translate mdi reliably, so
            // only use SF-symbol-looking values (no colon).
            if !icon.contains(":") { return icon }
        }
        return domain.defaultSFSymbol
    }

    // MARK: Light attributes

    /// Brightness as an integer percentage (0...100), from 0...255 brightness.
    var brightnessPercent: Int? {
        guard let raw = attributes["brightness"]?.doubleValue else { return nil }
        return Int((raw / 255.0 * 100.0).rounded())
    }

    /// Minimum supported color-temperature in Kelvin.
    /// Kelvin and mireds are inversely related (K = 1_000_000 / mireds),
    /// so the *maximum* mireds corresponds to the *minimum* Kelvin.
    var minColorTempKelvin: Int? {
        if let k = attributes["min_color_temp_kelvin"]?.intValue { return k }
        if let mired = attributes["max_mireds"]?.doubleValue, mired > 0 {
            return Int(1_000_000.0 / mired)
        }
        return nil
    }

    /// Maximum supported color-temperature in Kelvin.
    /// Kelvin and mireds are inversely related (K = 1_000_000 / mireds),
    /// so the *minimum* mireds corresponds to the *maximum* Kelvin.
    var maxColorTempKelvin: Int? {
        if let k = attributes["max_color_temp_kelvin"]?.intValue { return k }
        if let mired = attributes["min_mireds"]?.doubleValue, mired > 0 {
            return Int(1_000_000.0 / mired)
        }
        return nil
    }

    /// Current color temperature in Kelvin (from kelvin or legacy mireds).
    var colorTempKelvin: Int? {
        if let k = attributes["color_temp_kelvin"]?.intValue { return k }
        if let mired = attributes["color_temp"]?.doubleValue, mired > 0 {
            return Int(1_000_000.0 / mired)
        }
        return nil
    }

    var supportsBrightness: Bool {
        if let modes = attributes["supported_color_modes"]?.stringArrayValue {
            return !modes.contains("onoff") || brightnessPercent != nil
        }
        return attributes["brightness"] != nil
    }

    var supportsColorTemp: Bool {
        if let modes = attributes["supported_color_modes"]?.stringArrayValue {
            return modes.contains("color_temp") || modes.contains("hs") || modes.contains("color_temp_kelvin")
        }
        return minColorTempKelvin != nil
    }

    var supportsRGB: Bool {
        if let modes = attributes["supported_color_modes"]?.stringArrayValue {
            return modes.contains("rgb") || modes.contains("rgbw") || modes.contains("rgbww") || modes.contains("hs") || modes.contains("xy")
        }
        return attributes["rgb_color"] != nil
    }

    /// Convenience alias kept for callers that reason about "color support" generally.
    var supportsColor: Bool { supportsRGB }

    /// True for read-only sensor-like domains.
    var isSensorLike: Bool { domain == .sensor || domain == .binarySensor }

    /// RGB color parsed from `rgb_color` attribute (0...1 components in SwiftUI).
    var rgbColor: (r: Double, g: Double, b: Double)? {
        if let arr = attributes["rgb_color"]?.intArrayValue, arr.count >= 3 {
            return (Double(arr[0]) / 255.0, Double(arr[1]) / 255.0, Double(arr[2]) / 255.0)
        }
        if case .array(let arr)? = attributes["rgb_color"], arr.count >= 3 {
            let comps = arr.compactMap { $0.doubleValue }
            if comps.count >= 3 {
                return (comps[0] / 255.0, comps[1] / 255.0, comps[2] / 255.0)
            }
        }
        return nil
    }

    // MARK: Climate attributes

    var currentTemperature: Double? { attributes["current_temperature"]?.doubleValue }
    var targetTemperature: Double? {
        attributes["temperature"]?.doubleValue
            ?? attributes["target_temp_high"]?.doubleValue
            ?? attributes["target_temp_low"]?.doubleValue
    }
    var minTemp: Double? { attributes["min_temp"]?.doubleValue }
    var maxTemp: Double? { attributes["max_temp"]?.doubleValue }
    var hvacModes: [String] { attributes["hvac_modes"]?.stringArrayValue ?? [] }
    var fanModes: [String] { attributes["fan_modes"]?.stringArrayValue ?? [] }
    var currentFanMode: String? { attributes["fan_mode"]?.stringValue }

    /// Localized label for the current HVAC mode.
    var hvacModeDisplay: String {
        let mode = attributes["hvac_action"]?.stringValue ?? state
        switch mode.lowercased() {
        case "cool": return "制冷"
        case "heat": return "制热"
        case "heat_cool", "auto": return "自动"
        case "dry": return "除湿"
        case "fan_only": return "送风"
        case "off": return "关"
        case "idle": return "待机"
        default: return mode
        }
    }

    // MARK: Cover / fan / media attributes

    /// Cover position 0...100, or "current_position".
    var coverPosition: Int? { attributes["current_position"]?.intValue }
    var volumeLevel: Double? { attributes["volume_level"]?.doubleValue }
    var mediaTitle: String? { attributes["media_title"]?.stringValue }
    var mediaArtist: String? { attributes["media_artist"]?.stringValue }
    var fanPercentage: Int? { attributes["percentage"]?.intValue }

    // MARK: Misc

    /// Battery level percentage, if reported.
    var batteryLevel: Int? { attributes["battery_level"]?.intValue }

    /// Relative path to an entity picture, if one is set.
    var entityPicturePath: String? { attributes["entity_picture"]?.stringValue }

    // MARK: Formatting

    private func fmt(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.1f", value)
    }
}
