// Tells a press, a double press and a long press apart, and holds an action as long as its button.
//
// A button with only a simple press answers at once. With a double or a long press, it has to wait:
// the simple press then starts when the button is released, or 0.3 s later if a double press is possible.
import Foundation

final class Presses {
    static let doubleDelay = 0.3, longDelay = 0.5
    /// A quick press on a held action, such as steering, lasts this long.
    static let tapLength = 0.25

    /// Action of a button. The names are "a", "a:double" and "a:long".
    var action: (String) -> String? = { _ in nil }
    /// Start an action. Returns what to do when the button is released, for an action that lasts.
    var start: (String) -> (() -> Void)? = { _ in nil }
    /// Run something later. Returns a way to cancel it. Replaced in the tests.
    var later: (TimeInterval, @escaping () -> Void) -> () -> Void = { delay, work in
        let timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in work() }
        return timer.invalidate
    }

    private enum State {
        case waiting(cancel: () -> Void)  // held down, not long enough yet for a long press
        case tapped(cancel: () -> Void)  // released, a second press can come
        case started(release: (() -> Void)?)
    }
    private var states: [String: State] = [:]

    func down(_ button: String) {
        let double = action("\(button):double"), long = action("\(button):long")
        switch states.removeValue(forKey: button) {
        case .tapped(let cancel):
            cancel()
            if let double { return begin(double, button) }
        case .waiting(let cancel): cancel()
        case .started(let release): release?()
        case nil: break
        }
        if double == nil, long == nil { return begin(action(button), button) }
        states[button] = .waiting(cancel: later(Self.longDelay) { [weak self] in
            self?.begin(long ?? self?.action(button), button)
        })
    }

    func up(_ button: String) {
        switch states.removeValue(forKey: button) {
        case .started(let release): release?()
        case .waiting(let cancel):
            cancel()
            guard action("\(button):double") != nil else { return tap(button) }
            states[button] = .tapped(cancel: later(Self.doubleDelay) { [weak self] in
                self?.states[button] = nil
                self?.tap(button)
            })
        case .tapped, nil: break
        }
    }

    /// Let go of everything, before the app closes.
    func releaseAll() {
        for state in states.values {
            switch state {
            case .waiting(let cancel), .tapped(let cancel): cancel()
            case .started(let release): release?()
            }
        }
        states = [:]
    }

    private func begin(_ action: String?, _ button: String) {
        states[button] = .started(release: action.flatMap(start))
    }

    private func tap(_ button: String) {
        guard let release = action(button).flatMap(start) else { return }
        _ = later(Self.tapLength, release)
    }
}
