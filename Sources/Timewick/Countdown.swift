import AppKit
import Combine
import SwiftUI
import TimewickCore

/// Six dashes under a time-based code, a fifth of its period each. They move once a second straight on
/// their layers, so the countdown never makes SwiftUI rebuild the window. The clock stops while the
/// window can't be seen.
struct Countdown: NSViewRepresentable {
    let record: Credential
    let clock: Clock
    func makeNSView(context: Context) -> CountdownView { CountdownView(record: record, clock: clock) }
    func updateNSView(_ view: CountdownView, context: Context) {
        view.record = record
        view.refresh()
    }
}

final class CountdownView: NSView {
    var record: Credential
    private let clock: Clock
    private let tracks = (0..<6).map { _ in CALayer() }
    private let fills = (0..<6).map { _ in CALayer() }
    private var ticks: AnyCancellable?

    init(record: Credential, clock: Clock) {
        self.record = record
        self.clock = clock
        super.init(frame: .zero)
        wantsLayer = true
        for (track, fill) in zip(tracks, fills) {
            layer?.addSublayer(track)
            layer?.addSublayer(fill)
        }
        ticks = clock.$now.sink { [weak self] now in self?.refresh(at: now) }
    }
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 2) }
    override func layout() { super.layout(); refresh() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }

    func refresh(at date: Date? = nil) {
        let remaining = record.fractionRemaining(at: date ?? clock.now)
        // Matched to how SwiftUI drew the primary colour at 18 % and 85 % on the glass, which softens it
        // (measured on the README screenshots); orange for the last five seconds.
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = dark ? NSColor.white : NSColor.black
        let track = ink.withAlphaComponent(dark ? 0.035 : 0.09).cgColor
        let fill = remaining * Double(record.period) <= 5 ? NSColor.systemOrange.cgColor : ink.withAlphaComponent(dark ? 0.77 : 0.74).cgColor
        let gap: CGFloat = 3, width = max(0, (bounds.width - gap * 5) / 6), height = bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<6 {
            let x = CGFloat(i) * (width + gap)
            let share = CGFloat(min(1, max(0, remaining * 6 - Double(i))))
            tracks[i].frame = CGRect(x: x, y: 0, width: width, height: height)
            tracks[i].cornerRadius = height / 2
            tracks[i].backgroundColor = track
            fills[i].frame = CGRect(x: x, y: 0, width: width * share, height: height)
            fills[i].cornerRadius = min(height, width * share) / 2
            fills[i].backgroundColor = fill
        }
        CATransaction.commit()
    }
}
