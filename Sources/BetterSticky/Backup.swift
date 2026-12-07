import Foundation

struct BackupFile: Identifiable, Equatable {
    let url: URL
    let date: Date
    let size: Int
    let noteCount: Int
    var id: String { url.path }
    var isSnapshot: Bool { !Backups.isDaily(url.lastPathComponent) }
}

/// One dated file per day ("BetterSticky-2026-12-07.json", rewritten through the day so it holds that day's
/// last state), plus a snapshot taken before every restore. Old files are pruned.
enum Backups {
    static let prefix = "BetterSticky-"
    static let snapshotsKept = 10

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    static func dailyName(_ date: Date) -> String {
        prefix + formatter("yyyy-MM-dd").string(from: date) + ".json"
    }

    static func snapshotName(_ date: Date, label: String) -> String {
        prefix + formatter("yyyy-MM-dd-HHmmss").string(from: date) + "-\(label).json"
    }

    static func isDaily(_ name: String) -> Bool {
        name.hasPrefix(prefix) && name.hasSuffix(".json") && name.count == dailyName(Date()).count
    }

    @discardableResult
    static func writeDaily(_ data: Data, in dir: URL, date: Date = Date(), keep: Int) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(dailyName(date))
        try data.write(to: url, options: .atomic)
        prune(dir, keep: keep)
        return url
    }

    @discardableResult
    static func writeSnapshot(_ data: Data, in dir: URL, label: String, date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(snapshotName(date, label: label))
        try data.write(to: url, options: .atomic)
        return url
    }

    static func prune(_ dir: URL, keep: Int) {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            .sorted(by: >) // names carry the date, so this is newest first
        let daily = names.filter(isDaily)
        let snapshots = names.filter { !isDaily($0) }
        for name in daily.dropFirst(max(1, keep)) + snapshots.dropFirst(snapshotsKept) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// Backups in `dir`, newest first.
    static func list(in dir: URL) -> [BackupFile] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.compactMap { name -> BackupFile? in
            guard name.hasPrefix(prefix), name.hasSuffix(".json") else { return nil }
            let url = dir.appendingPathComponent(name)
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let date = attrs?[.modificationDate] as? Date ?? .distantPast
            let size = attrs?[.size] as? Int ?? 0
            let count = ((try? Data(contentsOf: url)).flatMap { try? Store.decode($0) } ?? []).filter { $0.deletedAt == nil }.count
            return BackupFile(url: url, date: date, size: size, noteCount: count)
        }
        .sorted { $0.date > $1.date }
    }

    /// Writes each note as its own Markdown file. Returns the number written.
    @discardableResult
    static func exportMarkdown(_ notes: [Note], to dir: URL) throws -> Int {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var used = Set<String>()
        for note in notes {
            var name = NoteText.fileName(for: note)
            var n = 2
            while used.contains(name.lowercased()) { name = "\(NoteText.fileName(for: note)) \(n)"; n += 1 }
            used.insert(name.lowercased())
            try NoteText.toMarkdown(note.text).write(to: dir.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
        }
        return notes.count
    }
}

struct CloudFolder: Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
}

enum CloudFolders {
    /// Folders on this Mac that a cloud service keeps in sync. Backing up into one gives cloud backup
    /// without Better Sticky ever signing in to anything.
    static func detect() -> [CloudFolder] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var found: [CloudFolder] = []
        let icloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if fm.fileExists(atPath: icloud.path) { found.append(CloudFolder(name: "iCloud Drive", path: icloud.path)) }
        let storage = home.appendingPathComponent("Library/CloudStorage")
        for name in ((try? fm.contentsOfDirectory(atPath: storage.path)) ?? []).sorted() where !name.hasPrefix(".") {
            let url = storage.appendingPathComponent(name)
            if name.hasPrefix("GoogleDrive") {
                let drive = url.appendingPathComponent("My Drive")
                found.append(CloudFolder(name: "Google Drive", path: fm.fileExists(atPath: drive.path) ? drive.path : url.path))
            } else if name.hasPrefix("OneDrive") {
                found.append(CloudFolder(name: "OneDrive", path: url.path))
            } else if name.hasPrefix("Dropbox") {
                found.append(CloudFolder(name: "Dropbox", path: url.path))
            } else if name.hasPrefix("Box") {
                found.append(CloudFolder(name: "Box", path: url.path))
            }
        }
        return found
    }
}

/// Runs the automatic backups and keeps the list the Settings window shows.
final class BackupManager: ObservableObject {
    static let folderName = "Better Sticky Backups"

    @Published private(set) var files: [BackupFile] = []
    @Published private(set) var lastBackup: Date?
    @Published private(set) var lastError: String?
    @Published var extraFolderPath: String? {
        didSet {
            UserDefaults.standard.set(extraFolderPath, forKey: "backupExtraFolder")
            if extraFolderPath != nil { backupNow() }
        }
    }

    let store: Store
    private var lastData: Data?
    private var timer: Timer?

    var localFolder: URL { store.folder.appendingPathComponent("Backups", isDirectory: true) }
    var extraFolder: URL? {
        extraFolderPath.map { URL(fileURLWithPath: $0).appendingPathComponent(BackupManager.folderName, isDirectory: true) }
    }

    init(store: Store) {
        self.store = store
        extraFolderPath = UserDefaults.standard.string(forKey: "backupExtraFolder")
        refresh()
        lastBackup = files.first(where: { !$0.isSnapshot })?.date
    }

    func start() {
        backupIfNeeded()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.backupIfNeeded() }
        }
    }

    /// Writes today's backup when there is none yet or the notes changed since the last one.
    func backupIfNeeded() {
        let data = store.encoded()
        let today = localFolder.appendingPathComponent(Backups.dailyName(Date()))
        if data == lastData, FileManager.default.fileExists(atPath: today.path) { return }
        write(data)
    }

    @discardableResult
    func backupNow() -> Bool { write(store.encoded()) }

    @discardableResult
    private func write(_ data: Data) -> Bool {
        let keep = Prefs.shared.keepBackups
        do {
            try Backups.writeDaily(data, in: localFolder, keep: keep)
            lastData = data
            lastBackup = Date()
            lastError = nil
        } catch {
            lastError = "Couldn't save a backup: \(error.localizedDescription)"
            return false
        }
        if let extra = extraFolder {
            do {
                try Backups.writeDaily(data, in: extra, keep: keep)
            } catch {
                lastError = "Couldn't copy the backup to \(extra.deletingLastPathComponent().lastPathComponent): \(error.localizedDescription)"
            }
        }
        refresh()
        return true
    }

    func snapshot(label: String) {
        _ = try? Backups.writeSnapshot(store.encoded(), in: localFolder, label: label)
        Backups.prune(localFolder, keep: Prefs.shared.keepBackups)
        refresh()
    }

    func refresh() {
        files = Backups.list(in: localFolder)
    }
}
