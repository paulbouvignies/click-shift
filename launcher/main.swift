// Runs click_shift.py as a child process. macOS then asks for Bluetooth and Screen
// Recording in the name of this app, whatever terminal is used (Warp, for example,
// does not declare Bluetooth use, so macOS kills the script there).
import AppKit
import WebKit

final class Delegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    let script = Process()
    let page = URLRequest(url: URL(string: "http://127.0.0.1:8787")!, cachePolicy: .reloadIgnoringLocalCacheData)
    let web = WKWebView()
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
        NSApp.activate()
        let folder = Bundle.main.bundleURL.deletingLastPathComponent()
        script.executableURL = folder.appendingPathComponent(".venv/bin/python")
        script.arguments = [folder.appendingPathComponent("click_shift.py").path, "--no-open"]
        script.currentDirectoryURL = folder
        script.terminationHandler = { _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
        do {
            try script.run()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
        web.load(page)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // alert() in the page
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    // the script needs a moment to start its server
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.web.load(self.page) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if script.isRunning { script.terminate() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return false
    }
}

let app = NSApplication.shared
let delegate = Delegate()
let menu = NSMenu()
let item = NSMenuItem()
item.submenu = NSMenu()
item.submenu?.addItem(withTitle: "Quitter Click Shift", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
item.submenu?.insertItem(withTitle: "Fermer la fenêtre", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w", at: 0)
menu.addItem(item)
app.mainMenu = menu
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
