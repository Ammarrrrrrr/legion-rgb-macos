import Foundation

enum Brightness: String, Codable, CaseIterable, Identifiable {
    case low = "Low"
    case high = "High"

    var id: Self { self }
    var hardwareValue: UInt8 { self == .low ? 1 : 2 }
}

enum Direction: String, Codable, CaseIterable, Identifiable {
    case left = "Left"
    case right = "Right"

    var id: Self { self }
}

enum SwipeMode: String, Codable, CaseIterable, Identifiable {
    case change = "Change"
    case fill = "Fill"

    var id: Self { self }
}

/// The effect list of L5P-Keyboard-RGB. Raw values are upstream's names, used in JSON
/// files and on the command line.
enum EffectKind: String, CaseIterable, Identifiable {
    case staticColor = "Static"
    case breath = "Breath"
    case smooth = "Smooth"
    case wave = "Wave"
    case lightning = "Lightning"
    case ambientLight = "AmbientLight"
    case smoothWave = "SmoothWave"
    case swipe = "Swipe"
    case disco = "Disco"
    case christmas = "Christmas"
    case fade = "Fade"
    case temperature = "Temperature"
    case ripple = "Ripple"

    var id: Self { self }

    /// Effects the keyboard controller animates by itself. Everything else is driven
    /// from here by rewriting static colors.
    var isBuiltIn: Bool { [.staticColor, .breath, .smooth, .wave].contains(self) }
    var takesColors: Bool { [.staticColor, .breath, .lightning, .swipe, .fade, .ripple].contains(self) }
    var takesDirection: Bool { [.wave, .smoothWave, .swipe].contains(self) }
    var takesSpeed: Bool { ![.staticColor, .ambientLight, .christmas, .temperature].contains(self) }
    var speedRange: ClosedRange<Int> { isBuiltIn ? 1...4 : 1...10 }

    var title: String {
        switch self {
        case .staticColor: "Static"
        case .ambientLight: "Ambient"
        case .smoothWave: "Smooth Wave"
        default: rawValue
        }
    }

    var symbol: String {
        switch self {
        case .staticColor: "square.fill"
        case .breath: "wind"
        case .smooth: "circle.lefthalf.filled"
        case .wave: "water.waves"
        case .lightning: "bolt.fill"
        case .ambientLight: "display"
        case .smoothWave: "rainbow"
        case .swipe: "arrow.left.and.right"
        case .disco: "sparkles"
        case .christmas: "gift.fill"
        case .fade: "moon.zzz.fill"
        case .temperature: "thermometer.medium"
        case .ripple: "dot.radiowaves.left.and.right"
        }
    }

    var summary: String {
        switch self {
        case .staticColor: "Fixed colors per zone."
        case .breath: "Zones pulse in their colors (keyboard firmware)."
        case .smooth: "All zones cycle through the spectrum (keyboard firmware)."
        case .wave: "A rainbow wave across the zones (keyboard firmware)."
        case .lightning: "A random zone flashes in its color and fades out."
        case .ambientLight: "Zones follow the colors on screen. Needs Screen Recording permission."
        case .smoothWave: "Red, green, blue and magenta sweep across the keyboard."
        case .swipe: "Your zone colors move from side to side."
        case .disco: "Random colors on random zones."
        case .christmas: "Festive red, yellow, green and blue patterns."
        case .fade: "Lights fade out after inactivity and come back on any input."
        case .temperature: "Green to red with the CPU temperature (SMC sensor TC0P)."
        case .ripple: "Pressed keys light their zone and ripple outward. Needs Input Monitoring permission."
        }
    }

    static func named(_ name: String) -> EffectKind? {
        allCases.first { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame }
    }
}

/// Settings that only some effects use; stored inside the effect in upstream's JSON.
struct EffectOptions: Equatable {
    var swipeMode: SwipeMode = .change
    var cleanWithBlack = false
    var ambientFPS = 30
    var saturationBoost = 0.0
}

struct Zone: Codable, Equatable {
    var rgb: [UInt8]
    var enabled: Bool
}

struct Profile: Equatable, Identifiable {
    var id = UUID()
    var name: String?
    var zones: [Zone]
    var effect: EffectKind
    var options = EffectOptions()
    var direction: Direction = .left
    var speed = 1
    var brightness: Brightness = .low

    /// Twelve bytes, R G B per zone from left to right; disabled zones are black.
    var rgbArray: [UInt8] { zones.flatMap { $0.enabled ? $0.rgb : [0, 0, 0] } }

    static let `default` = Profile(
        zones: Profile.zones([[255, 0, 64], [255, 64, 0], [0, 160, 255], [140, 0, 255]]),
        effect: .staticColor)

    static let off = Profile(zones: Profile.zones(Array(repeating: [0, 0, 0], count: 4)), effect: .staticColor)

    static func zones(_ colors: [[UInt8]]) -> [Zone] {
        colors.map { Zone(rgb: $0, enabled: true) }
    }

