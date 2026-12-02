import AppKit
import SwiftUI
import TimewickCore
import UniformTypeIdentifiers

enum Screen { case list, add, scan, review, settings, quick }
enum AppTheme: String {
    case light, dark

    var appearance: NSAppearance? { NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}
enum FocusTarget: Hashable { case add, settings, scan, file, paste, back, review(UUID), code(UUID), visibility, quick, quickKey, quickCode }

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var records: [Credential] = []
    @Published private(set) var screen: Screen = .list
    @Published private(set) var candidates: [Credential] = []
    private(set) var needsName: Set<UUID> = []
    @Published var selected: Set<UUID> = []
    @Published var importer = QRImport()
    @Published var notice: String?
    @Published var dropTargeted = false
    @Published var busy = false
    @Published var vaultAvailable = false
    @Published var copied: UUID?
    @Published var focus: FocusTarget?
    @Published var removal: Credential?
    @Published var theme: AppTheme? {
        didSet { defaults.set(theme?.rawValue, forKey: "theme") }
    }
    @Published var hideCodes: Bool {
        didSet { defaults.set(hideCodes, forKey: "hideCodes") }
    }
    /// Quick Code: a setup key typed or pasted by hand. It never reaches the vault and is cleared as soon
    /// as the screen closes. An invalid key leaves no result behind.
    @Published var quickKey = "" {
        didSet {
            let next = Credential.quickCode(setupKey: quickKey)
            if next?.secret != quickCredential?.secret { quickCredential = next }
        }
    }
    @Published private(set) var quickCredential: Credential?
    var quickKeyInvalid: Bool { quickCredential == nil && !quickKey.allSatisfy(\.isWhitespace) }

    let camera: Camera
    let clock = Clock()
    private let vault: Vault
    private let clipboard: NSPasteboard
    private let defaults: UserDefaults
    init(vault: Vault = Vault(), clipboard: NSPasteboard = .general, defaults: UserDefaults = .standard, camera: Camera = Camera()) {
        self.vault = vault
        self.camera = camera
        self.clipboard = clipboard
        self.defaults = defaults
        theme = defaults.string(forKey: "theme").flatMap(AppTheme.init(rawValue:))
        hideCodes = defaults.bool(forKey: "hideCodes")
    }
    private var history: [(Screen, FocusTarget?)] = []
    private var operation = UUID()
    private var copyGeneration = UUID()
    private var pasteboardChange: Int?

    func load() {
        do { records = try vault.load(); vaultAvailable = true; notice = nil }
        catch { records = []; vaultAvailable = false; notice = error.localizedDescription }
    }

    func open(_ next: Screen, from control: FocusTarget? = nil) {
        guard next != screen else { return }
        if screen == .scan { camera.stop() }
        history.append((screen, control ?? focus))
        transition(next)
    }

    func back() {
        guard let (previous, opener) = history.popLast() else { return }
        if screen == .scan { camera.stop(); importer = QRImport() }
        if screen == .add { importer = QRImport() }
        if screen == .review { candidates = []; selected = [] }
        transition(previous, focus: opener)
    }

    func reset() {
        camera.stop()
        history.removeAll()
        importer = QRImport()
        candidates = []; selected = []; removal = nil
        transition(.list)
    }

    private func transition(_ next: Screen, focus target: FocusTarget? = nil) {
        if screen == .quick && next != .quick { quickKey = "" }
        operation = UUID()
        busy = false
        notice = nil
        dropTargeted = false
        screen = next
        focus = target ?? (next == .quick ? .quickKey : nil)
        if next == .scan {
            camera.start { [weak self] value in
                guard let self, self.screen == .scan else { return }
                self.accept([value], from: .back)
            }
        }
    }

    func startOver() { importer = QRImport(); notice = nil }

    func existing(_ credential: Credential) -> Bool { records.contains { $0.matches(credential) } }

    func sameLabel(_ credential: Credential) -> Bool {
        (records + candidates).contains {
            $0.id != credential.id && $0.issuer == credential.issuer && $0.account == credential.account && !$0.matches(credential)
        }
    }

