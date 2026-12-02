import AppKit
import Combine
import SwiftUI

@main
enum TimewickApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model: AppModel
    override init() { model = AppModel(); super.init() }
    init(model: AppModel) { self.model = model; super.init() }
    var window: NSWindow!
    private var themeObservation: AnyCancellable?
    private var sizeObservation: AnyCancellable?
    private var launchImages: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        themeObservation = model.$theme.removeDuplicates().sink { theme in
            NSApp.appearance = theme?.appearance
        }
        buildMenus()
        // The saved accounts set the window's height, so the vault is read before the window first shows.
        model.load()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: WindowLayout.width, height: WindowLayout.height(accounts: model.records.count)),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Timewick 2FA"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        let host = NSHostingView(rootView: MainView(model: model))
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = WindowSurface(content: host, model: model)
        window.center()
        sizeObservation = model.$records.map(\.count).removeDuplicates().dropFirst().sink { [weak self] count in
            self?.fit(accounts: count)
        }
        present()
        if !launchImages.isEmpty {
            model.openImages(launchImages)
            launchImages = []
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let images = urls.filter(\.isFileURL)
        guard !images.isEmpty else { return }
        guard window != nil else { launchImages.append(contentsOf: images); return }
        present()
        model.openImages(images)
    }

    /// The window keeps one size on every screen. Only a change in the number of saved accounts resizes it:
    /// once, with the top edge staying where it is.
    private func fit(accounts count: Int) {
        guard let window else { return }
        let height = WindowLayout.height(accounts: count)
        var rect = window.frame
        guard abs(rect.height - height) >= 0.5 else { return }
        rect.origin.y += rect.height - height
        rect.size.height = height
        if let screen = window.screen, rect.minY < screen.visibleFrame.minY { rect.origin.y = screen.visibleFrame.minY }
        window.setFrame(rect, display: true)
    }

    @objc private func present() {
        window?.makeKeyAndOrderFront(nil)
        model.clock.running = true
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { model.load(); present() }
        return true
    }
    /// The setup key field brings its own field editor, so a click can end with the whole key selected.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { (client as? SetupKeyTextField)?.editor }
    func windowWillClose(_ notification: Notification) { model.clock.running = false; model.reset() }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        model.clock.running = window.occlusionState.contains(.visible)
    }
    func applicationWillTerminate(_ notification: Notification) { model.camera.stop(); model.clearClipboard() }
    @objc private func addAccounts() { present(); model.open(.add, from: .add) }
    @objc private func settings() { present(); model.open(.settings, from: .settings) }
    @objc private func quickCode() { present(); model.open(.quick, from: .quick) }
    @objc private func pasteQR() { model.paste() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(addAccounts): return model.vaultAvailable && model.screen == .list
        // Quick Code never touches the vault, so it works even when the Keychain can't be read.
        case #selector(quickCode): return model.screen == .list
        case #selector(pasteQR): return model.vaultAvailable && (model.screen == .list || model.screen == .add) && !model.busy
        default: return true
        }
    }

    private func buildMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title); item.submenu = menu; return menu
        }
        let application = menu("Timewick 2FA")
        application.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        application.addItem(.separator())
        application.addItem(withTitle: "Quit Timewick 2FA", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        file.addItem(withTitle: "Add Accounts…", action: #selector(addAccounts), keyEquivalent: "n").target = self
        file.addItem(withTitle: "Quick Code", action: #selector(quickCode), keyEquivalent: "k").target = self
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        // The field editor handles Paste while editing a name. Everywhere else it imports a QR image.
        NSApp.mainMenu = bar
    }

    @objc func paste(_ sender: Any?) { if validateMenuItem(NSMenuItem(title: "", action: #selector(pasteQR), keyEquivalent: "")) { model.paste() } }
}
