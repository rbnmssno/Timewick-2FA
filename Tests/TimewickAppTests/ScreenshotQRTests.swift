import XCTest
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
@testable import Timewick

/// Synthetic screenshots only: generated QR codes with fictional accounts and the public RFC test key,
/// drawn into large Retina-sized canvases. No personal images are read.
final class ScreenshotQRTests: XCTestCase {
    private let enrollment = "otpauth://totp/Example:fixture?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Example"
    private let second = "otpauth://totp/Other:fixture2?secret=JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP&issuer=Other"
    // Single-part Google transfer with three fictional accounts (same fixture as ImportFlowTests).
    private let transfer = "otpauth-migration://offline?data=CjwKF0V4YW1wbGUgRHJvcGJveCBmaXh0dXJlEhJyb2JlcnRAZXhhbXBsZS5jb20aB0Ryb3Bib3ggASgBMAIKNgoSVGltZXdpY2sgZXhhbXBsZSAwEhJyb2JlcnRAZXhhbXBsZS5jb20aBkdpdEh1YiABKAEwAgo6ChZFeGFtcGxlIE5vdGlvbiBmaXh0dXJlEhJzdHVkaW9AZXhhbXBsZS5jb20aBk5vdGlvbiABKAEwAhABGAEgACgT"

    // 6K Retina display (Pro Display XDR), full-screen capture.
    private let screen = CGSize(width: 6016, height: 3384)

    func testSmallDenseTransferNearEdgeOfRetinaScreenshot() throws {
        let png = try screenshot(codes: [.init(text: transfer, module: 2, origin: CGPoint(x: 5826, y: 3204))])
        XCTAssertEqual(try QRImages.payloads(in: png), [transfer])
    }

    func testSmallEnrollmentInDarkInvertedScreenshot() throws {
        let png = try screenshot(codes: [.init(text: enrollment, module: 2, origin: CGPoint(x: 12, y: 3276), inverted: true)],
                                 dark: true)
        XCTAssertEqual(try QRImages.payloads(in: png), [enrollment])
    }

    func testSeveralCodesOnOneScreenWithoutDuplicates() throws {
        let png = try screenshot(codes: [
            .init(text: enrollment, module: 3, origin: CGPoint(x: 300, y: 400)),
            .init(text: second, module: 3, origin: CGPoint(x: 2600, y: 1300)),
            .init(text: enrollment, module: 4, origin: CGPoint(x: 4300, y: 2200)),
        ])
        XCTAssertEqual(Set(try QRImages.payloads(in: png)), [enrollment, second])
        XCTAssertEqual(try QRImages.payloads(in: png).count, 2)
    }

    @MainActor func testDropFullScreenshotWithDownloadLinkAndTransfer() async throws {
        let png = try screenshot(codes: [
            .init(text: "https://example.com/download", module: 6, origin: CGPoint(x: 170, y: 140)),
            .init(text: transfer, module: 2, origin: CGPoint(x: 5710, y: 3100), inverted: true)
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try png.write(to: url)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects([url as NSURL]))
        let model = AppModel(clipboard: board)
        model.vaultAvailable = true
        XCTAssertTrue(model.drop(from: board))
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(20))
        while model.busy && clock.now < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(model.screen, .review, model.notice ?? "Expected review")
        XCTAssertEqual(Set(model.candidates.map(\.issuer)), ["Dropbox", "GitHub", "Notion"])
        XCTAssertTrue(model.records.isEmpty)
    }

    func testTransparentCaptureIsFlattened() throws {
        for lightInk in [false, true] {
            let png = try screenshot(codes: [.init(text: enrollment, module: 4, origin: CGPoint(x: 800, y: 600),
                                                   inverted: lightInk, clearBackground: true)],
                                     size: CGSize(width: 2400, height: 1600), transparent: true)
            XCTAssertEqual(try QRImages.payloads(in: png), [enrollment])
        }
    }

    func testRotatedOrientationIsRespected() throws {
        let png = try screenshot(codes: [.init(text: enrollment, module: 4, origin: CGPoint(x: 900, y: 500))],
                                 size: CGSize(width: 2400, height: 1600), orientation: .right)
        XCTAssertEqual(try QRImages.payloads(in: png), [enrollment])
    }

