import XCTest
import AppKit
import CoreImage.CIFilterBuiltins
import Security
@testable import Timewick
@testable import TimewickCore

/// Reordering the list: order saved in the Keychain array, keyboard moves, and the reorder drag never
/// being mistaken for a QR image drop. Fictional accounts in a temporary keychain only.
final class ReorderTests: XCTestCase {
    private var directory: URL!
    private var keychain: SecKeychain!
    private var vault: Vault!
    private var service: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pass = Array(UUID().uuidString.utf8)
        var created: SecKeychain?
        let status = pass.withUnsafeBytes { bytes in
            SecKeychainCreate(directory.appendingPathComponent("reorder.keychain").path, UInt32(pass.count), bytes.baseAddress, false, nil, &created)
        }
        XCTAssertEqual(status, errSecSuccess)
        keychain = try XCTUnwrap(created)
        service = "Timewick.reorder." + UUID().uuidString
        vault = Vault(service: service, directory: directory, keychain: keychain)
    }

    override func tearDownWithError() throws {
        if let keychain { SecKeychainDelete(keychain) }
        try? FileManager.default.removeItem(at: directory)
    }

    private func fixtures() throws -> [Credential] {
        let records = ["Alpha", "Bravo", "Charlie", "Delta"].enumerated().map { index, name in
            Credential(issuer: name, account: "fixture", secret: Data([UInt8(index + 1), 2, 3, 4, 5]))
        }
        return try vault.add(records)
    }

    private func names(_ records: [Credential]) -> [String] { records.map(\.issuer) }

    func testVaultMoveKeepsOrderAcrossReload() throws {
        let saved = try fixtures()
        XCTAssertEqual(names(try vault.move(saved[3].id, before: saved[0].id)), ["Delta", "Alpha", "Bravo", "Charlie"])
        XCTAssertEqual(names(try vault.move(saved[3].id, before: nil)), ["Alpha", "Bravo", "Charlie", "Delta"])
        XCTAssertEqual(names(try vault.move(saved[0].id, before: saved[2].id)), ["Bravo", "Alpha", "Charlie", "Delta"])
        XCTAssertEqual(names(try vault.move(saved[1].id, before: saved[1].id)), ["Bravo", "Alpha", "Charlie", "Delta"])
        // A fresh read, as after relaunch, sees the same order and the same secrets.
        let reloaded = try Vault(service: service, directory: directory, keychain: keychain).load()
        XCTAssertEqual(names(reloaded), ["Bravo", "Alpha", "Charlie", "Delta"])
        XCTAssertEqual(reloaded.map(\.secret), [saved[1], saved[0], saved[2], saved[3]].map(\.secret))
    }

    func testVaultMoveWithMissingAccountChangesNothing() throws {
        let saved = try fixtures()
        XCTAssertThrowsError(try vault.move(UUID(), before: saved[0].id))
        XCTAssertThrowsError(try vault.move(saved[0].id, before: UUID()))
        XCTAssertEqual(names(try vault.load()), ["Alpha", "Bravo", "Charlie", "Delta"])
    }

    @MainActor
    func testModelMovesByDropAndByKeyboard() throws {
        let saved = try fixtures()
        let model = AppModel(vault: vault, clipboard: .withUniqueName())
        model.load()
        model.move(saved[2].id, before: saved[0].id)
        XCTAssertEqual(names(model.records), ["Charlie", "Alpha", "Bravo", "Delta"])
        model.move(saved[2].id, by: 1)
        XCTAssertEqual(names(model.records), ["Alpha", "Charlie", "Bravo", "Delta"])
        XCTAssertEqual(model.focus, .code(saved[2].id))
        model.move(saved[3].id, by: 1)          // already last: nothing happens
        model.move(saved[0].id, by: -1)         // already first: nothing happens
        model.move(saved[1].id, by: 1)
        XCTAssertEqual(names(model.records), ["Alpha", "Charlie", "Delta", "Bravo"])
        XCTAssertNil(model.notice)
        XCTAssertEqual(names(try vault.load()), names(model.records))
    }

    func testDropSlotsAtRowEdgesAndAfterScrolling() {
        XCTAssertEqual(AccountLayout.slot(y: -1, count: 8), 0)
        XCTAssertEqual(AccountLayout.slot(y: 30, count: 8), 0)
        XCTAssertEqual(AccountLayout.slot(y: 31, count: 8), 1)
        XCTAssertEqual(AccountLayout.slot(y: 130 + 186, count: 8), 5)
        XCTAssertEqual(AccountLayout.slot(y: 495, count: 8), 8)
    }

    @MainActor
    func testQRStillOpensReviewAfterReordering() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let saved = try fixtures()
        let model = AppModel(vault: vault, clipboard: .withUniqueName())
        model.load()
        model.move(saved[2].id, before: saved[0].id)
        XCTAssertEqual(model.records.first?.id, saved[2].id)
        XCTAssertEqual(model.screen, .list)

        // A real QR image dropped on the list still opens the import.
        let png = try qrPNG("otpauth://totp/Example:fixture?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        board.clearContents()
        board.setData(png, forType: .png)
        XCTAssertTrue(model.drop(from: board))
        for _ in 0..<250 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(model.screen, .review)
        XCTAssertEqual(model.candidates.first?.issuer, "Example")
    }

    private func qrPNG(_ text: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        let qr = try XCTUnwrap(filter.outputImage)
        let white = CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -4, dy: -4))
        let image = qr.composited(over: white).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return try XCTUnwrap(CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
    }
}
