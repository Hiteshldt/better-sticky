import XCTest
@testable import BetterSticky

final class NoteTextTests: XCTestCase {
    func testTitleSkipsMarkersAndBlankLines() {
        XCTAssertEqual(NoteText.title("\n\n# Groceries\n☐ milk"), "Groceries")
        XCTAssertEqual(NoteText.title("☐ call dentist"), "call dentist")
        XCTAssertEqual(NoteText.title("   \n"), "Empty note")
    }

    func testProgressCountsChecklistItems() {
        XCTAssertEqual(NoteText.progress("Todo\n☑ a\n☐ b\n☐ c"), "1/3")
        XCTAssertEqual(NoteText.progress("no list here"), "")
    }

    func testMarkdownRoundTrip() {
        let text = "Plan\n☐ one\n☑ two\n• point\n1. first"
        let markdown = NoteText.toMarkdown(text)
        XCTAssertEqual(markdown, "Plan\n- [ ] one\n- [x] two\n- point\n1. first")
        XCTAssertEqual(NoteText.fromMarkdown(markdown), text)
    }

    func testListContinuation() {
        XCTAssertEqual(NoteText.listPrefix(of: "☐ buy"), "☐ ")
        XCTAssertEqual(NoteText.listPrefix(of: "12. step"), "12. ")
        XCTAssertNil(NoteText.listPrefix(of: "2024 was"))
        XCTAssertEqual(NoteText.nextPrefix(after: "☑ "), "☐ ")
        XCTAssertEqual(NoteText.nextPrefix(after: "9. "), "10. ")
        XCTAssertEqual(NoteText.nextPrefix(after: "• "), "• ")
    }
}

final class TabTests: XCTestCase {
    func testVersionOneNoteBecomesOneTab() throws {
        let json = #"{"notes":[{"text":"Groceries\n☐ milk"}]}"#
        let note = try XCTUnwrap(Store.decode(Data(json.utf8)).first)
        XCTAssertEqual(note.pages.count, 1)
        XCTAssertEqual(note.text, "Groceries\n☐ milk")
        XCTAssertEqual(note.current, 0)
    }

    func testTabsSurviveSaving() throws {
        var note = Note(pages: [NotePage(text: "Work"), NotePage(text: "Home"), NotePage()], frame: Rect(x: 0, y: 0, w: 260, h: 230))
        note.current = 1
        note.text = "Home\n☐ bins"
        let data = try Store.encoder.encode(Library(notes: [note]))
        let back = try XCTUnwrap(Store.decode(data).first)
        XCTAssertEqual(back.pages.map(\.text), ["Work", "Home\n☐ bins", ""])
        XCTAssertEqual(back.current, 1)
        // Version 1.0 reads `text`: it still gets every tab.
        let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let first = (raw?["notes"] as? [[String: Any]])?.first
        XCTAssertEqual(first?["text"] as? String, "Work\n\nHome\n☐ bins\n\n")
    }

    func testBadCurrentIndexIsClamped() throws {
        let json = #"{"notes":[{"pages":[{"text":"a"},{"text":"b"}],"current":7}]}"#
        let note = try XCTUnwrap(Store.decode(Data(json.utf8)).first)
        XCTAssertEqual(note.current, 1)
        XCTAssertEqual(note.text, "b")
    }

    func testTitleAndBlankLookAtEveryTab() {
        var note = Note(pages: [NotePage(), NotePage(text: "Second")], frame: Rect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertEqual(note.title, "Second")
        XCTAssertFalse(note.isBlank)
        note.pages = [NotePage(text: "  "), NotePage()]
        XCTAssertTrue(note.isBlank)
        XCTAssertEqual(note.pages[1].title, "New Tab")
        note.pages = []
        XCTAssertEqual(note.pages.count, 1, "a note always keeps one tab")
    }

    func testMarkdownJoinsTabsWithARule() {
        let note = Note(pages: [NotePage(text: "A\n☐ x"), NotePage(), NotePage(text: "B")], frame: Rect(x: 0, y: 0, w: 1, h: 1))
        XCTAssertEqual(NoteText.markdown(for: note), "A\n- [ ] x\n\n---\n\nB")
    }
}

final class StoreTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BetterStickyTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testNotesSurviveARestart() {
        let store = Store(folder: folder)
        XCTAssertTrue(store.isFirstLaunch)
        var note = Note(text: "keep me", color: .blue, frame: Rect(x: 10, y: 20, w: 300, h: 200))
        note.dock = .right
        note.dockY = 400
        store.upsert(note)
        store.saveNow()

        let reopened = Store(folder: folder)
        XCTAssertFalse(reopened.isFirstLaunch)
        XCTAssertEqual(reopened.notes, [note].map { n in
            // Dates go through ISO 8601, which drops sub-second precision.
            var copy = n
            copy.created = reopened.notes[0].created
            copy.updated = reopened.notes[0].updated
            return copy
        })
    }

