import Foundation
import ServiceManagement

final class Prefs: ObservableObject {
    static let shared = Prefs()
    static let didChange = Notification.Name("BetterStickyPrefsDidChange")

    private let defaults = UserDefaults.standard

    @Published var opacity: Double { didSet { defaults.set(opacity, forKey: "opacity"); post() } }
    @Published var fontSize: Double { didSet { defaults.set(fontSize, forKey: "fontSize"); post() } }
    @Published var defaultColor: NoteColor { didSet { defaults.set(defaultColor.rawValue, forKey: "defaultColor") } }
    @Published var revealOnHover: Bool { didSet { defaults.set(revealOnHover, forKey: "revealOnHover") } }
    @Published var showFormatBar: Bool { didSet { defaults.set(showFormatBar, forKey: "showFormatBar") } }
    @Published var keepBackups: Int { didSet { defaults.set(keepBackups, forKey: "keepBackups") } }
    @Published var newNoteShortcut: Shortcut? { didSet { save(newNoteShortcut, "newNoteShortcut"); post() } }
    @Published var toggleShortcut: Shortcut? { didSet { save(toggleShortcut, "toggleShortcut"); post() } }

    private init() {
        defaults.register(defaults: [
            "opacity": 1.0, "fontSize": 14.0, "defaultColor": NoteColor.yellow.rawValue,
            "revealOnHover": true, "showFormatBar": true, "keepBackups": 30
        ])
        opacity = defaults.double(forKey: "opacity")
        fontSize = defaults.double(forKey: "fontSize")
        defaultColor = NoteColor(rawValue: defaults.string(forKey: "defaultColor") ?? "") ?? .yellow
        revealOnHover = defaults.bool(forKey: "revealOnHover")
        showFormatBar = defaults.bool(forKey: "showFormatBar")
        keepBackups = max(1, defaults.integer(forKey: "keepBackups"))
        newNoteShortcut = Prefs.load("newNoteShortcut", fallback: .newNote)
        toggleShortcut = Prefs.load("toggleShortcut", fallback: .toggleAll)
    }

    private func post() { NotificationCenter.default.post(name: Prefs.didChange, object: nil) }

    // A missing key means "use the default"; an empty value means the user cleared the shortcut.
    private func save(_ shortcut: Shortcut?, _ key: String) {
        defaults.set(shortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: key)
    }

    private static func load(_ key: String, fallback: Shortcut) -> Shortcut? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
        return data.isEmpty ? nil : (try? JSONDecoder().decode(Shortcut.self, from: data)) ?? fallback
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Better Sticky: login item change failed: \(error)")
        }
    }
}
