import AppKit
import XCTest
@testable import BetterSticky

/// Drives a real note window: tabs, folding, docking and the spring animations.
final class NoteWindowTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testTabsFoldDockAndPeek() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let start = NSRect(x: screen.midX - 150, y: screen.midY - 120, width: 300, height: 240).integral
        let c = NoteController(note: Note(text: "First", frame: Rect(start)), app: nil)
        defer { c.teardown() }
        c.show(focus: false)
        wait(0.3)
        XCTAssertEqual(c.panel.frame, start)

        // Tabs
        c.newPage()
        c.textView.insertText("Second", replacementRange: c.textView.selectedRange())
        XCTAssertEqual(c.note.pages.map(\.text), ["First", "Second"])
        XCTAssertTrue(c.root.card.showsPages)
        XCTAssertEqual(c.root.card.pageBar.titles, ["First", "Second"])
        c.selectPage(0)
        XCTAssertEqual(c.textView.string, "First")
        c.movePage(from: 0, to: 1)
        XCTAssertEqual(c.note.pages.map(\.text), ["Second", "First"])
        XCTAssertEqual(c.note.current, 1, "the tab being shown stays selected when moved")
        c.cyclePage(1)
        XCTAssertEqual(c.textView.string, "Second")
        c.closePage(1)
        XCTAssertEqual(c.note.pages.map(\.text), ["Second"])
        XCTAssertFalse(c.root.card.showsPages)

        // Fold and unfold
        c.toggleCollapse()
        wait(0.6)
        XCTAssertEqual(c.panel.frame.height, headerHeight)
        XCTAssertEqual(c.panel.frame.maxY, start.maxY)
        XCTAssertNil(c.root.pin)
        c.toggleCollapse()
        wait(0.6)
        XCTAssertEqual(c.panel.frame, start)
        XCTAssertFalse(c.root.card.scroll.isHidden)

        // Dock to the right edge, peek out, slide back
        let nsScreen = try XCTUnwrap(NSScreen.main)
        c.dock(.right, screen: nsScreen, centerY: start.maxY - 46)
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.panel.frame.maxX, screen.maxX)
        XCTAssertEqual(c.root.mode, .tab)
        XCTAssertTrue(c.root.card.isHidden)

        c.peek(focus: false)
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, start.size)
        XCTAssertEqual(c.panel.frame.maxX, screen.maxX)
        XCTAssertEqual(c.root.mode, .note)
        XCTAssertNil(c.root.pin)
        XCTAssertEqual(c.root.card.frame.size, start.size)

        c.retract()
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertEqual(c.root.mode, .tab)

        // Interrupt a peek half way with a retract: it must still end up as a tab.
        c.peek(focus: false)
        wait(0.08)
        c.retract()
        wait(0.7)
        XCTAssertEqual(c.panel.frame.size, DockGeometry.tabSize)
        XCTAssertTrue(c.root.card.isHidden)

        c.undockFromMenu()
        wait(0.7)
        XCTAssertNil(c.note.dock)
        XCTAssertEqual(c.panel.frame.size, start.size)
        XCTAssertEqual(c.root.mode, .note)
        XCTAssertFalse(c.root.card.isHidden)
        XCTAssertTrue(c.root.tab.isHidden)
        XCTAssertEqual(c.note.frame.cg.size, start.size, "animations never write their in-between sizes into the note")
    }
}
