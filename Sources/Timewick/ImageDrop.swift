import AppKit
import UniformTypeIdentifiers

/// Snapshot the drag pasteboard before AppKit ends the dragging session. Keep original files
/// and promised screenshots ahead of preview bitmaps supplied by the same sender.
enum ImageDrop {
    case file(URL)
    case bitmap(Data)
    case promise(NSFilePromiseReceiver)

    static let registeredTypes = Set(
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        + [.fileURL] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
    )

    @MainActor static func sources(from board: NSPasteboard) -> [ImageDrop] {
        let objects = board.readObjects(forClasses: [NSFilePromiseReceiver.self, NSURL.self, NSPasteboardItem.self],
                                        options: [.urlReadingFileURLsOnly: true]) ?? []
        return objects.compactMap { object in
            if let promise = object as? NSFilePromiseReceiver { return .promise(promise) }
            if let url = object as? URL, url.isFileURL { return .file(url) }
            guard let item = object as? NSPasteboardItem else { return nil }
            let types = [.png, .tiff] + item.types
            for type in types where item.types.contains(type) && UTType(type.rawValue)?.conforms(to: .image) == true {
                if let data = item.data(forType: type) { return .bitmap(data) }
            }
            return nil
        }
    }

    @MainActor static func decode(_ sources: [ImageDrop]) async throws -> [String] {
        var staging: URL?
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        var result: [String] = []
        for source in sources {
            switch source {
            case .file(let url):
                result += try await Task.detached(priority: .userInitiated) {
                    try QRImages.payloads(in: QRImages.read(url))
                }.value
            case .bitmap(let bytes):
                result += try await QRImages.scan(bytes)
            case .promise(let receiver):
                if staging == nil {
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                            attributes: [.posixPermissions: 0o700])
                    staging = directory
                }
                if let staging { result += try await receive(receiver, into: staging) }
            }
        }
        return result
    }

    private static func receive(_ receiver: NSFilePromiseReceiver, into directory: URL) async throws -> [String] {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        // A legacy sender can fulfill several files with one receiver. Coordinate all callbacks
        // before cleaning up the directory. File URLs are valid inside the reader callback.
        return try await withCheckedThrowingContinuation { continuation in
            var values: [String] = []
            var failure: Error?
            var callbacks = 0
            var finished = false
            receiver.receivePromisedFiles(atDestination: directory, options: [:], operationQueue: queue) { url, error in
                guard !finished else { return }
                if let error { failure = error }
                else {
                    do { values += try QRImages.payloads(in: QRImages.read(url)) }
                    catch { failure = error }
                }
                callbacks += 1
                if callbacks >= max(1, receiver.fileNames.count) {
                    finished = true
                    if let failure { continuation.resume(throwing: failure) }
                    else { continuation.resume(returning: values) }
                }
            }
        }
    }
}
