import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Timewick

final class ImageDropTests: XCTestCase {
    let payload = "otpauth://totp/Drop:fixture?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    private func samplePNG() throws -> Data {
        let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(payload.utf8)])!
        let qr = try XCTUnwrap(filter.outputImage)
        let canvas = CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -4, dy: -4))
        let pixels = qr.composited(over: canvas).transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        return try XCTUnwrap(CIContext().pngRepresentation(of: pixels, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
    }

    @MainActor func testDropAFileFromListAndImageDataFromAdd() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let image = try samplePNG()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try image.write(to: url)
        let model = AppModel(clipboard: board)
        model.vaultAvailable = true
        let surface = WindowSurface(content: NSView(), model: model)
        XCTAssertTrue(surface.registeredDraggedTypes.contains(.fileURL))
        XCTAssertTrue(surface.registeredDraggedTypes.contains(.png))
        XCTAssertTrue(Set(NSFilePromiseReceiver.readableDraggedTypes).isSubset(of: Set(surface.registeredDraggedTypes.map(\.rawValue))))
        XCTAssertTrue(board.writeObjects([url as NSURL]))
        XCTAssertTrue(model.drop(from: board))
        XCTAssertEqual(model.screen, .add)
        try await verifyReview(model)

        model.back()
        board.clearContents()
        let bitmap = NSPasteboardItem()
        bitmap.setData(image, forType: .png)
        XCTAssertTrue(board.writeObjects([bitmap]))
        XCTAssertTrue(model.drop(from: board))
        try await verifyReview(model)
        XCTAssertFalse(model.drop(from: board))  // A second drop cannot replace an open review.
    }

    @MainActor func testDockFileOpenFromList() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try samplePNG().write(to: url)
        let model = AppModel()
        model.vaultAvailable = true
        model.openImages([url])
        try await verifyReview(model)
        model.openImages([url])
        XCTAssertEqual(model.screen, .review)
        XCTAssertEqual(model.candidates.count, 1)
    }

    @MainActor private func verifyReview(_ model: AppModel) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(12))
        while model.busy && clock.now < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(model.screen, .review, model.notice ?? "Import did not reach review")
        XCTAssertEqual(model.candidates.map(\.issuer), ["Drop"])
        XCTAssertTrue(model.records.isEmpty)
    }

    @MainActor func testTextDoesNotOpenImport() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("plain text", forType: .string)
        let model = AppModel(clipboard: board)
        model.vaultAvailable = true
        XCTAssertFalse(model.drop(from: board))
        XCTAssertEqual(model.screen, .list)
    }

    @MainActor func testPromisedScreenshotDeliveryAndCleanup() async throws {
        let promise = ScreenshotPromise(png: try samplePNG())
        let values = try await ImageDrop.decode([.promise(promise)])
        XCTAssertEqual(values, [payload])
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(promise.directory).path))
    }
}

// Stand in for the floating Screenshot thumbnail: it writes a file only when AppKit asks.
private final class ScreenshotPromise: NSFilePromiseReceiver {
    let png: Data
    var directory: URL?
    init(png: Data) { self.png = png; super.init() }
    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) { nil }
    override var fileNames: [String] { ["Screenshot.png"] }
    override func receivePromisedFiles(atDestination destinationDir: URL, options: [AnyHashable: Any] = [:],
                                       operationQueue: OperationQueue, reader: @escaping (URL, Error?) -> Void) {
        directory = destinationDir
        let url = destinationDir.appendingPathComponent(fileNames[0])
        operationQueue.addOperation {
            do { try self.png.write(to: url); reader(url, nil) }
            catch { reader(url, error) }
        }
    }
}
