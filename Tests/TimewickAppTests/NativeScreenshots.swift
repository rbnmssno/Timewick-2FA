// Optional artwork export during the synthetic import test. Only the two fixture windows
// are included in the capture. Never invoke the camera or read the production keychain.
import AppKit
import ScreenCaptureKit
import XCTest
@testable import Timewick
@testable import TimewickCore

@MainActor
func captureNativeScreens(into output: URL, vault: Vault, reviewImage: Data) async throws {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("images")
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    if !application.isRunning { application.finishLaunching() }
    let originalAppearance = application.appearance
    defer { application.appearance = originalAppearance }

    let fixture = [("GitHub", "robert@example.com"), ("Google", "studio@example.com"), ("Figma", "robert@example.com")]
    _ = try vault.add(fixture.enumerated().map { index, item in
        Credential(issuer: item.0, account: item.1, secret: Data("Timewick example \(index)".utf8), period: index == 2 ? 60 : 30)
    })
    let suite = "Timewick.artwork." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(vault: vault, defaults: defaults, camera: StillCamera()) // Scan never starts the real camera
    model.theme = .dark
    let controller = AppDelegate(model: model)
    let stage = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 344), styleMask: .borderless, backing: .buffered, defer: false)
    stage.isReleasedWhenClosed = false
    stage.center()
    let art = NSImageView(frame: NSRect(x: 0, y: 0, width: 640, height: 344))
    art.image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent("sea-glass.webp")))
    art.imageScaling = .scaleAxesIndependently
    stage.contentView = art
    stage.orderFront(nil)
    controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    defer { controller.window.orderOut(nil); stage.orderOut(nil) }

    func export(_ name: String) async throws {
        try await Task.sleep(nanoseconds: 200_000_000)
        let window = try XCTUnwrap(controller.window)
        window.setFrameOrigin(NSPoint(x: stage.frame.midX - window.frame.width / 2, y: stage.frame.midY - window.frame.height / 2))
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 220_000_000)
        let content = try await SCShareableContent.currentProcess
        let foreground = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
        let backdrop = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(stage.windowNumber) })
        let display = try XCTUnwrap(content.displays.first { $0.frame.intersects(backdrop.frame) })
        let filter = SCContentFilter(display: display, including: [backdrop, foreground])
        let config = SCStreamConfiguration()
        config.sourceRect = backdrop.frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = 1280; config.height = 688; config.showsCursor = false
        config.scalesToFit = true
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: output.appendingPathComponent(name + ".png"))
    }

    application.activate(ignoringOtherApps: true)
    model.load()
    try await export("overview")
    model.open(.add)
    try await export("add")
    model.readImage(reviewImage)
    for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
    XCTAssertEqual(model.screen, .review)
    try await export("transfer")
    model.reset()
    model.open(.settings)
    try await export("settings-dark")
    model.theme = .light
    // Allow AppKit to finish animating the glass and its foreground before capturing the new appearance.
    try await Task.sleep(for: .seconds(1))
    try await export("settings")
    XCTAssertEqual(controller.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .aqua)
    model.back()
    try await export("overview-light")
    // Quick Code with a usual 52-character key (Base32 of bytes 0...31), the caret at its end as after a paste.
    model.open(.quick)
    model.quickKey = "AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQTCQKRMFYYDENBWHA5DYPQ"
    try await Task.sleep(for: .milliseconds(300))
    func keyField(in view: NSView) -> SetupKeyTextField? {
        (view as? SetupKeyTextField) ?? view.subviews.lazy.compactMap(keyField).first
    }
    if let field = controller.window.contentView.flatMap(keyField) {
        controller.window.makeFirstResponder(field)
        field.currentEditor()?.moveToEndOfDocument(nil)
    }
    try await export("quick-code-light")
    model.theme = .dark
    try await Task.sleep(for: .seconds(1))
    try await export("quick-code")
    model.back()
    // Scan with the still camera, and a long import that scrolls inside the same window.
    model.open(.add)
    model.open(.scan)
    try await export("scan")
    model.back()
    model.readImage(try WindowGeometryTests.qrSheet(count: 12))
    for _ in 0..<400 where model.screen != .review { try await Task.sleep(for: .milliseconds(50)) }
    XCTAssertEqual(model.screen, .review)
    try await export("review-long")
    func scrollViews(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews) }
    if let list = scrollViews(controller.window.contentView!).first, let document = list.documentView {
        list.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? document.frame.height - list.contentView.bounds.height : 0))
        list.reflectScrolledClipView(list.contentView)
    }
    try await export("review-long-end")
    model.reset()
}
