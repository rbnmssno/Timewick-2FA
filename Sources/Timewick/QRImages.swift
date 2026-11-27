import AppKit
import Vision
import ImageIO
import CoreImage
import UniformTypeIdentifiers

enum ImageImportError: LocalizedError {
    case noImage, tooLarge, noQR, multipleTransfers
    var errorDescription: String? {
        switch self {
        case .noImage: return "Choose or paste an image containing an authenticator QR code."
        case .tooLarge: return "This image is too large. Crop it to the QR code and try again."
        case .noQR: return "Couldn’t read a QR code. Try the original screenshot or crop around the entire code, including its margin."
        case .multipleTransfers: return "This image mixes different transfers. Crop it to one QR code and try again."
        }
    }
}

enum QRImages {
    static let limit = 48 * 1024 * 1024

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw ImageImportError.noImage }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { throw ImageImportError.tooLarge }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    // Recognition works on the image at its own resolution and orientation. Limits keep memory and time
    // bounded: images above 48 MP or 16,384 px are scaled down, and the tiled passes visit at most 48 tiles.
    private static let maxPixels = 48_000_000
    private static let maxSide = 16_384
    private static let tileSide = 1_400
    private static let maxTiles = 48
    private static let maxRetries = 8

    /// Every distinct QR payload in the image, in the order found. Passes, cheapest first:
    /// 1. the whole image, then its inverse (light codes on dark backgrounds);
    /// 2. overlapping normal and inverted tiles at full resolution, then enlarged tiles if needed;
    /// 3. codes Vision located but could not read are cropped, enlarged and tried again,
    ///    with Core Image's detector as a second reader.
    static func payloads(in data: Data) throws -> [String] {
        guard data.count <= limit else { throw ImageImportError.tooLarge }
        guard let image = flattenedImage(data) else { throw ImageImportError.noImage }
        var found = Findings()
        let inverse = inverted(image)

        found.read(image)
        if let inverse { found.read(inverse) }

        // Scan tiles in both polarities: one screenshot can contain a light enrollment code
        // next to a dark QR linking to a download page.
        let tiles = tileRects(width: image.width, height: image.height)
        func readTiles(of source: CGImage, scale: Int) {
            for rect in tiles {
                autoreleasepool {
                    guard let tile = source.cropping(to: rect),
                          let input = scale == 1 ? tile : enlarged(tile, by: scale) else { return }
                    found.read(input, origin: rect.origin, scale: CGFloat(scale))
                }
            }
        }
        readTiles(of: image, scale: 1)
        if let inverse { readTiles(of: inverse, scale: 1) }
        if found.payloads.isEmpty {
            readTiles(of: image, scale: 2)
            // Enlarging the inverse costs as much again; only worth it when the screen is mostly dark.
            if found.payloads.isEmpty, let inverse, isMostlyDark(image) { readTiles(of: inverse, scale: 2) }
        }

        for box in found.unread.prefix(maxRetries) {
            let margin = max(box.width, box.height) * 0.25 + 8
            let rect = box.insetBy(dx: -margin, dy: -margin).integral
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard !rect.isEmpty, let crop = image.cropping(to: rect) else { continue }
            let factor = max(1, min(4, Int((900 / max(rect.width, rect.height)).rounded(.up))))
            guard let input = enlarged(crop, by: factor) else { continue }
            for candidate in [input, inverted(input)].compactMap({ $0 }) {
                found.read(candidate, recordUnread: false)
                found.readWithCoreImage(candidate)
            }
        }

        if found.payloads.isEmpty {
            found.readWithCoreImage(image)
            if let inverse { found.readWithCoreImage(inverse) }
        }

        guard !found.payloads.isEmpty else { throw ImageImportError.noQR }
        return found.payloads
    }

    /// Collects payloads without duplicates, and where Vision saw a code it could not read.
    private struct Findings {
        private(set) var payloads: [String] = []
        private var seen: Set<String> = []
        /// Located but unread codes, in pixels of the flattened image (origin top-left).
        private(set) var unread: [CGRect] = []

        mutating func add(_ payload: String) {
            guard !payload.isEmpty, seen.insert(payload).inserted else { return }
            payloads.append(payload)
        }

        mutating func read(_ image: CGImage, origin: CGPoint = .zero, scale: CGFloat = 1, recordUnread: Bool = true) {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else { return }
            for observation in request.results ?? [] {
                if let payload = observation.payloadStringValue {
                    add(payload)
                } else if recordUnread {
                    // Vision's box is normalized with its origin at the bottom-left.
                    let box = observation.boundingBox
                    let width = CGFloat(image.width), height = CGFloat(image.height)
                    let rect = CGRect(x: origin.x + box.minX * width / scale,
                                      y: origin.y + (1 - box.maxY) * height / scale,
                                      width: box.width * width / scale, height: box.height * height / scale)
                    if !unread.contains(where: { $0.intersects(rect) }) { unread.append(rect) }
                }
            }
        }

        mutating func readWithCoreImage(_ image: CGImage) {
            guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: QRImages.ciContext,
                                            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return }
            for case let feature as CIQRCodeFeature in detector.features(in: CIImage(cgImage: image)) {
                if let message = feature.messageString { add(message) }
            }
        }
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Decodes the image at full resolution with its orientation applied, scaled down only past the
    /// limits, and draws it over neutral gray in 8-bit sRGB so transparent captures and wide-gamut or 16-bit
    /// files look the same to the readers.
    private static func flattenedImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        var side = Double(max(width, height))
        let pixels = Double(width) * Double(height)
        if pixels > Double(maxPixels) { side *= (Double(maxPixels) / pixels).squareRoot() }
        side = min(side, Double(maxSide))
        guard let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side.rounded(.down))
        ] as CFDictionary) else { return nil }
        guard let context = rgbContext(width: oriented.width, height: oriented.height) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: oriented.width, height: oriented.height)
        // Some transparent QR images draw only white modules, others only black.
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(bounds)
        context.draw(oriented, in: bounds)
        return context.makeImage()
    }

    private static func rgbContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    /// Light modules on dark backgrounds become ordinary dark-on-light codes.
    private static func inverted(_ image: CGImage) -> CGImage? {
        guard let context = rgbContext(width: image.width, height: image.height) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: bounds)
        context.setBlendMode(.difference)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        return context.makeImage()
    }

    private static func isMostlyDark(_ image: CGImage) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        return pixel.withUnsafeMutableBufferPointer { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return true }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return 0.2126 * Double(buffer[0]) + 0.7152 * Double(buffer[1]) + 0.0722 * Double(buffer[2]) < 128
        }
    }

    /// Enlarges without smoothing so module edges stay sharp.
    private static func enlarged(_ image: CGImage, by factor: Int) -> CGImage? {
        guard factor > 1 else { return image }
        guard let context = rgbContext(width: image.width * factor, height: image.height * factor) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width * factor, height: image.height * factor))
        return context.makeImage()
    }

    /// Overlapping tiles covering the image, each edge tile flush with the border; tiles grow when a
    /// very large image would otherwise need more than `maxTiles`.
    private static func tileRects(width: Int, height: Int) -> [CGRect] {
        var side = tileSide
        func starts(_ length: Int, _ side: Int) -> [Int] {
            guard length > side else { return [0] }
            let stride = side * 3 / 4
            var values = Array(Swift.stride(from: 0, to: length - side, by: stride))
            values.append(length - side)
            return values
        }
        while starts(width, side).count * starts(height, side).count > maxTiles { side += side / 4 }
        if width <= side && height <= side { return [] }   // the whole-image pass already covered it
        return starts(height, side).flatMap { y in
            starts(width, side).map { x in CGRect(x: x, y: y, width: min(side, width), height: min(side, height)) }
        }
    }

    static func scan(_ data: Data) async throws -> [String] {
        try await Task.detached(priority: .userInitiated) { try payloads(in: data) }.value
    }

    static func pastedImage(from board: NSPasteboard) throws -> Data {
        for type in board.types ?? [] {
            if UTType(type.rawValue)?.conforms(to: .image) == true, let data = board.data(forType: type) { return data }
        }
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first { return try read(first) }
        throw ImageImportError.noImage
    }
}
