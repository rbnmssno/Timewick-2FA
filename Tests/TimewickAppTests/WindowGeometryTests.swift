import AppKit
import CoreImage
import XCTest
@testable import Timewick
@testable import TimewickCore

/// A camera that never starts: screens and screenshots of Scan without touching the real camera.
final class StillCamera: Camera {
    override func start(onScan: @escaping (String) -> Void) {}
    override func stop() {}
}

/// The real window on a temporary keychain with synthetic accounts: one size on every screen, and a
/// single resize, top edge fixed, only when the number of saved accounts changes.
final class WindowGeometryTests: XCTestCase {
    private func pump(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func account(_ index: Int) -> Credential {
        Credential(issuer: "Fixture \(index)", account: "user\(index)@example.com", secret: Data("Timewick geometry \(index)".utf8))
    }

    /// A PNG with one QR per fictional otpauth account, laid out in a grid.
    static func qrSheet(count: Int) throws -> Data {
        let cell = 240, columns = 4, rows = (count + columns - 1) / columns
        let context = try XCTUnwrap(CGContext(data: nil, width: columns * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: columns * cell, height: rows * cell))
        let ci = CIContext()
        for index in 0..<count {
            // A distinct, fictional 16-symbol Base32 key (10 bytes) for each code.
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
            let key = String((0..<16).map { alphabet[(index * 7 + $0 * 3) % 32] })
            let payload = "otpauth://totp/Fixture:review\(index)@example.com?secret=\(key)&issuer=Fixture"
            let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(payload.utf8), "inputCorrectionLevel": "M"]))
            let code = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 5, y: 5))
            let image = try XCTUnwrap(ci.createCGImage(code, from: code.extent))
            let x = (index % columns) * cell + 20, y = (rows - 1 - index / columns) * cell + 20
            context.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
        }
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    @MainActor func testOneSizeOnEveryScreenAndOneResizePerAccountCount() async throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        if !application.isRunning { application.finishLaunching() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pass = Array(UUID().uuidString.utf8)
        var keychain: SecKeychain?
        _ = pass.withUnsafeBytes { SecKeychainCreate(dir.appendingPathComponent("geometry.keychain").path, UInt32(pass.count), $0.baseAddress, false, nil, &keychain) }
        let kc = try XCTUnwrap(keychain)
        defer { SecKeychainDelete(kc) }
        let vault = Vault(service: "Timewick.geometry." + UUID().uuidString, directory: dir, keychain: kc)
        _ = try vault.add((0..<3).map(account))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = "Timewick.geometry." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(vault: vault, clipboard: board, defaults: defaults, camera: StillCamera())
        let controller = AppDelegate(model: model)
        controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }

        XCTAssertEqual(window.frame.size, NSSize(width: 382, height: 233), "three accounts set the size before the window first shows")
        pump(0.3)
        var resizes = 0, moves = 0
        let center = NotificationCenter.default
        let watchers = [center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { _ in resizes += 1 },
                        center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: nil) { _ in moves += 1 }]
        defer { watchers.forEach(center.removeObserver) }
        let start = window.frame

        func scrollViews(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews) }
        /// True when the visible pane's scroll view shows all of its content.
        func fitsWithoutScrolling() -> Bool {
            scrollViews(window.contentView!).filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && !($0.documentView is NSTextView) }
                .allSatisfy { ($0.documentView?.frame.height ?? 0) <= $0.contentView.bounds.height + 0.5 }
        }

        model.open(.quick, from: .quick)
        pump(0.3)
        model.quickKey = "GEZD GNBV GY3T QOJQ GEZD GNBV GY3T QOJQ"
        pump(0.2)
        XCTAssertTrue(fitsWithoutScrolling(), "Quick Code with a usual key needs no scrolling at 233 pt")
        model.quickKey = "AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQTCQKRMFYYDENBWHA5DYPQ"
        pump(0.2)
        model.quickKey = String(repeating: "ABCDEFGH234567", count: 14) // a very long key scrolls inside
        pump(0.2)
        model.quickKey = "not a key"
        pump(0.2)
        model.back()
        pump(0.2)

        model.open(.settings, from: .settings)
        pump(0.3)
        XCTAssertTrue(fitsWithoutScrolling(), "Settings needs no scrolling at 233 pt")
        model.theme = .light
        pump(0.4)
        model.theme = .dark
        pump(0.4)
        model.hideCodes = true
        pump(0.1)
        model.hideCodes = false
        model.back()
        pump(0.2)

        /// The pane's own scroll view lets every part be reached, and the footer stays in the window.
        func everythingReachable(_ screen: String) throws {
            let panes = scrollViews(window.contentView!).filter { !($0.documentView is NSTextView) }
            let pane = try XCTUnwrap(panes.first, "\(screen) scrolls when a long notice leaves too little room")
            let document = try XCTUnwrap(pane.documentView)
            XCTAssertGreaterThan(document.frame.height, pane.contentView.bounds.height, screen)
            pane.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? document.frame.height - pane.contentView.bounds.height : 0))
            pane.reflectScrolledClipView(pane.contentView)
            XCTAssertEqual(pane.contentView.documentVisibleRect.maxY, document.frame.height, accuracy: 1, "\(screen): the bottom can be reached")
            XCTAssertGreaterThan(pane.convert(pane.bounds, to: nil).minY, 40, "\(screen): the footer keeps its place below")
        }
        let longNotice = "This QR code isn't a two-factor sign-in code. Show the transfer code from Google Authenticator, or choose another image of it."
        model.open(.add, from: .add)
        pump(0.2)
        XCTAssertTrue(fitsWithoutScrolling(), "Add fits at 233 pt")
        model.notice = longNotice
        pump(0.3)
        try everythingReachable("Add")
        model.open(.scan, from: .scan)
        pump(0.3)
        model.notice = longNotice
        pump(0.3)
        try everythingReachable("Scan")
        model.back()
        pump(0.2)
        model.notice = nil

        model.readImage(try Self.qrSheet(count: 12))
        // Task.sleep, not a nested run loop: the decoding continues on the main actor.
        for _ in 0..<400 where model.screen != .review { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.screen, .review)
        XCTAssertEqual(model.candidates.count, 12)
        pump(0.3)
        let review = try XCTUnwrap(scrollViews(window.contentView!).first { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 },
                                   "a long review scrolls")
        let document = try XCTUnwrap(review.documentView)
        review.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? document.frame.height - review.contentView.bounds.height : 0))
        review.reflectScrolledClipView(review.contentView)
        pump(0.2)
        XCTAssertEqual(review.contentView.documentVisibleRect.maxY, document.frame.height, accuracy: 1, "the last candidate can be reached")
        model.back()
        model.back()
        pump(0.2)
        let order = model.records.map(\.id)
        model.move(order[2], before: order[0])
        pump(0.3)
        model.notice = "The clipboard is unavailable."
        pump(0.3)
        let list = try XCTUnwrap(scrollViews(window.contentView!).first)
        XCTAssertLessThan(list.contentView.bounds.height, 185, "a notice takes room from the list, not from the window")
        XCTAssertGreaterThan(list.convert(list.bounds, to: nil).minY, 0)
        model.notice = nil
        pump(0.2)

        XCTAssertEqual(resizes, 0, "no screen, key, notice, theme, import or reorder resized the window")
        XCTAssertEqual(moves, 0)
        XCTAssertEqual(window.frame, start)

        // Fewer than three accounts keep the three-row height.
        model.remove(model.records[0])
        pump(0.2)
        XCTAssertEqual(resizes, 0)
        XCTAssertEqual(window.frame, start)

        // Two more accounts make four: one resize, top edge in place.
        _ = try vault.add([account(7), account(8)])
        model.load()
        pump(0.2)
        XCTAssertEqual(model.records.count, 4)
        XCTAssertEqual(window.frame.height, 295)
        XCTAssertEqual(window.frame.maxY, start.maxY, "the top edge stays")
        XCTAssertEqual(window.frame.minX, start.minX)
        XCTAssertEqual(resizes, 1, "one resize for the new count")

        model.remove(model.records[3])
        pump(0.2)
        XCTAssertEqual(window.frame, start, "back to three rows")
        XCTAssertEqual(resizes, 2)
    }
}
