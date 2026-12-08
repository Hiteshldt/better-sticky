import Foundation
import CoreGraphics

enum NoteColor: String, Codable, CaseIterable {
    case yellow, orange, pink, purple, blue, green, gray

    var name: String { rawValue.capitalized }
}

enum DockEdge: String, Codable {
    case left, right
}

/// A frame in screen coordinates (origin bottom-left, like AppKit).
struct Rect: Codable, Equatable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    init(_ r: CGRect) {
        x = Double(r.origin.x); y = Double(r.origin.y); w = Double(r.width); h = Double(r.height)
    }

    var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// One tab of a note.
struct NotePage: Codable, Equatable, Identifiable {
    var id: UUID
    var text: String

    init(text: String = "") {
        id = UUID()
        self.text = text
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ((try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID()
        text = ((try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil) ?? ""
    }

    var title: String { NoteText.title(text, empty: "New Tab") }
    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct Note: Codable, Identifiable, Equatable {
    var id: UUID
    /// Always at least one. A note with two or more shows them as tabs.
    var pages: [NotePage] { didSet { if pages.isEmpty { pages = [NotePage()] }; current = min(max(current, 0), pages.count - 1) } }
    var current: Int
    var color: NoteColor
    /// The full-size, undocked frame. Folding and docking are drawn from this, never written into it.
    var frame: Rect
    var collapsed: Bool
    var dock: DockEdge?
    /// Vertical centre of the docked tab, in screen coordinates.
    var dockY: Double
    var dockScreen: UInt32?
    var floating: Bool
    var hiddenFromCapture: Bool
    var isOpen: Bool
    var created: Date
    var updated: Date
    var deletedAt: Date?

    init(text: String = "", color: NoteColor = .yellow, frame: Rect) {
        self.init(pages: [NotePage(text: text)], color: color, frame: frame)
    }

    init(pages: [NotePage], color: NoteColor = .yellow, frame: Rect) {
        id = UUID()
        self.pages = pages.isEmpty ? [NotePage()] : pages
        current = 0
        self.color = color
        self.frame = frame
        collapsed = false
        dock = nil
        dockY = 0
        dockScreen = nil
        floating = true
        hiddenFromCapture = false
        isOpen = true
        created = Date()
        updated = Date()
        deletedAt = nil
    }

    /// The text of the tab being shown.
    var text: String {
        get { pages[current].text }
        set { pages[current].text = newValue }
    }

    /// Named after its first tab that has something in it.
    var title: String {
        NoteText.title(pages.first(where: { !$0.isBlank })?.text ?? "")
    }

    var isBlank: Bool { pages.allSatisfy(\.isBlank) }

    enum CodingKeys: String, CodingKey {
        case id, pages, current, text, color, frame, collapsed, dock, dockY, dockScreen, floating, hiddenFromCapture, isOpen, created, updated, deletedAt
    }

    // Every field is optional on the way in, so older or hand-edited files still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ((try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID()
        let saved = ((try? c.decodeIfPresent([NotePage].self, forKey: .pages)) ?? nil) ?? []
        // Version 1.0 kept a single `text`.
        pages = saved.isEmpty ? [NotePage(text: ((try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil) ?? "")] : saved
        current = min(max(((try? c.decodeIfPresent(Int.self, forKey: .current)) ?? nil) ?? 0, 0), pages.count - 1)
        color = ((try? c.decodeIfPresent(NoteColor.self, forKey: .color)) ?? nil) ?? .yellow
        frame = ((try? c.decodeIfPresent(Rect.self, forKey: .frame)) ?? nil) ?? Rect(x: 240, y: 240, w: 260, h: 230)
        collapsed = ((try? c.decodeIfPresent(Bool.self, forKey: .collapsed)) ?? nil) ?? false
        dock = (try? c.decodeIfPresent(DockEdge.self, forKey: .dock)) ?? nil
        dockY = ((try? c.decodeIfPresent(Double.self, forKey: .dockY)) ?? nil) ?? 0
        dockScreen = (try? c.decodeIfPresent(UInt32.self, forKey: .dockScreen)) ?? nil
        floating = ((try? c.decodeIfPresent(Bool.self, forKey: .floating)) ?? nil) ?? true
        hiddenFromCapture = ((try? c.decodeIfPresent(Bool.self, forKey: .hiddenFromCapture)) ?? nil) ?? false
        isOpen = ((try? c.decodeIfPresent(Bool.self, forKey: .isOpen)) ?? nil) ?? true
        created = ((try? c.decodeIfPresent(Date.self, forKey: .created)) ?? nil) ?? Date()
        updated = ((try? c.decodeIfPresent(Date.self, forKey: .updated)) ?? nil) ?? created
        deletedAt = (try? c.decodeIfPresent(Date.self, forKey: .deletedAt)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(pages, forKey: .pages)
        try c.encode(current, forKey: .current)
        // Every tab's text in one field too, so version 1.0 (and anyone reading the file) still sees it all.
        try c.encode(pages.map(\.text).joined(separator: "\n\n"), forKey: .text)
        try c.encode(color, forKey: .color)
        try c.encode(frame, forKey: .frame)
        try c.encode(collapsed, forKey: .collapsed)
        try c.encodeIfPresent(dock, forKey: .dock)
        try c.encode(dockY, forKey: .dockY)
        try c.encodeIfPresent(dockScreen, forKey: .dockScreen)
        try c.encode(floating, forKey: .floating)
        try c.encode(hiddenFromCapture, forKey: .hiddenFromCapture)
        try c.encode(isOpen, forKey: .isOpen)
        try c.encode(created, forKey: .created)
        try c.encode(updated, forKey: .updated)
        try c.encodeIfPresent(deletedAt, forKey: .deletedAt)
    }
}

/// What is written to notes.json and to every backup.
struct Library: Codable {
    var version: Int
    var app: String
    var notes: [Note]

    init(notes: [Note]) {
        version = 1
        app = "Better Sticky"
        self.notes = notes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        app = ((try? c.decodeIfPresent(String.self, forKey: .app)) ?? nil) ?? "Better Sticky"
        notes = try c.decode([Note].self, forKey: .notes)
    }
}

/// Plain-text rules for a note: checklists are ☐ / ☑, bullets are •, headings are # lines.
enum NoteText {
    static let box = "☐ "
    static let done = "☑ "
    static let bullet = "• "

    static func title(_ text: String, empty: String = "Empty note") -> String {
        // The title is near the top, and this runs on every keystroke: don't scan a long note.
        for raw in text.prefix(1000).split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            if let first = line.first, "☐☑•".contains(first) { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { return line.count > 48 ? String(line.prefix(47)) + "…" : line }
        }
        return empty
    }

    /// "2/5" when the note has checklist items, otherwise empty.
    static func progress(_ text: String) -> String {
        var total = 0, checked = 0
        for line in text.split(separator: "\n") {
            if line.hasPrefix(box) { total += 1 }
            if line.hasPrefix(done) { total += 1; checked += 1 }
        }
        return total == 0 ? "" : "\(checked)/\(total)"
    }

    static func toMarkdown(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            if line.hasPrefix(box) { return "- [ ] " + line.dropFirst(2) }
            if line.hasPrefix(done) { return "- [x] " + line.dropFirst(2) }
            if line.hasPrefix(bullet) { return "- " + line.dropFirst(2) }
            return line
        }.joined(separator: "\n")
    }

    static func fromMarkdown(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            for (from, to) in [("- [ ] ", box), ("* [ ] ", box), ("- [x] ", done), ("- [X] ", done), ("* [x] ", done), ("- ", bullet), ("* ", bullet)]
            where line.hasPrefix(from) {
                return to + line.dropFirst(from.count)
            }
            return line
        }.joined(separator: "\n")
    }

    /// The list marker at the start of `line`, if it has one: ☐, ☑, • or a number like "3. ".
    static func listPrefix(of line: String) -> String? {
        for p in [box, done, bullet] where line.hasPrefix(p) { return p }
        let digits = line.prefix(while: \.isNumber)
        if !digits.isEmpty, digits.count <= 3, line.dropFirst(digits.count).hasPrefix(". ") { return digits + ". " }
        return nil
    }

    /// What the next line starts with after pressing Return on a list line.
    static func nextPrefix(after prefix: String) -> String {
        if prefix == done { return box }
        if prefix.hasSuffix(". "), let n = Int(prefix.dropLast(2)) { return "\(n + 1). " }
        return prefix
    }

    /// Typing one of these at the start of a line, then a space, turns it into a marker.
    static let shortcuts: [(String, String)] = [
        ("- [ ] ", box), ("- [] ", box), ("- [x] ", done), ("- [X] ", done),
        ("• [ ] ", box), ("• [] ", box), ("• [x] ", done),
        ("[ ] ", box), ("[] ", box), ("[x] ", done),
        ("- ", bullet), ("* ", bullet)
    ]

    /// The whole note as Markdown, tabs separated by a rule.
    static func markdown(for note: Note) -> String {
        note.pages.filter { !$0.isBlank || note.pages.count == 1 }.map { toMarkdown($0.text) }.joined(separator: "\n\n---\n\n")
    }

    static func fileName(for note: Note) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n")
        let cleaned = note.title.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Note" : String(cleaned.prefix(60))
    }
}

extension Note {
    static func welcome(frame: Rect) -> Note {
        let text = """
        Welcome to Better Sticky
        ☐ Drag a note against the left or right edge to dock it
        ☐ Double-click the top bar to fold a note
        ☐ Type [] and a space to start a checklist
        ☐ Press ⌘T to add a tab to this note
        ☐ Press ⇧⌘N anywhere for a new note
        • Notes save as you type and come back after a restart
        • Daily backups live in Settings › Backups
        """
        return Note(text: text, color: .yellow, frame: frame)
    }
}