    func testOldOrPartialNotesStillDecode() throws {
        let json = #"{"notes":[{"text":"hello","color":"teal"}]}"#
        let notes = try Store.decode(Data(json.utf8))
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes[0].text, "hello")
        XCTAssertEqual(notes[0].color, .yellow) // unknown colour falls back
        XCTAssertTrue(notes[0].floating)
        XCTAssertNil(notes[0].dock)
    }

    func testUnreadableFileIsKeptAndLastGoodCopyUsed() throws {
        let first = Store(folder: folder)
        first.upsert(Note(text: "good", frame: Rect(x: 0, y: 0, w: 200, h: 200)))
        first.saveNow()
        _ = Store(folder: folder) // opening it keeps notes.previous.json
        try Data("{ broken".utf8).write(to: folder.appendingPathComponent("notes.json"))

        let recovered = Store(folder: folder)
        XCTAssertEqual(recovered.notes.map(\.text), ["good"])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("notes.unreadable-") })
    }

    func testTrashIsPurgedAfterThirtyDays() {
        let store = Store(folder: folder)
        var old = Note(text: "old", frame: Rect(x: 0, y: 0, w: 200, h: 200))
        old.deletedAt = Date().addingTimeInterval(-31 * 86_400)
        var recent = Note(text: "recent", frame: Rect(x: 0, y: 0, w: 200, h: 200))
        recent.deletedAt = Date().addingTimeInterval(-2 * 86_400)
        store.upsert(old)
        store.upsert(recent)
        store.purgeTrash()
        XCTAssertEqual(store.notes.map(\.text), ["recent"])
    }
}

final class BackupTests: XCTestCase {
    func testDailyBackupsArePrunedToTheNewest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BetterStickyBackups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try Store.encoder.encode(Library(notes: [Note(text: "a", frame: Rect(x: 0, y: 0, w: 1, h: 1))]))
        for day in 0..<6 {
            try Backups.writeDaily(data, in: dir, date: Date().addingTimeInterval(Double(-day) * 86_400), keep: 3)
        }
        try Backups.writeSnapshot(data, in: dir, label: "before-restore")
        let files = Backups.list(in: dir)
        XCTAssertEqual(files.filter { !$0.isSnapshot }.count, 3)
        XCTAssertEqual(files.filter(\.isSnapshot).count, 1)
        XCTAssertEqual(files.first?.noteCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(Backups.dailyName(Date())).path))
    }

    func testMarkdownExportGivesEachNoteAFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BetterStickyExport-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = [
            Note(text: "Same\n☐ x", frame: Rect(x: 0, y: 0, w: 1, h: 1)),
            Note(text: "Same", frame: Rect(x: 0, y: 0, w: 1, h: 1))
        ]
        try Backups.exportMarkdown(notes, to: dir)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(names, ["Same 2.md", "Same.md"])
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("Same.md"), encoding: .utf8), "Same\n- [ ] x")
    }
}

final class DockGeometryTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)

    func testTabSitsOnTheEdgeAndStaysOnScreen() {
        let left = DockGeometry.tabFrame(.left, centerY: 400, in: screen)
        XCTAssertEqual(left.minX, 0)
        XCTAssertEqual(left.midY, 400)
        let right = DockGeometry.tabFrame(.right, centerY: 5000, in: screen)
        XCTAssertEqual(right.maxX, 1440)
        XCTAssertEqual(right.maxY, 875)
    }

    func testPeekOpensFromTheTabTop() {
        let peek = DockGeometry.peekFrame(size: CGSize(width: 260, height: 230), .right, centerY: 500, in: screen)
        XCTAssertEqual(peek.maxX, 1440)
        XCTAssertEqual(peek.maxY, 500 + DockGeometry.tabSize.height / 2)
    }

    func testLostNotesComeBackOnScreen() {
        let offscreen = CGRect(x: 3000, y: 2000, width: 260, height: 230)
        let fixed = DockGeometry.ensureReachable(offscreen, screens: [screen], fallback: screen)
        XCTAssertTrue(screen.contains(fixed))
        let fine = CGRect(x: 100, y: 100, width: 260, height: 230)
        XCTAssertEqual(DockGeometry.ensureReachable(fine, screens: [screen], fallback: screen), fine)
    }

    func testInnerEdgeBetweenTwoScreensDoesNotDock() {
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        XCTAssertFalse(DockGeometry.isOuterEdge(.right, of: screen, among: [screen, second]))
        XCTAssertTrue(DockGeometry.isOuterEdge(.left, of: screen, among: [screen, second]))
        XCTAssertTrue(DockGeometry.isOuterEdge(.right, of: second, among: [screen, second]))
    }
}
