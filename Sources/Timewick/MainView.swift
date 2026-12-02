import SwiftUI
import TimewickCore

struct MainView: View {
    @ObservedObject var model: AppModel
    @FocusState private var focus: FocusTarget?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var handles: [UUID: CGRect] = [:]
    @State private var dragSource: UUID?
    @State private var pointer: CGPoint?
    @State private var scrollY: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @GestureState private var dragging = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // The window has one size on every screen (see WindowLayout); each screen fills the space between
        // the header and the footer and scrolls inside it when it needs more.
        VStack(spacing: 0) {
            header
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 5)
                    .accessibilityLabel("Notice. " + notice)
            }
            if model.screen != .list { footer }
        }
        .frame(width: WindowLayout.width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: model.focus) { _, target in focus = target }
        .onChange(of: focus) { _, next in model.focus = next }
        .onExitCommand { if model.screen != .list { model.back() } }
        .alert("Remove this account from Timewick 2FA?", isPresented: Binding(get: { model.removal != nil }, set: { if !$0 { model.removal = nil } }),
               presenting: model.removal) { record in
            Button("Remove", role: .destructive) { model.remove(record) }
            Button("Cancel", role: .cancel) {}
        } message: { record in Text("Make sure you have another way to sign in to " + record.title + ".") }
    }

    private var header: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()).accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold)).allowsHitTesting(false)
            HStack(spacing: 0) {
                Spacer()
                if model.screen == .list {
                    Button { model.open(.quick, from: .quick) } label: {
                        Image(systemName: "key.horizontal").frame(width: 28, height: 28)
                    }.focused($focus, equals: .quick).help("Quick Code (⌘K)").accessibilityLabel("Quick Code")
                    Button { model.open(.settings, from: .settings) } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 28, height: 28)
                    }.focused($focus, equals: .settings).help("Settings (⌘,)").accessibilityLabel("Settings")
                    Button { model.open(.add, from: .add) } label: {
                        Image(systemName: "plus").frame(width: 28, height: 28)
                    }.disabled(!model.vaultAvailable).focused($focus, equals: .add).help("Add accounts (⌘N)").accessibilityLabel("Add accounts")
                }
            }
        }
        .buttonStyle(.plain).padding(.horizontal, 12).frame(height: WindowLayout.header)
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .list:
            accountList.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).overlay {
                if model.dropTargeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).padding(4)
                }
            }
        case .add: fillingOrScrolling(addPane)
        case .scan: fillingOrScrolling(ScanPane(camera: model.camera))
        case .review: reviewPane
        case .settings: scrolling(settingsPane)
        case .quick: scrolling(QuickCodePane(model: model, focused: $focus))
        }
    }

    /// A pane with a stretchable area (the drop zone, the camera) fills the space while its smallest size
    /// fits, and otherwise scrolls at that smallest size, so a long notice never hides a button.
    private func fillingOrScrolling(_ pane: some View) -> some View {
        ViewThatFits(in: .vertical) {
            pane
            ScrollView { pane }.scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Scrolls only when the pane needs more room than the window has; otherwise it sits still.
    private func scrolling(_ pane: some View) -> some View {
        ScrollView { pane.frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize)
    }

    private var title: String {
        switch model.screen {
        case .list: return ""
        case .add: return "Add Accounts"
        case .scan: return "Scan Export"
        case .review: return "Review"
        case .settings: return "Settings"
        case .quick: return "Quick Code"
        }
    }

    @ViewBuilder private var accountList: some View {
        if !model.vaultAvailable {
            Button("Retry Keychain") { model.load() }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.records.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "qrcode").font(.system(size: 24, weight: .light)).accessibilityHidden(true)
                Text("Add your first account").font(.headline)
                Text("Drop a QR image here or click + to scan.").font(.callout).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let order = model.records.map(\.id)
            let full = min(WindowLayout.maximumList, CGFloat(order.count) * AccountLayout.pitch - 1)
            // A notice can take some of the list's room; dragging works with the height actually shown.
            let height = viewport > 0 ? min(full, viewport) : full
            let insertion = pointer.flatMap { insertionSlot(at: $0, height: height) }
            let direction = scrollDirection(height: height)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.records.enumerated()), id: \.element.id) { index, record in
                        if index > 0 { Divider().frame(height: 1) }
                        CodeRow(record: record, masked: model.hideCodes, copied: model.copied == record.id,
                                focused: $focus, clock: model.clock,
                                copy: { code, date in model.copy(code, for: record, date: date) },
                                advance: { model.advance(record) }, remove: { model.removal = record },
                                moveUp: index > 0 ? { model.move(record.id, by: -1) } : nil,
                                moveDown: index + 1 < order.count ? { model.move(record.id, by: 1) } : nil)
                            .opacity(dragSource == record.id ? 0.5 : 1)
                            .offset(y: reduceMotion ? 0 : insertion == index ? 3 : insertion == index + 1 ? -3 : 0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: insertion)
                            .overlay(alignment: insertion == order.count ? .bottom : .top) {
                                if insertion == index || (index + 1 == order.count && insertion == order.count) {
                                    Capsule().fill(Color.accentColor).frame(height: 2)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                    }
                }.padding(.horizontal, 19)
            }
            .frame(maxHeight: full)
            .coordinateSpace(name: AccountLayout.viewport)
            .scrollPosition($scrollPosition)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                action: { _, newOffset in scrollY = newOffset }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, shown in viewport = shown }
            .onPreferenceChange(AccountHandles.self) { handles = $0 }
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(AccountLayout.viewport))
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in
                        if dragSource == nil {
                            dragSource = handles.first(where: { $0.value.contains(value.startLocation) })?.key
                        }
                        if dragSource != nil { pointer = value.location }
                    }
                    .onEnded { value in
                        defer { endReorder() }
                        guard let source = dragSource ?? handles.first(where: { $0.value.contains(value.startLocation) })?.key,
                              let index = insertionSlot(at: value.location, height: height) else { return }
                        let target = index < order.count ? order[index] : nil
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { model.move(source, before: target) }
                    }
            )
            .onChange(of: dragging) { _, active in if !active { endReorder() } }
            .onDisappear { endReorder() }
            .overlay(alignment: .topLeading) {
                if insertion != nil, let pointer, let dragSource, let account = model.records.first(where: { $0.id == dragSource }) {
                    GeometryReader { bounds in
                        let x = min(max(6, pointer.x + 12), bounds.size.width - 108)
                        Text(verbatim: account.title)
                            .font(.callout.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 10).frame(height: 26)
                            .glassEffect(.regular, in: .capsule)
                            .frame(maxWidth: min(184, bounds.size.width - x - 6), alignment: .leading)
                            .offset(x: x, y: min(pointer.y + 12, max(0, bounds.size.height - 30)))
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .task(id: direction) {
                guard direction != 0 else { return }
                let limit = max(0, CGFloat(order.count) * AccountLayout.pitch - 1 - height)
                while !Task.isCancelled {
                    let next = min(limit, max(0, scrollY + CGFloat(direction) * 12))
                    guard abs(next - scrollY) > 0.5 else { return }
                    scrollPosition.scrollTo(y: next)
                    try? await Task.sleep(for: .milliseconds(45))
                }
            }
            .padding(.bottom, WindowLayout.listBottom)
        }
    }

    private func insertionSlot(at point: CGPoint, height: CGFloat) -> Int? {
        guard (0...WindowLayout.width).contains(point.x), (0...height).contains(point.y) else { return nil }
        return AccountLayout.slot(y: scrollY + point.y, count: model.records.count)
    }

    private func scrollDirection(height: CGFloat) -> Int {
        guard let pointer, insertionSlot(at: pointer, height: height) != nil else { return 0 }
        if pointer.y < 24 { return -1 }
        if pointer.y > height - 24 { return 1 }
        return 0
    }

    private func endReorder() {
        dragSource = nil
        pointer = nil
    }

    private var addPane: some View {
        VStack(spacing: 12) {
            Button { model.open(.scan, from: .scan) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "qrcode").font(.system(size: 19))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scan from a phone").font(.system(size: 14, weight: .semibold))
                        Text("Google Authenticator transfer QR").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.padding(.vertical, 8).contentShape(Rectangle())
            }.buttonStyle(.plain).focused($focus, equals: .scan)
            VStack(spacing: 6) {
                Text(model.busy ? "Reading QR image…" : "Drop a QR image here")
                HStack(spacing: 6) {
                    Button("Choose Image…") { model.chooseFiles() }.focused($focus, equals: .file)
                    Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                    Button("Paste") { model.paste() }.focused($focus, equals: .paste)
                }.font(.system(size: 13, weight: .semibold)).buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity).frame(minHeight: 64, maxHeight: 88)
            .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
            .overlay { if model.dropTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) } }
        }
        .disabled(model.busy).padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 2)
    }

    private var reviewPane: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Choose the accounts to add to this Mac.").font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.candidates) { record in
                        if record.id != model.candidates.first?.id { Divider() }
                        HStack(spacing: 9) {
                            Toggle(isOn: Binding(get: { model.selected.contains(record.id) }, set: { on in
                                if on { model.selected.insert(record.id) } else { model.selected.remove(record.id) }
                            })) { Text(record.title.isEmpty ? "Unnamed account" : record.title) }
                            .labelsHidden().toggleStyle(.checkbox).focused($focus, equals: .review(record.id)).disabled(model.existing(record))
                            VStack(alignment: .leading, spacing: 2) {
                                if model.needsName.contains(record.id) {
                                    TextField("Account name", text: Binding(get: { record.account }, set: { model.nameCandidate(record.id, $0) }))
                                } else {
                                    Text(record.title).fontWeight(.semibold).lineLimit(1)
                                    if !record.account.isEmpty && record.account != record.title {
                                        Text(record.account).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                            Spacer()
                            if model.existing(record) { Text("Already added").font(.caption).foregroundStyle(.secondary) }
                            else if model.sameLabel(record) { Text("Different key").font(.caption).foregroundStyle(.secondary).help("Another account uses the same name with different sign-in details.") }
                        }.frame(minHeight: 44)
                    }
                }
            }.frame(maxHeight: .infinity)
        }.padding(.horizontal, 18).padding(.top, 5)
    }

    private var settingsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Theme")
                Spacer()
                Picker("Theme", selection: Binding(
                    get: { model.theme ?? (colorScheme == .dark ? AppTheme.dark : .light) },
                    set: { model.theme = $0 }
                )) {
                    Text("Light").tag(AppTheme.light)
                    Text("Dark").tag(AppTheme.dark)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 148)
            }
            Divider().padding(.vertical, 11)
            Text("Code visibility").font(.callout).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach([false, true], id: \.self) { hide in
                if hide { Divider() }
                Button { model.hideCodes = hide } label: {
                    HStack {
                        Text(hide ? "Reveal on hover or focus" : "Always visible")
                        Spacer()
                        if model.hideCodes == hide { Image(systemName: "checkmark").font(.callout.weight(.semibold)) }
                    }.frame(height: 35).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(model.hideCodes == hide ? [.isSelected] : [])
            }
        }.padding(.horizontal, 18).padding(.top, 7)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { model.back() } label: {
                Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon)
                    .padding(.horizontal, 4).frame(minHeight: 27)
            }.buttonStyle(.plain).focused($focus, equals: .back)
            Spacer()
            if model.screen == .review {
                let count = model.selected.count
                Button("Import \(count) \(count == 1 ? "Account" : "Accounts")") { model.save() }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .keyboardShortcut(.defaultAction).disabled(!model.canSave)
            } else if model.importer.received > 0 && (model.screen == .add || model.screen == .scan) {
                Text("\(model.importer.received) of \(model.importer.total) read").font(.caption).foregroundStyle(.secondary)
                Button("Start Over") { model.startOver() }.buttonStyle(.plain)
            }
        }.padding(.horizontal, 15).padding(.vertical, 11)
    }
}

