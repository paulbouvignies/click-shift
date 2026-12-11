// Sends keys to MyWhoosh and media keys to the Mac. Needs the Accessibility permission.
import AppKit
import Carbon.HIToolbox

enum Game {
    static let bundleID = "com.whoosh.whooshgame"

    static var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
    static var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID }

    /// Screen showing the biggest window of the game.
    static var screen: NSScreen? {
        guard let pid = app?.processIdentifier, let main = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let frames = windows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
            .compactMap { $0[kCGWindowBounds as String] as? NSDictionary }
            .compactMap { CGRect(dictionaryRepresentation: $0) }
        guard let biggest = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        // window positions count from the top of the main screen, screens from the bottom
        let centre = NSPoint(x: biggest.midX, y: main.frame.maxY - biggest.midY)
        return NSScreen.screens.first { $0.frame.contains(centre) }
    }
}

enum Keys {
    private static let media: [String: Int] = [
        "volume_up": Int(NX_KEYTYPE_SOUND_UP), "volume_down": Int(NX_KEYTYPE_SOUND_DOWN), "mute": Int(NX_KEYTYPE_MUTE),
        "play_pause": Int(NX_KEYTYPE_PLAY), "next_track": Int(NX_KEYTYPE_NEXT), "previous_track": Int(NX_KEYTYPE_PREVIOUS),
    ]
    private static let game = ["shift_up": "k", "shift_down": "i"]  // MyWhoosh shortcuts
    private static let named = ["up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow,
                                "right": kVK_RightArrow, "space": kVK_Space]
    private static let usDigits = ["0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
                                   "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9]

    /// Run an action of click_shift.py. Returns false for an unknown one.
    @discardableResult
    static func run(_ action: String) -> Bool {
        if let key = media[action] {
            pressMedia(key)
        } else if let key = game[action] ?? (action.hasPrefix("key:") ? String(action.dropFirst(4)) : nil) {
            guard let code = keyCode(for: key) else { return false }
            pressInGame(code)
        } else {
            return false
        }
        return true
    }

    /// Straight to MyWhoosh when another app is in front, so that shifting can still work.
    private static func pressInGame(_ code: CGKeyCode) {
        guard let app = Game.app else { return }
        let inFront = Game.isInFront
        func send(down: Bool) {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
            event.flags = []
            if inFront { event.post(tap: .cghidEventTap) } else { event.postToPid(app.processIdentifier) }
        }
        send(down: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { send(down: false) }
    }

    private static func pressMedia(_ key: Int) {
        for (state, flags) in [(0xA, 0xA00), (0xB, 0xB00)] {  // down, up
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(flags)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: key << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Key that types this character with the current keyboard layout (A is not at the same place on AZERTY).
    static func keyCode(for key: String) -> CGKeyCode? {
        if let code = named[key] { return CGKeyCode(code) }
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
            let found: CGKeyCode? = data.withUnsafeBytes { bytes in
                guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
                for code in 0..<UInt16(50) {
                    var dead: UInt32 = 0, length = 0
                    var characters = [UniChar](repeating: 0, count: 4)
                    UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                   OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &characters)
                    if length == 1, String(utf16CodeUnits: characters, count: 1) == key { return code }
                }
                return nil
            }
            if let found { return found }
        }
        // digits need Shift on some layouts: use the key of the number row
        return usDigits[key].map { CGKeyCode($0) }
    }
}

/// Ctrl+Alt+H from any app.
final class HotKey {
    private static var action: (() -> Void)?
    private var reference: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            HotKey.action?()
            return noErr
        }, 1, &type, nil, nil)
        RegisterEventHotKey(UInt32(Keys.keyCode(for: "h") ?? CGKeyCode(kVK_ANSI_H)), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x434C_4B53, id: 1), GetApplicationEventTarget(), 0, &reference)
    }
}
