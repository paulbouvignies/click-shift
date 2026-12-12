// Click Shift: Zwift Click v2 controllers and ride overlay for MyWhoosh.
import AppKit
import CoreBluetooth
import WebKit

final class Delegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let web = WKWebView()
    let overlay = Overlay()
    let controllers = Controllers()
    let updates = Updates()
    let presses = Presses()
    let watcher: GameWatcher
    var mapping = Buttons.load()
    var hotKey: HotKey?
    var activity: NSObjectProtocol?
    var shownPermissions: [String: Bool]?
    var lowBattery: Set<Side> = []
    var pageReady = false

    lazy var window: NSWindow = {
        // smaller on a small screen
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1080, height: 820)
        let scale = min(1, screen.width / 1080, screen.height / 820)
        let size = NSSize(width: 1080 * scale, height: 820 * scale)
        web.pageZoom = scale
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Click Shift"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("large")
        window.contentView = web
        window.setContentSize(size)  // fixed: only the position is remembered
        return window
    }()

    init(reader: Reader) {
        watcher = GameWatcher(reader: reader)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.start()
        Log.write("Click Shift \(App.version), build \(App.build)")
        // macOS slows down the timers of hidden apps, which would freeze the overlay and the controllers
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "ride")
        web.navigationDelegate = self  // the window only appears once the page is ready
        web.configuration.userContentController.add(self, name: "app")
        if let page = Bundle.main.url(forResource: "ui", withExtension: "html") {
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        hotKey = HotKey { [weak self] in self?.overlay.toggle() }
        watcher.onValues = { [weak self] in self?.overlay.update($0) }
        watcher.onState = { [weak self] in self?.send(["type": "game", "state": $0]) }
        presses.action = { [weak self] in self?.mapping[$0] }
        presses.start = { [weak self] in self?.start($0) }
        controllers.onPress = { [weak self] in self?.pressed($1, on: $0) }
        controllers.onRelease = { [weak self] in self?.presses.up($1) }
        controllers.onChange = { [weak self] in self?.changed($0, $1) }
        watcher.start()
        controllers.start()
        updates.onAvailable = { [weak self] _ in self?.sendConfig() }
        updates.start()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.showPermissions() }
        if UserDefaults.standard.bool(forKey: "autoOpen"), Game.app == nil { openGame() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        presses.releaseAll()
    }

    // MARK: controllers

    func pressed(_ button: String, on side: Side) {
        Log.write("\(side): \(button)")
        send(["type": "press", "side": side.rawValue, "button": button])
        presses.down(button)
    }

    /// Returns how to end an action that lasts as long as the button.
    func start(_ action: String) -> (() -> Void)? {
        Log.write("action \(action)")
        if action == "hud_toggle" {
            overlay.toggle()
        } else if !AXIsProcessTrusted() {  // macOS would drop the key without a word
            overlay.showToast(text("need_accessibility"))
        } else {
            let release = Keys.start(action)
            if action == "shift_up" || action == "shift_down" { watcher.gearChanged() }
            return release
        }
        return nil
    }

    func changed(_ side: Side, _ state: ControllerState) {
        sendState(side, state)
        if let battery = state.battery, battery <= 15, lowBattery.insert(side).inserted {
            overlay.showToast(text("low_\(side)", battery))
        }
        if state.status == "disconnected" {
            // warn during a ride only, and not for a short cut
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self, self.watcher.isRiding,
                      ["disconnected", "scanning"].contains(self.controllers.state(of: side).status) else { return }
                self.overlay.showToast(text("lost_\(side)"))
            }
        }
    }

    // MARK: window

    func send(_ message: [String: Any]) {
        guard pageReady, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        web.evaluateJavaScript("receive(\(String(decoding: data, as: UTF8.self)))")
    }

    func sendConfig() {
        send(["type": "config", "mapping": mapping, "defaults": Buttons.defaults, "actions": actions,
              "texts": Texts.all[Texts.language] ?? [:], "language": Texts.language,
              "version": App.version, "update": updates.available?.version as Any? ?? NSNull(),
              "languages": Texts.all.map { [$0.key, $0.value["name"] ?? $0.key] }.sorted { $0[1] < $1[1] },
              "autoOpen": UserDefaults.standard.bool(forKey: "autoOpen")])
    }

    func sendState(_ side: Side, _ state: ControllerState) {
        send(["type": "state", "puck": ["side": side.rawValue, "status": state.status,
                                        "battery": state.battery as Any? ?? NSNull(), "pressed": state.pressed.sorted()]])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        sendConfig()
        send(["type": "game", "state": watcher.state])
        Side.allCases.forEach { sendState($0, controllers.state(of: $0)) }
        shownPermissions = nil
        showPermissions()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "mapping":
            guard let new = body["mapping"] as? [String: String] else { return }
            do {
                try Buttons.save(new)
                mapping = Buttons.valid(new)
            } catch {
                alert(text("save_failed"), error.localizedDescription)
            }
            sendConfig()
        case "language":
            guard let language = body["language"] as? String, Texts.all[language] != nil else { return }
            Texts.language = language
            app.mainMenu = mainMenu()
            sendConfig()
        case "open-game": openGame()
        case "releases": NSWorkspace.shared.open(updates.available?.page ?? Updates.releases)
        case "auto-open": UserDefaults.standard.set(body["on"] as? Bool ?? false, forKey: "autoOpen")
        case "allow": allow(body["permission"] as? String ?? "")
        default: break
        }
    }

    func alert(_ message: String, _ detail: String = "") {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    /// Open MyWhoosh, or bring it to the front.
    func openGame() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Game.bundleID) else {
            return alert(text("game_missing"), text("game_missing_detail"))
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { DispatchQueue.main.async { self.alert(text("game_failed"), error.localizedDescription) } }
        }
    }

    // MARK: permissions, shown in the guide

    func showPermissions() {
        let allowed = ["bluetooth": CBManager.authorization == .allowedAlways, "screen": CGPreflightScreenCaptureAccess(),
                       "accessibility": AXIsProcessTrusted()]
        if !pageReady || allowed == shownPermissions { return }
        shownPermissions = allowed
        Log.write("permissions \(allowed)")
        send(["type": "permissions", "allowed": allowed])
    }

    func allow(_ permission: String) {
        let panes = ["bluetooth": "Privacy_Bluetooth", "screen": "Privacy_ScreenCapture", "accessibility": "Privacy_Accessibility"]
        guard let pane = panes[permission] else { return }
        // adds the app to the list in System Settings
        if permission == "accessibility" {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        } else if permission == "screen" {
            CGRequestScreenCaptureAccess()
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

func mainMenu() -> NSMenu {
    let menu = NSMenu(), item = NSMenuItem(), items = NSMenu()
    items.addItem(withTitle: text("close_window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    items.addItem(withTitle: text("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    item.submenu = items
    menu.addItem(item)
    return menu
}

// ClickShift --picture values.json 1920 1080 overlay.png: draw the overlay into a file
let arguments = CommandLine.arguments
if arguments.count == 6, arguments[1] == "--picture", let width = Double(arguments[3]), let height = Double(arguments[4]) {
    let values = try JSONDecoder().decode(RideValues.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[2])))
    try Overlay.picture(values, size: NSSize(width: width, height: height))?.write(to: URL(fileURLWithPath: arguments[5]))
    exit(0)
}

let app = NSApplication.shared
guard let font = Bundle.main.url(forResource: "Rubik-Italic", withExtension: "ttf"), let reader = Reader(font: font) else {
    fatalError("the font is missing from the app")
}
let delegate = Delegate(reader: reader)
app.mainMenu = mainMenu()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