    static func zones(fromArray array: [UInt8]) -> [Zone] {
        let padded = array + Array(repeating: 0, count: max(0, 12 - array.count))
        return (0..<4).map { Zone(rgb: Array(padded[$0 * 3..<$0 * 3 + 3]), enabled: true) }
    }

    /// Exactly four zones of three bytes, whatever a file contained.
    mutating func normalize() {
        zones = (0..<4).map { i in
            guard i < zones.count else { return Zone(rgb: [0, 0, 0], enabled: true) }
            let rgb = zones[i].rgb + [0, 0, 0]
            return Zone(rgb: Array(rgb.prefix(3)), enabled: zones[i].enabled)
        }
        speed = min(max(speed, 1), 10)
    }
}

extension Profile: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case zones = "rgb_zones"
        case effect, direction, speed, brightness
    }

    /// The payload of upstream's tagged effects, e.g. {"Swipe": {"mode": "Fill", "clean_with_black": true}}.
    private struct Parameters: Codable {
        var mode: SwipeMode?
        var clean_with_black: Bool?
        var fps: Int?
        var saturation_boost: Double?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        zones = try c.decodeIfPresent([Zone].self, forKey: .zones) ?? Profile.default.zones
        direction = try c.decodeIfPresent(Direction.self, forKey: .direction) ?? .left
        speed = try c.decodeIfPresent(Int.self, forKey: .speed) ?? 1
        brightness = try c.decodeIfPresent(Brightness.self, forKey: .brightness) ?? .low

        // serde writes unit variants as "Static" and the others as {"Name": {...}}.
        if let plain = try? c.decode(String.self, forKey: .effect) {
            guard let kind = EffectKind.named(plain) else {
                throw DecodingError.dataCorruptedError(forKey: .effect, in: c, debugDescription: "Unknown effect \(plain)")
            }
            effect = kind
        } else {
            let tagged = try c.decode([String: Parameters].self, forKey: .effect)
            guard let (key, parameters) = tagged.first, let kind = EffectKind.named(key) else {
                throw DecodingError.dataCorruptedError(forKey: .effect, in: c, debugDescription: "Unknown effect")
            }
            effect = kind
            options.swipeMode = parameters.mode ?? .change
            options.cleanWithBlack = parameters.clean_with_black ?? false
            options.ambientFPS = parameters.fps ?? 30
            options.saturationBoost = parameters.saturation_boost ?? 0
        }
        normalize()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(zones, forKey: .zones)
        switch effect {
        case .smoothWave, .swipe:
            let p = Parameters(mode: options.swipeMode, clean_with_black: options.cleanWithBlack)
            try c.encode([effect.rawValue: p], forKey: .effect)
        case .ambientLight:
            let p = Parameters(fps: options.ambientFPS, saturation_boost: options.saturationBoost)
            try c.encode([effect.rawValue: p], forKey: .effect)
        default:
            try c.encode(effect.rawValue, forKey: .effect)
        }
        try c.encode(direction, forKey: .direction)
        try c.encode(speed, forKey: .speed)
        try c.encode(brightness, forKey: .brightness)
    }
}

/// Upstream's custom effect file: a list of color steps, optionally looped.
struct CustomEffect: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable {
        enum Kind: String, Codable {
            case set = "Set"
            case transition = "Transition"
        }

        var rgbArray: [UInt8]
        var stepType: Kind
        var brightness: UInt8
        var steps: Int
        var delayBetweenSteps: Int
        var sleep: Int

        private enum CodingKeys: String, CodingKey {
            case rgbArray = "rgb_array"
            case stepType = "step_type"
            case brightness, steps
            case delayBetweenSteps = "delay_between_steps"
            case sleep
        }
    }

    var id = UUID()
    var name: String?
    var steps: [Step]
    var shouldLoop: Bool

    private enum CodingKeys: String, CodingKey {
        case name
        case steps = "effect_steps"
        case shouldLoop = "should_loop"
    }
}

/// settings.json, in upstream's layout so the files can be shared with the Windows/Linux app.
struct Settings: Codable {
    var profiles: [Profile] = []
    var effects: [CustomEffect] = []
    var currentProfile: Profile = .default

    private enum CodingKeys: String, CodingKey {
        case profiles, effects
        case currentProfile = "current_profile"
        case uiState = "ui_state"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        effects = try c.decodeIfPresent([CustomEffect].self, forKey: .effects) ?? []
        currentProfile = (try? c.decode(Profile.self, forKey: .currentProfile))
            ?? (try? c.decode(Profile.self, forKey: .uiState))
            ?? .default
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(profiles, forKey: .profiles)
        try c.encode(effects, forKey: .effects)
        try c.encode(currentProfile, forKey: .currentProfile)
    }

    /// `LEGION_KEYBOARD_CONFIG` overrides the location, as upstream.
    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["LEGION_KEYBOARD_CONFIG"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/LegionRGB/settings.json")
    }

    /// Returns the saved settings, or nil when there is no settings file yet.
    static func load() -> Settings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Settings.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSON.encode(self).write(to: Settings.url, options: .atomic)
    }
}

enum JSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
