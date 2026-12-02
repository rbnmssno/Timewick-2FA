// Opt-in frame check of the copy button: TIMEWICK_FRAMES=<folder> swift test --filter CopyFeedbackFrames
// Records the code while the button is pressed, held, released and clicked again, on a synthetic backdrop,
// for Quick Code and for a list row. Only the test's own two windows are captured. Fictional keys, a
// temporary keychain and a private pasteboard; never the production keychain or the general pasteboard.
import AppKit
import CoreMedia
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import XCTest
@testable import Timewick
@testable import TimewickCore

private final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame { let time: Double; let digits: Double; let dash: Double; let image: CGImage? }
    let digits: CGRect, dash: CGRect // in image pixels
    private let lock = NSLock()
    private var frames: [Frame] = []
    init(digits: CGRect, dash: CGRect) { self.digits = digits; self.dash = dash }

    var all: [Frame] { lock.lock(); defer { lock.unlock() }; return frames }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels), stride = CVPixelBufferGetBytesPerRow(pixels)
        let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
        func mean(_ rect: CGRect) -> Double {
            var sum = 0.0, count = 0
            let rows = max(0, Int(rect.minY))..<max(max(0, Int(rect.minY)), min(height, Int(rect.maxY)))
            let columns = max(0, Int(rect.minX))..<max(max(0, Int(rect.minX)), min(width, Int(rect.maxX)))
            for y in rows {
                for x in columns {
                    let p = base + y * stride + x * 4
                    sum += (0.0722 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.2126 * Double(p[2])) / 255
                    count += 1
                }
            }
            return count == 0 ? 0 : sum / Double(count)
        }
        let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        let frame = Frame(time: CMSampleBufferGetPresentationTimeStamp(buffer).seconds, digits: mean(digits), dash: mean(dash),
                          image: context?.makeImage())
        lock.lock(); frames.append(frame); lock.unlock()
    }
}

