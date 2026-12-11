// Click Shift: runs click_shift.py (controllers and game reading), shows its window,
// draws the overlay and sends the keys.
//
// The script writes one JSON message per line on its standard output:
//   {"hud": {...}}        new ride values
//   {"action": "..."}     a button was pressed
// macOS asks for the permissions in the name of this app, also for the script.
import AppKit
import CoreBluetooth
import WebKit

final class Delegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let folder = Bundle.main.bundleURL.deletingLastPathComponent()
    let page = URLRequest(url: URL(string: "http://127.0.0.1:8787")!, cachePolicy: .reloadIgnoringLocalCacheData)
    let web = WKWebView()
    let overlay = Overlay()
    var hotKey: HotKey?
    var script: Process?
    var starts: [Date] = []
    var quitting = false
    var buffer = Data()
    var shownPermissions = ""

    lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Click Shift"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("fixed")
        window.contentView = web
        window.setContentSize(NSSize(width: 760, height: 660))  // fixed: only the position is remembered
        return window
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        web.navigationDelegate = self  // before load: the window only appears once the page is ready
        web.uiDelegate = self
        web.configuration.userContentController.add(self, name: "app")
        hotKey = HotKey { [weak self] in self?.overlay.toggle() }
        startScript()
        web.load(page)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.showPermissions() }
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        quitting = true
        script?.terminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return false
    }

    // MARK: script

    func startScript() {
        starts = starts.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        let process = Process(), output = Pipe()
        process.executableURL = folder.appendingPathComponent(".venv/bin/python")
        process.arguments = [folder.appendingPathComponent("click_shift.py").path, "--no-open"]
        process.currentDirectoryURL = folder
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { self.receive(data) }
        }
        process.terminationHandler = { _ in DispatchQueue.main.async { self.scriptStopped() } }
        buffer = Data()
        script = process
        do {
            try process.run()
        } catch {
            fail("Python est introuvable. Suis l’installation du README, puis rouvre Click Shift.\n\n\(error.localizedDescription)")
        }
    }

    /// A crash of the script must not end the ride: start it again, unless it keeps failing.
    func scriptStopped() {
        if quitting { return }
        if starts.count >= 4 {
            fail("Le programme qui lit les manettes s’arrête sans cesse. Le détail est dans click-shift.log, à côté de l’app.")
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if !self.quitting { self.startScript() } }
        }
    }

    func fail(_ message: String) {
        quitting = true
        let alert = NSAlert()
        alert.messageText = "Click Shift doit s’arrêter"
        alert.informativeText = message
        alert.runModal()
        NSApp.terminate(nil)
    }

    struct Message: Decodable {
        let hud: RideValues?
        let action: String?
    }

    func receive(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<end]
            buffer = Data(buffer[buffer.index(after: end)...])
            guard let message = try? JSONDecoder().decode(Message.self, from: line) else { continue }
            if let values = message.hud { overlay.update(values) }
            if let action = message.action {
                if action == "hud_toggle" {
                    overlay.toggle()
                } else if !AXIsProcessTrusted() {  // macOS would drop the key without a word
                    overlay.showToast("Autorise Click Shift dans Réglages Système > Accessibilité")
                } else if !Keys.run(action) {
                    NSLog("unknown action %@", action)
                }
            }
        }
    }

    // MARK: permissions, shown in the guide

    func showPermissions() {
        let state = ["bluetooth": CBManager.authorization == .allowedAlways,
                     "screen": CGPreflightScreenCaptureAccess(),
                     "accessibility": AXIsProcessTrusted()]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: .sortedKeys) else { return }
        let json = String(decoding: data, as: UTF8.self)
        if json == shownPermissions { return }
        web.evaluateJavaScript("showPermissions(\(json)); true") { result, _ in
            if result != nil { self.shownPermissions = json }
        }
    }

    /// "Autoriser" was clicked in the guide.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let name = message.body as? String else { return }
        let panes = ["bluetooth": "Privacy_Bluetooth", "screen": "Privacy_ScreenCapture", "accessibility": "Privacy_Accessibility"]
        guard let pane = panes[name] else { return }
        // adds the app to the list in System Settings
        if name == "accessibility" {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        } else if name == "screen" {
            CGRequestScreenCaptureAccess()
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    // MARK: web page

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        shownPermissions = ""
        showPermissions()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // the script needs a moment to start its server
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.web.load(self.page) }
    }

    // alert() in the page
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }
}

let app = NSApplication.shared

// ClickShift --picture values.json 1920 1080 overlay.png: draw the overlay into a file
let arguments = CommandLine.arguments
if arguments.count == 6, arguments[1] == "--picture", let width = Double(arguments[3]), let height = Double(arguments[4]) {
    let values = try JSONDecoder().decode(RideValues.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[2])))
    try Overlay.picture(values, size: NSSize(width: width, height: height))?.write(to: URL(fileURLWithPath: arguments[5]))
    exit(0)
}

let delegate = Delegate()
let menu = NSMenu()
let item = NSMenuItem()
item.submenu = NSMenu()
item.submenu?.addItem(withTitle: "Fermer la fenêtre", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
item.submenu?.addItem(withTitle: "Quitter Click Shift", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
menu.addItem(item)
app.mainMenu = menu
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