private struct CodeRow: View {
    let record: Credential
    let masked: Bool
    let copied: Bool
    var focused: FocusState<FocusTarget?>.Binding
    let clock: Clock
    let copy: (String, Date) -> Bool
    let advance, remove: () -> Void
    var moveUp: (() -> Void)? = nil
    var moveDown: (() -> Void)? = nil
    @State private var hovered = false
    @State private var pulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A time-based code changes only when its period rolls over; the countdown moves on its own.
    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: Double(record.kind == .totp ? record.period : 86_400))) { tick in
            content(at: tick.date)
        }
    }

    @ViewBuilder private func content(at date: Date) -> some View {
            let code = record.code(at: date)
            let show = !masked || hovered || focused.wrappedValue == .code(record.id)
            HStack(spacing: 12) {
                // The name and the free part of the row start a reorder drag; the code stays a copy button.
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if copied { Text("Copied").font(.callout) }
                        else if record.account != record.title { Text(record.account).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        if record.kind == .hotp { Button("Next code", action: advance).buttonStyle(.link).font(.caption) }
                    }
                    Spacer(minLength: 2)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: AccountHandles.self,
                                           value: [record.id: geometry.frame(in: .named(AccountLayout.viewport))])
                })
                CodeButton(record: record, code: code, show: show, underline: focused.wrappedValue == .code(record.id),
                           clock: clock, pulse: pulse) { copyNow(code) }
                    .onHover { hovered = $0 }.focused(focused, equals: .code(record.id))
                    .accessibilityLabel("Copy code for " + record.title)
                    .accessibilityValue(show ? code : "Hidden").help("Copy code")
            }.frame(height: AccountLayout.pitch - 1)
            .contextMenu {
                Button("Copy Code") { copyNow(code) }
                if record.kind == .hotp { Button("Next Code", action: advance) }
                Divider()
                Button("Move Up") { moveUp?() }.disabled(moveUp == nil)
                Button("Move Down") { moveDown?() }.disabled(moveDown == nil)
                Divider()
                Button("Remove Account…", role: .destructive, action: remove)
            }
            .accessibilityAction(named: "Move Up") { moveUp?() }
            .accessibilityAction(named: "Move Down") { moveDown?() }
    }

    private func copyNow(_ code: String) {
        if copy(code, Date()), !reduceMotion { pulse += 1 }
    }
}

