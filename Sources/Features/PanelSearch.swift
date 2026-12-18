import SwiftUI

// Keep a specific owner and window selected across inventory refreshes.
// A disappearing result must never turn Return into a click on its neighbor.
struct PanelSearch {
    struct Selection: Equatable {
        let owner: String
        let window: UInt32
    }

    private(set) var text = ""
    private var selection: Selection?
    var active: Bool { !text.isEmpty }

    func results(in tiles: [Tile]) -> [Tile] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return tiles }
        return tiles.filter { $0.name.localizedStandardContains(query) }
    }

    private func candidates(in tiles: [Tile]) -> [Selection] {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return results(in: tiles).compactMap { tile in
            tile.keys.first.map { Selection(owner: tile.id, window: $0) }
        }
    }

    func target(in tiles: [Tile]) -> Selection? {
        guard let selection, candidates(in: tiles).contains(selection) else { return nil }
        return selection
    }

    mutating func edit(_ value: String, in tiles: [Tile]) {
        text = value
        selection = candidates(in: tiles).first
    }

    mutating func move(forward: Bool, in tiles: [Tile]) {
        let items = candidates(in: tiles)
        guard let selection, let index = items.firstIndex(of: selection) else {
            selection = forward ? items.first : items.last
            return
        }
        self.selection = items[(index + (forward ? 1 : -1) + items.count) % items.count]
    }
}

// Use the panel's own field editor so input methods and text editing stay native.
struct PanelSearchInput: NSViewRepresentable {
    let edit: (String) -> Void
    let move: (Bool) -> Void
    let submit: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: 15, weight: .semibold)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Search hidden icons")
        field.toolTip = "Type to find a hidden icon"
        field.delegate = field
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.input = self
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        var input: PanelSearchInput?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, window.isKeyWindow,
                      self.currentEditor() == nil else { return }
                window.makeFirstResponder(self)
            }
        }

        // The standalone menu bar app has no Edit menu to route Select All.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.type == .keyDown,
               event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "a",
               let editor = currentEditor(), window?.firstResponder === editor {
                editor.selectAll(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            updateCursor()
            return accepted
        }

        func controlTextDidChange(_ notification: Notification) {
            updateCursor()
            input?.edit(stringValue)
        }

        private func updateCursor() {
            (currentEditor() as? NSTextView)?.insertionPointColor = stringValue.isEmpty ? .clear : .textColor
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): input?.move(false)
            case #selector(NSResponder.moveDown(_:)): input?.move(true)
            case #selector(NSResponder.insertNewline(_:)): input?.submit()
            default: return false
            }
            return true
        }
    }
}
