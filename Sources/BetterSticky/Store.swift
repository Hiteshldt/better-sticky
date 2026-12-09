import Foundation

/// Keeps every note in one JSON file and writes it shortly after each change.
/// A file that can't be read is never overwritten: it is moved aside and the last good copy is used.
final class Store {
    /// Posted (on the main queue) whenever a note is added, changed or removed.
    static let didChange = Notification.Name("BetterStickyStoreDidChange")

    let folder: URL
    private(set) var notes: [Note] = []
    private(set) var isFirstLaunch = false
    private var pendingSave: DispatchWorkItem?

    var fileURL: URL { folder.appendingPathComponent("notes.json") }
    var previousURL: URL { folder.appendingPathComponent("notes.previous.json") }

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Better Sticky", isDirectory: true)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func decode(_ data: Data) throws -> [Note] {
        try decoder.decode(Library.self, from: data).notes
    }

    init(folder: URL = Store.defaultFolder) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            if let data = try? Data(contentsOf: previousURL), let saved = try? Store.decode(data) {
                notes = saved
            } else {
                isFirstLaunch = true
            }
            return
        }
        do {
            notes = try Store.decode(Data(contentsOf: fileURL))
            // Keep the copy we just opened, so a bad write later can still be undone.
            try? fm.removeItem(at: previousURL)
            try? fm.copyItem(at: fileURL, to: previousURL)
        } catch {
            let aside = folder.appendingPathComponent("notes.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.moveItem(at: fileURL, to: aside)
            if let data = try? Data(contentsOf: previousURL), let saved = try? Store.decode(data) {
                notes = saved
            }
            NSLog("Better Sticky: notes.json couldn't be read (\(error)); moved to \(aside.lastPathComponent)")
        }
    }

    var active: [Note] { notes.filter { $0.deletedAt == nil } }

    var trash: [Note] {
        notes.filter { $0.deletedAt != nil }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    func note(_ id: UUID) -> Note? { notes.first { $0.id == id } }

    func upsert(_ note: Note) {
        if let i = notes.firstIndex(where: { $0.id == note.id }) {
            guard notes[i] != note else { return }
            notes[i] = note
        } else {
            notes.append(note)
        }
        changed()
    }

    func remove(_ id: UUID) {
        notes.removeAll { $0.id == id }
        changed()
    }

    func replaceAll(_ newNotes: [Note]) {
        notes = newNotes
        saveNow()
        NotificationCenter.default.post(name: Store.didChange, object: self)
    }

    private func changed() {
        scheduleSave()
        NotificationCenter.default.post(name: Store.didChange, object: self)
    }

    /// Notes in Recently Deleted for longer than `days` are removed for good.
    func purgeTrash(now: Date = Date(), days: Double = 30) {
        let cutoff = now.addingTimeInterval(-days * 86_400)
        let before = notes.count
        notes.removeAll { ($0.deletedAt ?? .distantFuture) < cutoff }
        if notes.count != before {
            saveNow()
            NotificationCenter.default.post(name: Store.didChange, object: self)
        }
    }

    func encoded() -> Data {
        (try? Store.encoder.encode(Library(notes: notes))) ?? Data()
    }

    func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoded().write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Better Sticky: couldn't save notes: \(error)")
        }
    }
}