/// The digits and their countdown as one copy button. A successful copy dims only the digits for a
/// quarter of a second, so nothing moves and the width stays put; each copy starts it again. With
/// Reduce Motion there is no animation: the "Copied" text and the VoiceOver announcement answer.
private struct CodeButton: View {
    let record: Credential
    let code: String
    let show: Bool
    let underline: Bool
    let clock: Clock
    let pulse: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .trailing, spacing: 4) {
                let split = code.count / 2
                let display = show ? code : String(repeating: "•", count: code.count)
                Text(String(display.prefix(split)) + " " + String(display.dropFirst(split)))
                    .font(.system(size: 26)).monospacedDigit().underline(underline)
                    .keyframeAnimator(initialValue: 1.0, trigger: pulse) { digits, opacity in
                        digits.opacity(opacity)
                    } keyframes: { _ in
                        KeyframeTrack {
                            LinearKeyframe(0.6, duration: 0.08)
                            LinearKeyframe(1.0, duration: 0.17)
                        }
                    }
                if record.kind == .totp {
                    Countdown(record: record, clock: clock).frame(height: 2).accessibilityHidden(true)
                }
            }.fixedSize(horizontal: true, vertical: false).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(CopyCodeStyle())
    }
}

/// No pressed look: holding the button down changes nothing, so the countdown never dims. The digits
/// answer only a successful copy. Focus, hit area and accessibility stay those of a button.
private struct CopyCodeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// A current code for a setup key typed or pasted by hand. Nothing is saved; the key and its code are
/// cleared when the screen closes. The result keeps one height whether it shows a code, an error or
/// nothing, so the window doesn't jump while typing.
private struct QuickCodePane: View {
    @ObservedObject var model: AppModel
    var focused: FocusState<FocusTarget?>.Binding
    @State private var pulse = 0
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Setup key").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
            SetupKeyField(text: $model.quickKey, onSubmit: copyCurrent, onCancel: { model.back() })
            result.frame(maxWidth: .infinity, alignment: .leading).frame(height: AccountLayout.pitch - 1)
        }
        .padding(.horizontal, 18).padding(.top, 6)
    }

    @ViewBuilder private var result: some View {
        if let credential = model.quickCredential {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: Double(credential.period))) { tick in
                let code = credential.code(at: tick.date)
                let show = !model.hideCodes || hovered || focused.wrappedValue == .quickCode
                HStack(spacing: 12) {
                    Text(model.copied == credential.id ? "Copied" : "Current code").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    CodeButton(record: credential, code: code, show: show, underline: focused.wrappedValue == .quickCode,
                               clock: model.clock, pulse: pulse) { copy(code, credential, at: Date()) }
                        .onHover { hovered = $0 }.focused(focused, equals: .quickCode)
                        .accessibilityLabel("Copy current code")
                        .accessibilityValue(show ? code : "Hidden").help("Copy code")
                }
            }
        } else if model.quickKeyInvalid {
            Text("Not a valid setup key.").font(.callout)
        } else {
            Text("Paste a setup key to see its current code.").font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Return copies only a valid result. One moment gives both the code and how long it stays copied.
    private func copyCurrent() {
        guard let credential = model.quickCredential else { return }
        let now = Date()
        copy(credential.code(at: now), credential, at: now)
    }

    private func copy(_ code: String, _ credential: Credential, at date: Date) {
        if model.copy(code, for: credential, date: date), !reduceMotion { pulse += 1 }
    }
}

