// The MyWhoosh app: its window, its picture and the values read from it.
import AppKit

enum Game {
    static let bundleID = "com.whoosh.whooshgame"

    static var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }
    static var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID }

    /// Biggest window of the game.
    private static func window(_ option: CGWindowListOption) -> (id: CGWindowID, frame: CGRect)? {
        guard let pid = app?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo(option, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return windows.compactMap { window -> (id: CGWindowID, frame: CGRect)? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid, let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (id, frame)
        }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// Screen showing the game.
    static var screen: NSScreen? {
        guard let main = NSScreen.screens.first, let frame = window(.optionOnScreenOnly)?.frame else { return nil }
        // window positions count from the top of the main screen, screens from the bottom
        let centre = NSPoint(x: frame.midX, y: main.frame.maxY - frame.midY)
        return NSScreen.screens.first { $0.frame.contains(centre) }
    }

    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// CGWindowListCreateImage, which the SDK hides since macOS 15. ScreenCaptureKit refuses the windows
    /// of a space that is not shown (error -3811), the normal case here: the game is full screen.
    private static let createImage: CreateImage? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        .map { unsafeBitCast($0, to: CreateImage.self) }

    enum Picture { case closed, refused, image(CGImage) }

    /// Picture of the game, even when another app hides it.
    static func picture() -> Picture {
        guard let window = window(.optionAll), window.frame.width * window.frame.height > 600 * 300 else { return .closed }
        let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        guard let image = createImage?(.null, CGWindowListOption.optionIncludingWindow.rawValue, window.id, options.rawValue)?
            .takeRetainedValue() else { return .refused }
        return .image(image)
    }
}

/// Reads the game every second, and right after each gear change.
final class GameWatcher {
    private static let interval = 1.0
    private static let shiftDelay = 0.25  // MyWhoosh needs a moment to show the new gear
    private static let hold = 4.0  // keep the last good value this long when a reading fails

    /// Under this width in pixels, the small digits are not always readable.
    private static let minWidth = 1280

    /// closed, waiting, reading, small (reading, but the window is too small), permission or error: shown in the window.
    private(set) var state = "closed" { didSet { if state != oldValue { Log.write("game \(state)"); onState?(state) } } }
    var isRiding: Bool { state == "reading" || state == "small" }
    var onState: ((String) -> Void)?
    var onValues: ((RideValues) -> Void)?

    private let reader: Reader
    private let queue = DispatchQueue(label: "game", qos: .userInitiated)
    private var last: [PartialKeyPath<RideValues>: (text: String, date: Date)] = [:]
    private var lastProfile: (profile: RideValues.Profile, date: Date)?
    private var next: Timer?
    private var busy = false, shifted = false

    init(reader: Reader) { self.reader = reader }

    func start() { read() }

    func gearChanged() {
        if busy { shifted = true } else { schedule(in: Self.shiftDelay) }
    }

    private func schedule(in delay: TimeInterval) {
        next?.invalidate()
        next = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in self?.read() }
    }

    private func read() {
        guard CGPreflightScreenCaptureAccess() else {
            state = "permission"
            return schedule(in: Self.interval)
        }
        busy = true
        queue.async { [weak self, reader] in
            let picture = autoreleasepool { () -> (state: String, values: RideValues?) in
                switch Game.picture() {
                case .closed: return ("closed", nil)
                case .refused: return ("error", nil)
                case .image(let image):
                    let values = reader.read(image)
                    return values.isRide ? (image.width < Self.minWidth ? "small" : "reading", values) : ("waiting", nil)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.state = picture.state
                if let values = picture.values { self.onValues?(self.held(values)) }
                self.schedule(in: self.shifted ? Self.shiftDelay : Self.interval)
                self.shifted = false
            }
        }
    }

    /// Fill the gaps with recent values.
    private func held(_ new: RideValues) -> RideValues {
        var values = new
        let now = Date()
        for key in RideValues.texts {
            if let text = new[keyPath: key] {
                last[key] = (text, now)
            } else if let old = last[key], now.timeIntervalSince(old.date) < Self.hold {
                values[keyPath: key] = old.text
            }
        }
        if let profile = new.profile {
            lastProfile = (profile, now)
        } else if let old = lastProfile, now.timeIntervalSince(old.date) < Self.hold {
            values.profile = old.profile
        }
        return values
    }
}
