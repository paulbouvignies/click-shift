// Button choices and log, in the user's Library folder.
import Foundation

/// Set by build.sh: the version comes from Info.plist, the build is the number of commits.
enum App {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
}

/// Texts of strings.json, in the language of the Mac or the one chosen in the window.
enum Texts {
    static let all: [String: [String: String]] = Bundle.main.url(forResource: "strings", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]

    static var language: String {
        get {
            if let chosen = UserDefaults.standard.string(forKey: "language"), all[chosen] != nil { return chosen }
            return best(for: Locale.preferredLanguages, among: Array(all.keys))
        }
        set { UserDefaults.standard.set(newValue, forKey: "language") }
    }

    /// First language of the Mac that the app knows, else English.
    static func best(for preferred: [String], among known: [String]) -> String {
        preferred.lazy.map { String($0.prefix { $0 != "-" && $0 != "_" }) }.first { known.contains($0) } ?? "en"
    }
}

/// Text in the current language. "{n}" is replaced by the number.
func text(_ key: String, _ number: Int? = nil) -> String {
    let found = Texts.all[Texts.language]?[key] ?? key
    return number.map { found.replacingOccurrences(of: "{n}", with: "\($0)") } ?? found
}

/// What a button can do, in the order of the menus. The names are in strings.json.
/// A choice can also be "key:x": the key x in MyWhoosh.
let actions = ["shift_up", "shift_down", "steer_left", "steer_right", "volume_up", "volume_down", "mute", "play_pause", "next_track", "previous_track", "hud_toggle"]

enum Buttons {
    /// "b" is a simple press on B, "b:double" a double press and "b:long" a long one.
    static let defaults = ["b": "shift_up", "plus": "shift_down", "left": "steer_left", "right": "steer_right",
                           "up": "volume_up", "down": "volume_down", "minus": "play_pause"]
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Click Shift/buttons.json")

    /// Keep only known buttons and actions.
    static func valid(_ mapping: [String: String]) -> [String: String] {
        let names = Set(Side.allCases.flatMap { $0.buttons.values }.flatMap { [$0, "\($0):double", "\($0):long"] })
        return mapping.filter { name, action in
            names.contains(name) && (actions.contains(action)
                || action.range(of: "^key:([a-z0-9]|up|down|left|right|space)$", options: .regularExpression) != nil)
        }
    }

    static func load(from file: URL = file) -> [String: String] {
        guard let data = try? Data(contentsOf: file) else { return defaults }
        guard let mapping = try? JSONDecoder().decode([String: String].self, from: data) else {
            Log.write("\(file.lastPathComponent) ignored: not valid")
            return defaults
        }
        return valid(mapping)
    }

    static func save(_ mapping: [String: String], to file: URL = file) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(valid(mapping)).write(to: file, options: .atomic)
    }
}

/// ~/Library/Logs/Click Shift.log, started again at each launch.
enum Log {
    static let file = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Click Shift.log")
    private static var handle: FileHandle?
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static func start() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try? FileHandle(forWritingTo: file)
    }

    /// Call from the main thread.
    static func write(_ text: String) {
        try? handle?.write(contentsOf: Data("\(time.string(from: Date())) \(text)\n".utf8))
    }
}
