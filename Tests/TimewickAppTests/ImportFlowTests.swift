import XCTest
import AppKit
import CoreImage.CIFilterBuiltins
import Security
@testable import Timewick
@testable import TimewickCore

final class ImportFlowTests: XCTestCase {
    // The public RFC test key, never a user account.
    let enrollment = "otpauth://totp/Example:fixture?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    // Single-part Google transfer with three fictional accounts.
    let transfer = "otpauth-migration://offline?data=CjwKF0V4YW1wbGUgRHJvcGJveCBmaXh0dXJlEhJyb2JlcnRAZXhhbXBsZS5jb20aB0Ryb3Bib3ggASgBMAIKNgoSVGltZXdpY2sgZXhhbXBsZSAwEhJyb2JlcnRAZXhhbXBsZS5jb20aBkdpdEh1YiABKAEwAgo6ChZFeGFtcGxlIE5vdGlvbiBmaXh0dXJlEhJzdHVkaW9AZXhhbXBsZS5jb20aBk5vdGlvbiABKAEwAhABGAEgACgT"

    func testRecognizesGoogleTransferImage() throws {
        let decoded = try QRImages.payloads(in: image(transfer))
        var parser = QRImport()
        XCTAssertEqual(try parser.ingest(XCTUnwrap(decoded.first))?.map(\.issuer), ["Dropbox", "GitHub", "Notion"])
    }

    @MainActor
    func testDroppingNewerGoogleExportOpensReview() async throws {
        // Single-account transfer, envelope version 2, with the public RFC test key.
        let uri = "otpauth-migration://offline?data=Ci4KFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEgdmaXh0dXJlGgdFeGFtcGxlIAEoATACEAIYASgR"
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(try image(uri), forType: .png)
        let model = AppModel(clipboard: board)
        model.vaultAvailable = true
        model.open(.add)
        XCTAssertTrue(model.drop(from: board))
        for _ in 0..<250 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.screen, .review)
        let account = try XCTUnwrap(model.candidates.first)
        XCTAssertEqual(account.issuer, "Example")
        XCTAssertEqual(account.account, "fixture")
        XCTAssertEqual(model.selected, [account.id])
        XCTAssertTrue(model.canSave)
        XCTAssertEqual(account.code(at: Date(timeIntervalSince1970: 59)), "287082")
    }

    func image(_ uri: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(uri.utf8)
        let qr = try XCTUnwrap(filter.outputImage)
        let bounds = qr.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: .white).cropped(to: bounds)
        let padded = qr.composited(over: white).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext(options: [.useSoftwareRenderer: true])
        return try XCTUnwrap(context.pngRepresentation(of: padded, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
    }

    @MainActor
    func testQRToReviewToKeychainAndRelaunch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pass = Array(UUID().uuidString.utf8)
        var keychain: SecKeychain?
        let status = pass.withUnsafeBytes { bytes in
            SecKeychainCreate(dir.appendingPathComponent("fixture.keychain").path, UInt32(pass.count), bytes.baseAddress, false, nil, &keychain)
        }
        XCTAssertEqual(status, errSecSuccess)
        let kc = try XCTUnwrap(keychain)
        defer { SecKeychainDelete(kc) }
        let vault = Vault(service: "Timewick.tests." + UUID().uuidString, directory: dir, keychain: kc)
        let png = try image(enrollment)
        XCTAssertEqual(try QRImages.payloads(in: png), [enrollment])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = AppModel(vault: vault, clipboard: board)
        model.load()
        XCTAssertTrue(model.vaultAvailable)
        XCTAssertTrue(model.records.isEmpty)
        board.setData(png, forType: .png)
        model.paste()
        for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(model.screen, .review)
        XCTAssertTrue(model.canSave)
        XCTAssertTrue(try vault.load().isEmpty)
        model.save()
        XCTAssertEqual(model.screen, .list)
        let reopened = AppModel(vault: vault)
        reopened.load()
        let record = try XCTUnwrap(reopened.records.first)
        XCTAssertEqual(record.code(at: Date(timeIntervalSince1970: 59)), "287082")
        let date = Date(timeIntervalSince1970: 59)
        model.copy(record.code(at: date), for: record, date: date)
        XCTAssertEqual(board.string(forType: .string), "287082")
        XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
        board.clearContents()
        board.setString("Other content", forType: .string)
        model.clearClipboard()
        XCTAssertEqual(board.string(forType: .string), "Other content")
        let same = Credential(issuer: record.issuer, account: record.account, secret: record.secret)
        let different = Credential(issuer: record.issuer, account: record.account, secret: Data([5, 4, 3, 2, 1]))
        XCTAssertEqual(try vault.add([same, different]).count, 2)
        let hotp = Credential(issuer: "Counter", account: "fixture", secret: record.secret, kind: .hotp)
        _ = try vault.add([hotp])
        XCTAssertEqual(try vault.advance(hotp.id, from: 0).last?.counter, 1)
        XCTAssertEqual(try vault.advance(hotp.id, from: 0).last?.counter, 1)
        XCTAssertEqual(try vault.remove(record.id).count, 2)

        if let path = ProcessInfo.processInfo.environment["TIMEWICK_SCREENSHOTS"] {
            let gallery = Vault(service: "Timewick.artwork." + UUID().uuidString, directory: dir, keychain: kc)
            try await captureNativeScreens(into: URL(fileURLWithPath: path), vault: gallery, reviewImage: try image(transfer))
        }
    }
}
