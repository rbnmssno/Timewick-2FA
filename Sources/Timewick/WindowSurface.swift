import AppKit

/// Hosts the whole panel inside AppKit's Liquid Glass and accepts dropped QR images.
final class WindowSurface: NSGlassEffectView {
    private let model: AppModel

    init(content: NSView, model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        style = .regular
        cornerRadius = 17
        content.autoresizingMask = [.width, .height]
        contentView = content
        registerForDraggedTypes(Array(ImageDrop.registeredTypes))
    }
    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let offered = Set(sender.draggingPasteboard.types ?? [])
        let accepted = model.acceptsDrop && !ImageDrop.registeredTypes.isDisjoint(with: offered)
        model.dropTargeted = accepted
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { model.dropTargeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { model.dropTargeted = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        model.drop(from: sender.draggingPasteboard)
    }
}