private struct ScanPane: View {
    @ObservedObject var camera: Camera
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.06))
                if camera.problem == nil {
                    CameraPreview(session: camera.session)
                    Image(systemName: "viewfinder").font(.system(size: 70, weight: .ultraLight)).foregroundStyle(.white)
                } else if let problem = camera.problem {
                    Text(problem).multilineTextAlignment(.center).padding()
                }
            }.frame(minHeight: 72, maxHeight: 150).clipShape(RoundedRectangle(cornerRadius: 10))
            Text("Show each transfer QR from Google Authenticator to your Mac camera.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 2)
    }
}

// Local gestures keep account data inside the list. Only name areas can start a move.
private struct AccountHandles: PreferenceKey {
    static var defaultValue: [UUID: CGRect] { [:] }
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// One window size for every screen: the header, the saved accounts' rows and the list's bottom margin.
/// Never shorter than three rows, so the first launch has room to set things up, and never taller than
/// the list's old limit; more accounts scroll.
enum WindowLayout {
    static let width: CGFloat = 382
    static let header: CGFloat = 39
    static let listBottom: CGFloat = 9
    static let maximumList: CGFloat = 379

    static func height(accounts: Int) -> CGFloat {
        header + min(maximumList, CGFloat(max(3, accounts)) * AccountLayout.pitch - 1) + listBottom
    }
}

enum AccountLayout {
    static let viewport = "accountViewport"
    static let pitch: CGFloat = 62

    static func slot(y: CGFloat, count: Int) -> Int {
        min(count, max(0, Int(floor(y / pitch + 0.5))))
    }
}
