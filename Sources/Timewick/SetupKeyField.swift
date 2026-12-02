import AppKit
import SwiftUI

/// The setup key as plain, visible text in a native field. A usual 52-character key wraps onto a second
/// line instead of shrinking; a very long one scrolls inside a few lines.
///
/// A single click on the filled field selects the whole key, even while it is being edited, and so does
/// Tab. The click selects once it is over, so the mouse-up can't put the caret back. Dragging still
/// selects a part; arrows and typing behave as usual. The key stays in memory only: no spelling,
/// completion or replacement, and no undo once the field goes.
struct SetupKeyField: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void
    let onCancel: () -> Void
    static let maximumLines = 4

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SetupKeyTextField {
        let field = SetupKeyTextField()
        field.delegate = context.coordinator
        field.stringValue = text
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byCharWrapping
        field.maximumNumberOfLines = 0
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityLabel("Setup key")
        field.focusOnAppear = true
        return field
    }

    func updateNSView(_ field: SetupKeyTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: SetupKeyTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 346
        guard let cell = field.cell?.copy() as? NSTextFieldCell else { return nil }
        let bounds = NSRect(x: 0, y: 0, width: width, height: 10_000)
        cell.stringValue = "W"
        let oneLine = cell.cellSize(forBounds: bounds).height
        cell.stringValue = text.isEmpty ? "W" : text
        let lineHeight = field.font.map { ceil($0.ascender - $0.descender + $0.leading) } ?? 16
        let limit = oneLine + lineHeight * CGFloat(Self.maximumLines - 1)
        return CGSize(width: width, height: ceil(min(cell.cellSize(forBounds: bounds).height, limit)))
    }

    static func dismantleNSView(_ field: SetupKeyTextField, coordinator: Coordinator) {
        field.window?.endEditing(for: field)
        field.forget()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SetupKeyField
        init(_ parent: SetupKeyField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel(); return true
            default: return false
            }
        }
    }
}

final class SetupKeyTextField: NSTextField {
    var focusOnAppear = false

    /// A field editor only this field uses, so a click can end with the whole key selected.
    private(set) lazy var editor: SetupKeyEditor = {
        let editor = SetupKeyEditor()
        editor.field = self
        editor.isFieldEditor = true
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.smartInsertDeleteEnabled = false
        editor.writingToolsBehavior = .none
        return editor
    }()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if focusOnAppear, window != nil {
            focusOnAppear = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        // Keyboard focus selects the whole key at once; a click does it when the click is over.
        if NSApp.currentEvent?.type != .leftMouseDown { currentEditor()?.selectAll(nil) }
        return true
    }

    /// Drops the key from the field, its editor and the editor's undo history.
    func forget() {
        stringValue = ""
        editor.string = ""
        editor.undoManager?.removeAllActions(withTarget: editor)
        window?.undoManager?.removeAllActions(withTarget: editor)
    }

}

final class SetupKeyEditor: NSTextView {
    weak var field: SetupKeyTextField?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event) // tracks the click until the button is released
        // A plain single click left a caret: take the whole key. A drag or a double click keeps its selection.
        if event.clickCount == 1, selectedRange().length == 0, !string.isEmpty { selectAll(nil) }
    }
}
