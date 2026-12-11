// Button choices and log, in the user's Library folder.
import Foundation

struct Action {
    let id, label: String

    /// A choice can also be "key:x": the key x in MyWhoosh.
    static let all = [
        Action(id: "shift_up", label: "Vitesse +"),
        Action(id: "shift_down", label: "Vitesse −"),
        Action(id: "volume_up", label: "Volume +"),
        Action(id: "volume_down", label: "Volume −"),
        Action(id: "mute", label: "Couper le son"),
        Action(id: "play_pause", label: "Lecture / pause"),
        Action(id: "next_track", label: "Piste suivante"),
        Action(id: "previous_track", label: "Piste précédente"),
        Action(id: "hud_toggle", label: "Afficher / masquer le HUD"),
    ]
}

enum Buttons {
    static let defaults = ["b": "shift_up", "plus": "shift_down", "up": "volume_up", "down": "volume_down", "minus": "play_pause"]
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Click Shift/buttons.json")

    /// Keep only known buttons and actions.
    static func valid(_ mapping: [String: String]) -> [String: String] {
        let names = Set(Side.allCases.flatMap { $0.buttons.values })
        return mapping.filter { name, action in
            names.contains(name) && (Action.all.contains { $0.id == action }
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