final class CopyFeedbackFrames: XCTestCase {
    @MainActor func testPressHoldReleaseAndClickAgain() async throws {
        guard let path = ProcessInfo.processInfo.environment["TIMEWICK_FRAMES"] else {
            throw XCTSkip("set TIMEWICK_FRAMES=<folder> to record frames")
        }
        let output = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        if !application.isRunning { application.finishLaunching() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pass = Array(UUID().uuidString.utf8)
        var keychain: SecKeychain?
        _ = pass.withUnsafeBytes { SecKeychainCreate(dir.appendingPathComponent("frames.keychain").path, UInt32(pass.count), $0.baseAddress, false, nil, &keychain) }
        let kc = try XCTUnwrap(keychain)
        defer { SecKeychainDelete(kc) }
        let vault = Vault(service: "Timewick.frames." + UUID().uuidString, directory: dir, keychain: kc)
        _ = try vault.add([Credential(issuer: "GitHub", account: "robert@example.com", secret: Data("Timewick frames".utf8))])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = "Timewick.frames." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(vault: vault, clipboard: board, defaults: defaults)
        model.theme = .dark

        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("images")
        let stage = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 344), styleMask: .borderless, backing: .buffered, defer: false)
        stage.isReleasedWhenClosed = false
        stage.center()
        let art = NSImageView(frame: NSRect(x: 0, y: 0, width: 640, height: 344))
        art.image = try XCTUnwrap(NSImage(contentsOf: resources.appendingPathComponent("sea-glass.webp")))
        art.imageScaling = .scaleAxesIndependently
        stage.contentView = art
        stage.orderFront(nil)
        let controller = AppDelegate(model: model)
        controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil); stage.orderOut(nil) }
        window.setFrameOrigin(NSPoint(x: stage.frame.midX - window.frame.width / 2, y: stage.frame.midY - window.frame.height / 2))
        model.clock.running = true
        let host = try XCTUnwrap((window.contentView as? NSGlassEffectView)?.contentView)
        window.makeKeyAndOrderFront(nil)

        func pump(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// The countdown on screen now; a screen that just closed can leave its view behind for a moment.
        func countdown(in view: NSView) -> CountdownView? {
            if let found = view as? CountdownView, !found.isHiddenOrHasHiddenAncestor,
               window.contentView!.bounds.contains(found.convert(found.bounds, to: nil)) { return found }
            for sub in view.subviews { if let found = countdown(in: sub) { return found } }
            return nil
        }
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        var report: [String] = []
        func run(_ name: String) async throws {
            // Start just after a period begins, so neither the code nor the first dash changes during the run.
            while Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 30) > 1 { pump(0.1) }
            pump(0.6)
            let content = try await SCShareableContent.currentProcess
            let foreground = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
            let backdrop = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(stage.windowNumber) })
            let display = try XCTUnwrap(content.displays.first { $0.frame.intersects(foreground.frame) })
            let filter = SCContentFilter(display: display, including: [backdrop, foreground])
            // Measure where the countdown sits only now: the window may have just resized for this screen.
            pump(0.3)
            let bar = try XCTUnwrap(countdown(in: host), "the countdown is on screen")
            let bounds = bar.convert(bar.bounds, to: nil) // window points, origin bottom left
            let scale = CGFloat(filter.pointPixelScale)
            func pixels(_ rect: CGRect) -> CGRect {
                CGRect(x: rect.minX * scale, y: (window.frame.height - rect.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
            }
            let dashWidth = (bounds.width - 15) / 6
            let dash = pixels(CGRect(x: bounds.minX + 1, y: bounds.minY, width: dashWidth - 2, height: bounds.height))
            let digits = pixels(CGRect(x: bounds.minX, y: bounds.maxY + 10, width: bounds.width, height: 18))
            let recorder = Recorder(digits: digits, dash: dash)
            let config = SCStreamConfiguration()
            // The window's current frame in the display's top-left coordinates; the shared content can lag a resize.
            let top = NSScreen.screens[0].frame.maxY - window.frame.maxY
            config.sourceRect = CGRect(x: window.frame.minX - display.frame.minX, y: top - display.frame.minY,
                                       width: window.frame.width, height: window.frame.height)
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = false
            let stream = SCStream(filter: filter, configuration: config, delegate: nil)
            let queue = DispatchQueue(label: "frames")
            try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()

            let target = NSPoint(x: bounds.midX, y: bounds.maxY + 18)
            var marks: [(String, Double)] = []
            func mark(_ label: String) { marks.append((label, CACurrentMediaTime())) }
            pump(0.5); mark("down")
            let before = board.changeCount
            window.sendEvent(try mouse(.leftMouseDown, at: target))
            pump(0.6); mark("up")
            window.sendEvent(try mouse(.leftMouseUp, at: target))
            pump(0.7); mark("down2")
            window.sendEvent(try mouse(.leftMouseDown, at: target))
            pump(0.12); mark("up2")
            window.sendEvent(try mouse(.leftMouseUp, at: target))
            pump(0.7); mark("end")
            try await stream.stopCapture()
            queue.sync {}
            XCTAssertEqual(board.changeCount, before + 2, "each click copied")

            let frames = recorder.all
            func time(_ label: String) -> Double { marks.first { $0.0 == label }!.1 }
            func median(_ values: [Double]) -> Double { values.isEmpty ? .nan : values.sorted()[values.count / 2] }
            func phase(_ from: Double, _ to: Double) -> [Recorder.Frame] { frames.filter { $0.time >= from && $0.time < to } }
            let idle = phase(time("down") - 0.45, time("down"))
            let held = phase(time("down") + 0.1, time("up"))
            let pulse = phase(time("up"), time("up") + 0.35)
            let after = phase(time("up") + 0.4, time("down2"))
            let pulse2 = phase(time("up2"), time("up2") + 0.35)
            let settled = phase(time("up2") + 0.4, time("end"))
            let idleDigits = median(idle.map(\.digits)), idleDash = median(idle.map(\.dash))
            let dashSpread = frames.filter { $0.time >= time("down") - 0.45 }.map { abs($0.dash - idleDash) }.max() ?? .nan
            let lowest = pulse.min { $0.digits < $1.digits }, lowest2 = pulse2.min { $0.digits < $1.digits }
            let line = String(format: "%@: %d frames | digits idle %.3f, held %.3f, pulse low %.3f, after %.3f, second pulse low %.3f, settled %.3f | first dash idle %.3f, largest change %.4f",
                              name, frames.count, idleDigits, median(held.map(\.digits)), lowest?.digits ?? .nan, median(after.map(\.digits)),
                              lowest2?.digits ?? .nan, median(settled.map(\.digits)), idleDash, dashSpread)
            report.append(line)
            print("FRAMES " + line)
            XCTAssertEqual(median(held.map(\.digits)), idleDigits, accuracy: 0.004, "holding the button down doesn't dim the digits")
            XCTAssertLessThan(dashSpread, 0.004, "the countdown never dims")
            XCTAssertLessThan(lowest?.digits ?? 1, idleDigits - 0.02, "a copy dims the digits briefly")
            XCTAssertLessThan(lowest2?.digits ?? 1, idleDigits - 0.02, "a second copy dims them again")
            XCTAssertEqual(median(after.map(\.digits)), idleDigits, accuracy: 0.004)
            XCTAssertEqual(median(settled.map(\.digits)), idleDigits, accuracy: 0.004)
            for (label, frame) in [("idle", idle.last), ("held", held.last), ("pulse", lowest), ("after", after.last), ("zones", idle.last)] {
                guard var image = frame?.image,
                      let destination = CGImageDestinationCreateWithURL(output.appendingPathComponent("\(name)-\(label).png") as CFURL,
                                                                        UTType.png.identifier as CFString, 1, nil) else { continue }
                if label == "zones", let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    // The measured areas outlined in red, to check by eye that they sit on the digits and the first dash.
                    canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    canvas.setStrokeColor(red: 1, green: 0, blue: 0, alpha: 1)
                    for zone in [digits, dash] {
                        canvas.stroke(CGRect(x: zone.minX - 1, y: CGFloat(image.height) - zone.maxY - 1, width: zone.width + 2, height: zone.height + 2), width: 1)
                    }
                    image = canvas.makeImage() ?? image
                }
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
        }

        application.activate(ignoringOtherApps: true)
        model.load()
        model.open(.quick)
        model.quickKey = "AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQTCQKRMFYYDENBWHA5DYPQ" // Base32 of bytes 0...31
        try await run("quick-code")
        model.back()
        pump(0.3)
        try await run("list-row")
        try report.joined(separator: "\n").write(to: output.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
    }
}