    func testEmptyAndUnrelatedScreenshotsFindNothing() throws {
        let empty = try screenshot(codes: [], size: CGSize(width: 2880, height: 1800))
        XCTAssertThrowsError(try QRImages.payloads(in: empty)) { XCTAssertTrue($0 is ImageImportError) }
        let busy = try screenshot(codes: [], noise: true)
        XCTAssertThrowsError(try QRImages.payloads(in: busy)) { error in
            guard case ImageImportError.noQR = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try QRImages.payloads(in: Data("not an image".utf8)))
    }

    // MARK: Synthetic screenshots

    private struct Code {
        var text: String
        var module: Int
        var origin: CGPoint      // top-left corner, in pixels from the top-left of the screen
        var inverted = false
        var clearBackground = false
    }

    /// The QR matrix at one pixel per module as a grey image; `inverted` gives light modules on black.
    private func qrMatrix(_ text: String, inverted: Bool = false) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        var output = try XCTUnwrap(filter.outputImage)
        if inverted {
            let invert = CIFilter.colorInvert()
            invert.inputImage = output
            output = try XCTUnwrap(invert.outputImage)
        }
        let rgb = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
        let gray = try XCTUnwrap(CGContext(data: nil, width: rgb.width, height: rgb.height, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        gray.draw(rgb, in: CGRect(x: 0, y: 0, width: rgb.width, height: rgb.height))
        return try XCTUnwrap(gray.makeImage())
    }

    private func screenshot(codes: [Code], size: CGSize? = nil, dark: Bool = false, noise: Bool = true,
                            transparent: Bool = false, orientation: CGImagePropertyOrientation = .up) throws -> Data {
        let size = size ?? screen
        let width = Int(size.width), height = Int(size.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if !transparent {
            // Window-like background: a gradient, panels and rows of "text".
            let colors = dark ? [CGColor(gray: 0.12, alpha: 1), CGColor(gray: 0.2, alpha: 1)]
                              : [CGColor(red: 0.93, green: 0.95, blue: 0.98, alpha: 1), CGColor(red: 0.8, green: 0.86, blue: 0.95, alpha: 1)]
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            if noise {
                var seed: UInt64 = 42
                func random(_ bound: Int) -> Int {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return Int((seed >> 33) % UInt64(bound))
                }
                context.setFillColor(dark ? CGColor(gray: 0.85, alpha: 0.8) : CGColor(gray: 0.15, alpha: 0.8))
                for _ in 0..<1_500 {
                    context.fill(CGRect(x: random(width), y: random(height), width: 8 + random(220), height: 6 + random(10)))
                }
            }
        }
        for code in codes {
            let quiet = 4
            let plain = try qrMatrix(code.text)
            let side = (plain.width + 2 * quiet) * code.module
            let rect = CGRect(x: code.origin.x, y: size.height - code.origin.y - CGFloat(side), width: CGFloat(side), height: CGFloat(side))
            let inner = rect.insetBy(dx: CGFloat(quiet * code.module), dy: CGFloat(quiet * code.module))
            context.interpolationQuality = .none
            if code.clearBackground {
                // Only the modules are painted; everything else stays transparent.
                context.saveGState()
                context.clip(to: inner, mask: try qrMatrix(code.text, inverted: true))
                context.setFillColor(CGColor(gray: code.inverted ? 1 : 0, alpha: 1))
                context.fill(inner)
                context.restoreGState()
            } else if code.inverted {
                // Dark mode: light modules on a dark background.
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(rect)
                context.draw(try qrMatrix(code.text, inverted: true), in: inner)
            } else {
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(rect)
                context.draw(plain, in: inner)
            }
        }
        var image = try XCTUnwrap(context.makeImage())
        if orientation == .right {
            // Store the pixels rotated and tag the file so a correct reader turns them back.
            image = try rotatedLeft(image)
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func rotatedLeft(_ image: CGImage) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.height, height: image.width, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(image.width))
        context.rotate(by: -.pi / 2)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try XCTUnwrap(context.makeImage())
    }
}