    func chooseFiles() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        guard let window = NSApp.keyWindow else { return }
        let id = operation
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, self.operation == id else { return }
            self.readFiles(panel.urls)
        }
    }

    // Finder's Open With and drops onto the Dock icon deliver file URLs through Launch Services.
    func openImages(_ urls: [URL]) {
        guard !urls.isEmpty, vaultAvailable else { return }
        guard acceptsDrop else { notice = "Finish the current action, then drop the image again."; return }
        if screen == .list { open(.add, from: .add) }
        readFiles(urls)
    }

    func readFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        decode(from: .file) {
            try await Task.detached(priority: .userInitiated) {
                var values: [String] = []
                for url in urls { values += try QRImages.payloads(in: QRImages.read(url)) }
                return values
            }.value
        }
    }

    func paste() {
        guard !busy, screen == .list || screen == .add else { return }
        if screen == .list { open(.add, from: focus ?? .add) }
        do { readImage(try QRImages.pastedImage(from: clipboard), from: .paste) }
        catch { notice = error.localizedDescription }
    }

    func readImage(_ data: Data, from control: FocusTarget = .file) {
        decode(from: control) { try await QRImages.scan(data) }
    }

    var acceptsDrop: Bool { vaultAvailable && !busy && (screen == .list || screen == .add) }

    func drop(from board: NSPasteboard) -> Bool {
        dropTargeted = false
        guard acceptsDrop else { return false }
        let sources = ImageDrop.sources(from: board)
        guard !sources.isEmpty else { return false }
        if screen == .list { open(.add, from: .add) }
        decode(from: .file) { try await ImageDrop.decode(sources) }
        return true
    }

    private func decode(from control: FocusTarget, _ work: @escaping @MainActor () async throws -> [String]) {
        guard !busy, screen == .add else { return }
        let id = operation
        busy = true
        notice = nil
        Task {
            do {
                let values = try await work()
                guard operation == id else { return }
                busy = false
                accept(values, from: control)
            } catch {
                guard operation == id else { return }
                busy = false
                notice = error.localizedDescription
            }
        }
    }

    private func accept(_ values: [String], from control: FocusTarget) {
        do {
            var next = importer
            var completed: [Credential] = []
            var recognized = false
            for value in values {
                do {
                    if let accounts = try next.ingest(value) {
                        for record in accounts where !completed.contains(where: { $0.matches(record) }) { completed.append(record) }
                    }
                    recognized = true
                } catch QRImportError.notAnAuthenticatorCode {
                    // A screenshot can include an unrelated QR, such as an app download link.
                    continue
                }
            }
            guard recognized else { throw QRImportError.notAnAuthenticatorCode }
            guard next.received == 0 || completed.isEmpty else { throw ImageImportError.multipleTransfers }
            importer = next
            notice = nil
            guard !completed.isEmpty else { return }
            needsName = Set(completed.filter { $0.title.isEmpty }.map(\.id))
            candidates = completed
            selected = Set(completed.filter { !existing($0) }.map(\.id))
            open(.review, from: control)
        } catch { notice = error.localizedDescription }
    }

    func nameCandidate(_ id: UUID, _ name: String) {
        guard let i = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[i].account = name
    }

    var canSave: Bool {
        !selected.isEmpty && candidates.filter { selected.contains($0.id) }.allSatisfy { $0.isValid && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func save() {
        guard canSave else { return }
        let chosen = candidates.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        do {
            records = try vault.add(chosen)
            reset()
            focus = records.first(where: { $0.matches(chosen[0]) }).map { .code($0.id) }
        } catch { notice = error.localizedDescription }
    }

    func advance(_ record: Credential) {
        do { records = try vault.advance(record.id, from: record.counter) } catch { notice = error.localizedDescription }
    }

    /// Reorders the list. Only the account's UUID travels; the new order is the saved Keychain array.
    func move(_ id: UUID, before target: UUID?) {
        guard vaultAvailable, id != target else { return }
        do { records = try vault.move(id, before: target) } catch { notice = error.localizedDescription }
    }

    /// Keyboard and VoiceOver alternative to dragging: one place up or down.
    func move(_ id: UUID, by offset: Int) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard records.indices.contains(destination) else { return }
        let target = offset < 0 ? records[destination].id : records.indices.contains(destination + 1) ? records[destination + 1].id : nil
        move(id, before: target)
        focus = .code(id)
    }

    func remove(_ record: Credential) {
        do { records = try vault.remove(record.id) } catch { notice = error.localizedDescription }
        removal = nil
    }

    /// Copies a code as concealed, current-Mac-only text and clears it when the code expires.
    @discardableResult func copy(_ code: String, for record: Credential, date: Date) -> Bool {
        let board = clipboard
        board.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(code, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        guard board.writeObjects([item]) else { notice = "The clipboard is unavailable."; return false }
        pasteboardChange = board.changeCount
        let generation = UUID()
        copyGeneration = generation
        copied = record.id
        if let window = NSApp?.keyWindow {
            NSAccessibility.post(element: window, notification: .announcementRequested,
                                 userInfo: [.announcement: "Copied", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if self.copyGeneration == generation { self.copied = nil }
        }
        let lifetime = record.kind == .totp ? min(30, record.fractionRemaining(at: date) * Double(record.period)) : 30
        DispatchQueue.main.asyncAfter(deadline: .now() + lifetime) {
            if self.copyGeneration == generation { self.clearClipboard() }
        }
        return true
    }

    func clearClipboard() {
        if let change = pasteboardChange, clipboard.changeCount == change { clipboard.clearContents() }
        pasteboardChange = nil
    }
}

/// The time the codes are drawn for. It ticks at the start of every second while the window can be seen
/// and stops while the window is covered, minimized, closed or on another desktop, so a hidden window
/// costs nothing. One timer serves every row, with some tolerance so macOS can group its wake-ups.
@MainActor
final class Clock: ObservableObject {
    @Published private(set) var now = Date()
    private var timer: Timer?

    var running = false {
        didSet {
            guard running != oldValue else { return }
            timer?.invalidate()
            timer = nil
            guard running else { return }
            now = Date()
            let next = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970) + 1)
            let timer = Timer(fire: next, interval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.now = Date() }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }
}
