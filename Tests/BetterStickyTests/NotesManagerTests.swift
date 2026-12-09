import AppKit
import SwiftUI
import XCTest
@testable import BetterSticky

final class NotesManagerTests: XCTestCase {
    private func note(_ texts: [String], open: Bool = true, deleted: Bool = false, updated: TimeInterval) -> Note {
        var n = Note(pages: texts.map { NotePage(text: $0) }, frame: Rect(x: 0, y: 0, w: 260, h: 230))
        n.isOpen = open
        n.deletedAt = deleted ? Date() : nil
        n.updated = Date(timeIntervalSinceNow: -updated)
        return n
    }

    func testFilterAndSearch() {
        let groceries = note(["Groceries\nmilk\neggs"], updated: 50)
        let work = note(["Launch\nwrite post", "Ideas\nvideo about docking"], open: false, updated: 10)
        let gone = note(["Old list\nmilk"], open: false, deleted: true, updated: 5)
        let all = [groceries, work, gone]

        XCTAssertEqual(NotesSearch.filter(all, query: "", filter: .all).map(\.id), [work.id, groceries.id], "newest first, no deleted")
        XCTAssertEqual(NotesSearch.filter(all, query: "", filter: .open).map(\.id), [groceries.id])
        XCTAssertEqual(NotesSearch.filter(all, query: "", filter: .closed).map(\.id), [work.id])
        XCTAssertEqual(NotesSearch.filter(all, query: "", filter: .deleted).map(\.id), [gone.id])
        XCTAssertEqual(NotesSearch.filter(all, query: "MILK", filter: .all).map(\.id), [groceries.id])
        XCTAssertEqual(NotesSearch.filter(all, query: "video docking", filter: .all).map(\.id), [work.id], "searches every tab, all words")
        XCTAssertEqual(NotesSearch.filter(all, query: "milk", filter: .deleted).map(\.id), [gone.id])
    }

    func testPreviewSkipsTheTitleLine() {
        XCTAssertEqual(NotesSearch.preview("Title\n☐ one\n\n☑ two"), "☐ one  ·  ☑ two")
        XCTAssertEqual(NotesSearch.preview("Only a title"), "")
        XCTAssertEqual(NotesSearch.preview("T\n" + String(repeating: "a", count: 300), limit: 20).count, 20)
    }

    func testStoreAnnouncesChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder)
        let model = NotesLibraryModel(store: store)
        let n = note(["Hello"], updated: 0)
        store.upsert(n)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(model.notes.map(\.id), [n.id])
        store.remove(n.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(model.notes.isEmpty)
    }
}
