import AppKit
import XCTest
@testable import BetterSticky

final class FormattingTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testStylesSaveCompactlyAndOldPagesStillOpen() throws {
        let page = NotePage(text: "Hello world", styles: [StyleRun(at: 6, len: 5, style: TextStyle(bold: true, color: .red))])
        let data = try JSONEncoder().encode(page)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"b\":true"))
        XCTAssertTrue(json.contains("\"c\":\"red\""))
        XCTAssertFalse(json.contains("\"i\""), "unset styles aren't written")
        XCTAssertEqual(try JSONDecoder().decode(NotePage.self, from: data), page)

        let plain = try JSONEncoder().encode(NotePage(text: "x"))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("styles"))
        let old = try JSONDecoder().decode(NotePage.self, from: Data(#"{"text":"x"}"#.utf8))
        XCTAssertEqual(old.styles, [])
        let odd = try JSONDecoder().decode(StyleRun.self, from: Data(#"{"at":-3,"len":2,"z":40,"c":"teal"}"#.utf8))
        XCTAssertEqual(odd.at, 0)
        XCTAssertEqual(odd.style.size, 3)
        XCTAssertNil(odd.style.color)
    }

    func testMarkdownKeepsBoldItalicAndStrike() {
        let text = "Plan\n☐ Buy milk\nsee you soon"
        let runs = [
            StyleRun(at: 5, len: 10, style: TextStyle(bold: true)),          // the whole checklist line
            StyleRun(at: 16, len: 4, style: TextStyle(italic: true)),        // "see " (trailing space stays outside)
            StyleRun(at: 24, len: 4, style: TextStyle(strike: true, color: .blue))
        ]
        XCTAssertEqual(NoteText.markdown(for: NotePage(text: text, styles: runs)),
                       "Plan\n- [ ] **Buy milk**\n*see* you ~~soon~~")
        XCTAssertEqual(NoteText.withEmphasis("abc", [StyleRun(at: 0, len: 3, style: TextStyle(color: .red))]), "abc",
                       "colour alone has no Markdown")
    }

    func testFormattingInTheEditor() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let c = NoteController(note: Note(text: "Title\nhello world", frame: Rect(NSRect(x: screen.midX - 150, y: screen.midY, width: 300, height: 240))), app: nil)
        defer { c.teardown() }
        c.show(focus: true)
        wait(0.2)
        let tv = c.textView
        let world = NSRange(location: 12, length: 5)

        tv.setSelectedRange(world)
        tv.toggle(.bold)
        XCTAssertEqual(c.note.pages[0].styles, [StyleRun(at: 12, len: 5, style: TextStyle(bold: true))])
        let font = try XCTUnwrap(tv.textStorage?.attribute(.font, at: 13, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual(tv.selectedRange(), world, "the selection stays for more formatting")
        XCTAssertTrue(tv.selectionStyle.bold)

        // Each click is its own undo step (the undo manager groups by run-loop turn).
        wait(0.05)
        tv.setTextColor(.red)
        wait(0.05)
        tv.stepSize(1)
        wait(0.05)
        XCTAssertEqual(tv.textStorage?.attribute(.foregroundColor, at: 13, effectiveRange: nil) as? NSColor, NSColor.systemRed)
        let big = try XCTUnwrap(tv.textStorage?.attribute(.font, at: 13, effectiveRange: nil) as? NSFont)
        XCTAssertGreaterThan(big.pointSize, CGFloat(Prefs.shared.fontSize))
        XCTAssertEqual(c.note.pages[0].styles.first?.style, TextStyle(bold: true, color: .red, size: 1))

        // Undo takes formatting steps back one at a time.
        tv.undoManager?.undo()
        wait(0.05)
        tv.undoManager?.undo()
        wait(0.05)
        XCTAssertEqual(c.note.pages[0].styles.first?.style, TextStyle(bold: true))

        // Typing straight after bold text carries on in bold.
        tv.setSelectedRange(NSRange(location: 17, length: 0))
        tv.insertText("!", replacementRange: tv.selectedRange())
        XCTAssertEqual(c.note.pages[0].styles, [StyleRun(at: 12, len: 6, style: TextStyle(bold: true))])
        XCTAssertEqual(c.note.text, "Title\nhello world!")

        // Formatting stays with its tab.
        c.newPage()
        tv.insertText("plain", replacementRange: tv.selectedRange())
        XCTAssertEqual(c.note.pages[1].styles, [], "a new tab doesn't inherit formatting")
        c.selectPage(0)
        XCTAssertEqual(tv.styleRuns, [StyleRun(at: 12, len: 6, style: TextStyle(bold: true))])

        // Shortcuts: ⌘I and ⇧⌘X on a selection.
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        let cmdI = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: c.panel.windowNumber,
                                    context: nil, characters: "i", charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34)!
        XCTAssertTrue(c.panel.performKeyEquivalent(with: cmdI))
        let strike = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: c.panel.windowNumber,
                                      context: nil, characters: "X", charactersIgnoringModifiers: "X", isARepeat: false, keyCode: 7)!
        XCTAssertTrue(c.panel.performKeyEquivalent(with: strike))
        XCTAssertEqual(tv.styleRuns.first, StyleRun(at: 6, len: 5, style: TextStyle(italic: true, strike: true)))

        // Toggling bold on a mixed selection makes it all bold; again turns it all off.
        tv.setSelectedRange(NSRange(location: 6, length: 12))
        tv.toggle(.bold)
        XCTAssertTrue(tv.selectionStyle.bold)
        tv.toggle(.bold)
        XCTAssertFalse(tv.styleRuns.contains { $0.style.bold })

        // ⌘B with nothing selected: what you type next is bold.
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        tv.toggle(.bold)
        tv.insertText(" yes", replacementRange: tv.selectedRange())
        XCTAssertEqual(tv.styleRuns.last, StyleRun(at: 18, len: 4, style: TextStyle(bold: true)))

        // The bar appears over a selection when the note has the keyboard.
        tv.setSelectedRange(world)
        wait(0.3)
        if c.panel.isKeyWindow {
            let bar = try XCTUnwrap(c.formatBar.frame, "format bar is showing")
            let line = tv.firstRect(forCharacterRange: world, actualRange: nil)
            XCTAssertEqual(bar.minY, line.maxY + 6, accuracy: 1, "just above the selected line")
            tv.setSelectedRange(NSRange(location: 3, length: 0))
            wait(0.2)
            XCTAssertNil(c.formatBar.frame, "and goes away when nothing is selected")
        }
    }
}
