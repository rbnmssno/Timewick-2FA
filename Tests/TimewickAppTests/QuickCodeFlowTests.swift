import AppKit
import XCTest
@testable import Timewick
@testable import TimewickCore

/// Quick Code with fictional keys, a temporary keychain and private pasteboards only.
final class QuickCodeFlowTests: XCTestCase {
    /// RFC 6238 test secret "12345678901234567890", grouped the way services print it.
    let key = "GEZD GNBV GY3T QOJQ GEZD GNBV GY3T QOJQ"

    private func temporaryVault() throws -> (Vault, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pass = Array(UUID().uuidString.utf8)
        var keychain: SecKeychain?
        let status = pass.withUnsafeBytes {
            SecKeychainCreate(dir.appendingPathComponent("quick.keychain").path, UInt32(pass.count), $0.baseAddress, false, nil, &keychain)
        }
        XCTAssertEqual(status, errSecSuccess)
        let kc = try XCTUnwrap(keychain)
        let vault = Vault(service: "Timewick.quick." + UUID().uuidString, directory: dir, keychain: kc)
        return (vault, { SecKeychainDelete(kc); try? FileManager.default.removeItem(at: dir) })
    }

    @MainActor func testQuickCodeLeavesNothingBehind() throws {
        let (vault, cleanup) = try temporaryVault()
        defer { cleanup() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = AppModel(vault: vault, clipboard: board)
        XCTAssertFalse(model.vaultAvailable, "Quick Code doesn't wait for the Keychain")

        model.open(.quick, from: .quick)
        XCTAssertEqual(model.screen, .quick)
        XCTAssertEqual(model.focus, .quickKey)
        XCTAssertNil(model.quickCredential)
        XCTAssertFalse(model.quickKeyInvalid, "an empty field is not an error")

        model.quickKey = key
        let credential = try XCTUnwrap(model.quickCredential)
        XCTAssertEqual(credential.code(at: Date(timeIntervalSince1970: 59)), "287082")
        model.quickKey = key.lowercased() + "\n"
        XCTAssertEqual(model.quickCredential?.id, credential.id, "the same key keeps the same result while typing")

        model.quickKey = key + "1"
        XCTAssertNil(model.quickCredential, "an invalid key leaves no old result")
        XCTAssertTrue(model.quickKeyInvalid)

        model.quickKey = key
        let current = try XCTUnwrap(model.quickCredential)
        let now = Date()
        let code = current.code(at: now)
        XCTAssertTrue(model.copy(code, for: current, date: now))
        XCTAssertEqual(board.string(forType: .string), code)
        XCTAssertEqual(code.count, 6, "copied without the space between the groups")
        XCTAssertEqual(model.copied, current.id)
        XCTAssertEqual(try vault.load(), [], "nothing reaches the vault")

        model.back()
        XCTAssertEqual(model.screen, .list)
        XCTAssertEqual(model.focus, .quick, "focus returns to the key button")
        XCTAssertEqual(model.quickKey, "")
        XCTAssertNil(model.quickCredential)

        model.open(.quick, from: .quick)
        model.quickKey = key
        model.reset()
        XCTAssertEqual(model.quickKey, "")
        XCTAssertNil(model.quickCredential)
    }

    /// ⌘K through the real menu, focus in the secure field, ⌘V routed to its field editor, Return copies.
    @MainActor func testMenuFocusPasteAndReturnInTheWindow() throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        if !application.isRunning { application.finishLaunching() }
        let (vault, cleanup) = try temporaryVault()
        defer { cleanup() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = "Timewick.quick." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(vault: vault, clipboard: board, defaults: defaults)
        let controller = AppDelegate(model: model)
        controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        func pump(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

        let file = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "File")?.submenu)
        let quick = try XCTUnwrap(file.item(withTitle: "Quick Code"))
        let add = try XCTUnwrap(file.item(withTitle: "Add Accounts…"))
        XCTAssertEqual(quick.keyEquivalent, "k")
        model.vaultAvailable = false
        XCTAssertTrue(controller.validateMenuItem(quick), "available without the Keychain")
        XCTAssertFalse(controller.validateMenuItem(add))
        model.vaultAvailable = true

        let commandK = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                      windowNumber: window.windowNumber, context: nil, characters: "k",
                                                      charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40))
        XCTAssertTrue(try XCTUnwrap(NSApp.mainMenu).performKeyEquivalent(with: commandK))
        XCTAssertEqual(model.screen, .quick)
        XCTAssertFalse(controller.validateMenuItem(quick), "not offered again from Quick Code itself")

        var editor: SetupKeyEditor?
        for _ in 0..<100 where editor == nil {
            pump(0.02)
            editor = window.firstResponder as? SetupKeyEditor
        }
        let fieldEditor = try XCTUnwrap(editor, "the setup key field has keyboard focus")
        let field = try XCTUnwrap(fieldEditor.field)
        XCTAssertTrue(fieldEditor.isFieldEditor)
        XCTAssertFalse(field is NSSecureTextField, "the key is shown as plain text")

        // In the key window AppKit sends Edit ▸ Paste down the responder chain from the first responder.
        // The first one that takes paste: must be the key field's editor, not the QR image import further up.
        let paste = try XCTUnwrap(NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Paste")?.action)
        var handler: NSResponder? = window.firstResponder
        while let responder = handler, !responder.responds(to: paste) { handler = responder.nextResponder }
        XCTAssertTrue(handler === fieldEditor, "⌘V reaches the key field, not the QR image import")

        // The field editor's own paste path, fed from a private pasteboard.
        let keyBoard = NSPasteboard.withUniqueName()
        defer { keyBoard.releaseGlobally() }
        keyBoard.declareTypes([.string], owner: nil)
        keyBoard.setString(key, forType: .string)
        XCTAssertTrue(fieldEditor.readSelection(from: keyBoard))
        pump(0.1)
        XCTAssertEqual(model.quickKey, key)
        XCTAssertEqual(field.stringValue, key, "visible in the field")
        let length = (key as NSString).length
        XCTAssertEqual(fieldEditor.selectedRange(), NSRange(location: length, length: 0), "pasting leaves the caret at the end")
        let credential = try XCTUnwrap(model.quickCredential)

        // A click is a mouse-down whose mouse-up (and any drag) waits in the queue, as when a person clicks.
        func click(in view: NSView, from start: CGFloat = 0.5, dragTo stop: CGFloat? = nil) throws {
            func event(_ type: NSEvent.EventType, _ share: CGFloat) throws -> NSEvent {
                let spot = view.convert(NSPoint(x: view.bounds.width * share, y: view.bounds.midY), to: nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            if let stop { NSApp.postEvent(try event(.leftMouseDragged, stop), atStart: false) }
            NSApp.postEvent(try event(.leftMouseUp, stop ?? start), atStart: false)
            fieldEditor.mouseDown(with: try event(.leftMouseDown, start))
            pump(0.05)
        }
        let whole = NSRange(location: 0, length: length)

        try click(in: field)
        XCTAssertEqual(fieldEditor.selectedRange(), whole, "a single click on the active field right after pasting selects the whole key")

        fieldEditor.doCommand(by: #selector(NSResponder.insertNewline(_:))) // Return
        pump(0.1)
        let copied = try XCTUnwrap(board.string(forType: .string), "Return copies the code")
        XCTAssertTrue([Date(), Date().addingTimeInterval(-1)].map { credential.code(at: $0) }.contains(copied))

        fieldEditor.moveRight(nil)
        XCTAssertEqual(fieldEditor.selectedRange(), NSRange(location: length, length: 0), "arrows move the caret and don't select again")
        try click(in: field)
        XCTAssertEqual(fieldEditor.selectedRange(), whole, "a click after copying selects the whole key, after the mouse-up")
        try click(in: field)
        XCTAssertEqual(fieldEditor.selectedRange(), whole, "every single click does")

        try click(in: field, from: 0.3, dragTo: 0.6)
        let dragged = fieldEditor.selectedRange()
        XCTAssertGreaterThan(dragged.length, 0)
        XCTAssertLessThan(dragged.length, length, "dragging keeps selecting a part")

        fieldEditor.insertText("Q", replacementRange: fieldEditor.selectedRange())
        XCTAssertEqual(fieldEditor.selectedRange().length, 0, "typing is not interrupted")
        XCTAssertNotEqual(model.quickKey, key)

        // Leaving by keyboard and coming back selects the whole key at once.
        window.makeFirstResponder(nil)
        XCTAssertTrue(window.makeFirstResponder(field))
        pump(0.05)
        let typed = (model.quickKey as NSString).length
        XCTAssertEqual((window.firstResponder as? NSTextView)?.selectedRange(), NSRange(location: 0, length: typed), "Tab back into the field selects the key")

        // A usual 52-character key wraps onto a second line and shows whole, in the system font.
        model.quickKey = "AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQTCQKRMFYYDENBWHA5DYPQ" // Base32 of bytes 0...31
        pump(0.2)
        let measure = try XCTUnwrap(field.cell?.copy() as? NSTextFieldCell)
        let wide = NSRect(x: 0, y: 0, width: field.bounds.width, height: 10_000)
        measure.stringValue = "W"
        let oneLine = measure.cellSize(forBounds: wide).height
        measure.stringValue = model.quickKey
        XCTAssertGreaterThanOrEqual(field.bounds.height + 0.5, measure.cellSize(forBounds: wide).height, "the whole key fits")
        XCTAssertGreaterThan(field.bounds.height, oneLine * 1.5, "it takes a second line")
        XCTAssertEqual(field.font?.pointSize, NSFont.systemFontSize)

        // Esc goes back and forgets the key.
        (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump(0.1)
        XCTAssertEqual(model.screen, .list)
        XCTAssertEqual(model.quickKey, "")
        model.open(.quick, from: .quick)
        model.quickKey = key
        pump(0.1)
        window.performClose(nil)
        XCTAssertEqual(model.quickKey, "", "closing the window forgets the key")
        XCTAssertNil(model.quickCredential)
    }
}
