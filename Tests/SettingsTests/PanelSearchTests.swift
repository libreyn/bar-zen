import SwiftUI
import XCTest
import ZenCompatibility
import ZenSystem
import ZenUI
@testable import BarModule

final class PanelSearchTests: XCTestCase {
    private func tile(_ id: String, _ name: String, _ keys: UInt32...) -> Tile {
        Tile(id: id, name: name, icon: NSImage(size: NSSize(width: 16, height: 16)), keys: keys)
    }

    func testPreservesLayoutAndSelectsOnlyRunningMatches() {
        let tiles = [tile("old", "Tail"), tile("other", "Mail", 7),
                     tile("first", "Tailscale", 3, 4), tile("last", "Retail", 6)]
        var search = PanelSearch()
        XCTAssertNil(search.target(in: tiles))
        search.edit(" TAIL ", in: tiles)
        XCTAssertEqual(search.results(in: tiles).map(\.id), ["old", "first", "last"])
        XCTAssertEqual(search.target(in: tiles), .init(owner: "first", window: 3))
        search.move(forward: false, in: tiles)
        XCTAssertEqual(search.target(in: tiles)?.owner, "last")
        search.move(forward: true, in: tiles)
        XCTAssertEqual(search.target(in: tiles)?.owner, "first")
        search.edit("", in: tiles)
        XCTAssertEqual(search.results(in: tiles).map(\.id), tiles.map(\.id))
        XCTAssertNil(search.target(in: tiles))
    }

    func testNoAccidentalSelectionOnWhitespaceMissingOrUnavailableResults() {
        let tiles = [tile("saved", "Offline"), tile("live", "Live", 1)]
        var search = PanelSearch()
        for query in ["", " ", "none", "offline"] {
            search.edit(query, in: tiles)
            search.move(forward: true, in: tiles)
            XCTAssertNil(search.target(in: tiles))
        }
        search.edit("none", in: tiles)
        XCTAssertTrue(search.results(in: tiles).isEmpty)
    }

    func testRefreshNeverRetargetsReturnToAnotherWindowOrOwner() {
        let original = tile("one", "Mail", 1)
        let neighbor = tile("two", "Mail", 2)
        var search = PanelSearch()
        search.edit("mail", in: [original, neighbor])
        XCTAssertEqual(search.target(in: [neighbor, original])?.owner, "one")
        XCTAssertNil(search.target(in: [neighbor]))
        XCTAssertNil(search.target(in: [tile("one", "Mail", 3), neighbor]))
        XCTAssertNil(search.target(in: [tile("other", "Mail", 1)]))
        search.move(forward: true, in: [neighbor])
        XCTAssertEqual(search.target(in: [neighbor])?.owner, "two")
    }

    @MainActor func testOffscreenPanelAcceptsTextAndNativeCommands() throws {
        _ = NSApplication.shared
        let panel = ZenPanel()
        defer { panel.close() }
        var query = ""
        var actions: [String] = []
        let host = NSHostingView(rootView: PanelSearchInput(
            edit: { query = $0 }, move: { actions.append($0 ? "next" : "previous") },
            submit: { actions.append("submit") }
        ).frame(width: 200, height: 24))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(panel.initialFirstResponder as? PanelSearchInput.Field)
        XCTAssertTrue(panel.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("ta", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(query, "ta")
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(field.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(actions.isEmpty)
        editor.insertText("", replacementRange: editor.markedRange())
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(actions, ["next", "previous", "submit"])
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(query, "t")
        editor.insertText("ail", replacementRange: NSRange(location: NSNotFound, length: 0))
        let selectAll = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertTrue(Controller.selectAllSearchText(selectAll, in: panel))
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        let localized = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: String(UnicodeScalar(0x3141)!), isARepeat: false, keyCode: 0))
        XCTAssertTrue(Controller.selectAllSearchText(localized, in: panel))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 4))
        editor.deleteBackward(nil)
        XCTAssertEqual(query, "")
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testDashboardFiltersWithoutChangingLayoutOrLosingFocus() throws {
        _ = NSApplication.shared
        let model = Manager(preview: ZenServices(previewLogin: .off, trusted: true, updates: .unavailable),
                            os: ZenOSVersion(15, 1))
        let names = ["Tailscale", "Mail", "Notes", "Calendar", "Maps", "Drive", "Slack", "Music", "Photos"]
        model.tiles = names.enumerated().map { i, name in
            Tile(id: name, name: name, icon: NSImage(systemSymbolName: "\(i).circle", accessibilityDescription: nil)!,
                 keys: [UInt32(i + 1)])
        }
        let saved = Dictionary(uniqueKeysWithValues: names.map { ($0, $0) })
        model.hidden = saved
        let panel = ZenPanel()
        defer { panel.close() }
        let host = NSHostingView(rootView: Dashboard(model: model, openSettings: {}))
        panel.contentView = host
        func layout() {
            for _ in 0..<3 {
                panel.setContentSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
        }
        layout()
        let field = try XCTUnwrap(panel.initialFirstResponder as? PanelSearchInput.Field)
        XCTAssertTrue(panel.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let initial = host.fittingSize
        XCTAssertEqual(editor.insertionPointColor, .clear)
        editor.insertText("Ta", replacementRange: NSRange(location: NSNotFound, length: 0))
        layout()
        XCTAssertTrue(field.currentEditor() === editor)
        XCTAssertLessThan(host.fittingSize.height, initial.height)
        XCTAssertEqual(host.fittingSize.width, initial.width)
        editor.insertText("xy", replacementRange: NSRange(location: NSNotFound, length: 0))
        layout()
        XCTAssertEqual(field.stringValue, "Taxy")
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        layout()
        XCTAssertEqual(host.fittingSize, initial)
        editor.insertText("Mail", replacementRange: NSRange(location: NSNotFound, length: 0))
        layout()
        model.trusted = false
        layout()
        model.trusted = true
        layout()
        XCTAssertEqual(host.fittingSize, initial)
        XCTAssertEqual((panel.initialFirstResponder as? PanelSearchInput.Field)?.stringValue, "")
        XCTAssertEqual(model.tiles.map(\.id), names)
        XCTAssertEqual(model.hidden, saved)
        XCTAssertFalse(panel.isVisible)
    }
}
