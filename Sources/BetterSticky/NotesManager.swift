import AppKit
import SwiftUI

/// What the All Notes window can ask the app to do.
struct NotesActions {
    var open: (UUID, Int?) -> Void
    var close: (UUID) -> Void
    var delete: (UUID) -> Void
    var restore: (UUID) -> Void
    var deleteForever: (UUID) -> Void
    var setColor: (UUID, NoteColor) -> Void
    var newNote: () -> Void
    var emptyTrash: () -> Void
}

/// Every note, kept up to date with the store for the All Notes window.
final class NotesLibraryModel: ObservableObject {
    @Published private(set) var notes: [Note] = []
    private let store: Store
    private var pending = false

    init(store: Store) {
        self.store = store
        notes = store.notes
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: Store.didChange, object: store)
    }

    // Typing changes the store on every key: refresh at most a few times a second.
    @objc private func storeChanged() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.pending = false
            self.notes = self.store.notes
        }
    }

    func refreshNow() { notes = store.notes }
}

enum NotesFilter: String, CaseIterable, Identifiable {
    case all = "All", open = "Open", closed = "Closed", deleted = "Deleted"
    var id: String { rawValue }

    func includes(_ note: Note) -> Bool {
        switch self {
        case .all: return note.deletedAt == nil
        case .open: return note.deletedAt == nil && note.isOpen
        case .closed: return note.deletedAt == nil && !note.isOpen
        case .deleted: return note.deletedAt != nil
        }
    }
}

enum NotesSearch {
    /// Notes whose text (any tab) has every word of the query, newest first.
    static func filter(_ notes: [Note], query: String, filter: NotesFilter) -> [Note] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return notes
            .filter { filter.includes($0) }
            .filter { note in
                guard !words.isEmpty else { return true }
                let text = note.pages.map(\.text).joined(separator: "\n").lowercased()
                return words.allSatisfy(text.contains)
            }
            .sorted { filter == .deleted ? ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) : $0.updated > $1.updated }
    }

    /// A short look at a tab: its text after the title line, on one line.
    static func preview(_ text: String, limit: Int = 140) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        let body = lines.dropFirst().joined(separator: "  ·  ")
        return body.count > limit ? String(body.prefix(limit - 1)) + "…" : body
    }
}

private let relative: RelativeDateTimeFormatter = {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .short
    return f
}()

private func ago(_ date: Date) -> String {
    Date().timeIntervalSince(date) < 60 ? "just now" : relative.localizedString(for: date, relativeTo: Date())
}

struct NotesManagerView: View {
    @ObservedObject var model: NotesLibraryModel
    let actions: NotesActions

    @State private var query = ""
    @State private var filter: NotesFilter = .all
    @State private var selection: UUID?
    @FocusState private var searchFocused: Bool

    private var shown: [Note] { NotesSearch.filter(model.notes, query: query, filter: filter) }
    private var selected: Note? { selection.flatMap { id in model.notes.first { $0.id == id } } }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 290)
                .background(Color.primary.opacity(0.035))
            Divider()
            Group {
                if let note = selected {
                    NoteDetailView(note: note, actions: actions)
                        .id(note.id)
                } else {
                    emptyDetail
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 420)
        .onAppear {
            searchFocused = true
            if selection == nil { selection = shown.first?.id }
        }
        .onChange(of: filter) { _, _ in selection = shown.first?.id }
        .onChange(of: query) { _, _ in
            if let selection, shown.contains(where: { $0.id == selection }) { return }
            selection = shown.first?.id
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search notes", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onSubmit { if let first = shown.first { actions.open(first.id, nil) } }
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
                Picker("Show", selection: $filter) {
                    ForEach(NotesFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(12)

            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { note in
                            NoteRowView(note: note, selected: note.id == selection)
                                .id(note.id)
                                .onTapGesture(count: 2) { primary(note) }
                                .simultaneousGesture(TapGesture().onEnded { selection = note.id })
                                .contextMenu { rowMenu(note) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onChange(of: selection) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.15)) { scroller.scrollTo(id) } }
                }
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if shown.isEmpty {
                    Text(query.isEmpty ? emptyText : "No notes match “\(query)”")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }

            Divider()
            HStack {
                if filter == .deleted {
                    Button("Empty…") { actions.emptyTrash() }
                        .disabled(shown.isEmpty)
                    Spacer()
                    Text("Kept for 30 days").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button { actions.newNote() } label: { Label("New Note", systemImage: "plus") }
                    Spacer()
                    Text("\(shown.count) \(shown.count == 1 ? "note" : "notes")").font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var emptyText: String {
        switch filter {
        case .all: return "No notes yet"
        case .open: return "No open notes"
        case .closed: return "No closed notes.\nClosing a note (×) keeps it here."
        case .deleted: return "Nothing in Recently Deleted"
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 8) {
            Image(systemName: "note.text").font(.system(size: 34)).foregroundStyle(.tertiary)
            Text("Pick a note to see its tabs").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func rowMenu(_ note: Note) -> some View {
        if note.deletedAt == nil {
            Button(note.isOpen ? "Show" : "Open") { actions.open(note.id, nil) }
            if note.isOpen { Button("Close") { actions.close(note.id) } }
            Menu("Colour") {
                ForEach(NoteColor.allCases, id: \.self) { color in
                    Button(color.name) { actions.setColor(note.id, color) }
                }
            }
            Divider()
            Button("Delete") { actions.delete(note.id) }
        } else {
            Button("Restore") { actions.restore(note.id) }
            Button("Delete Forever…") { actions.deleteForever(note.id) }
        }
    }

    /// Double-click or Return: open the note, or bring it back from Recently Deleted.
    private func primary(_ note: Note) {
        if note.deletedAt == nil { actions.open(note.id, nil) } else { actions.restore(note.id) }
    }

    private func move(_ step: Int) {
        let list = shown
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == selection } ?? -1
        selection = list[min(max(i + step, 0), list.count - 1)].id
    }
}

private struct NoteRowView: View {
    let note: Note
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(Color(nsColor: note.color.swatch))
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let icon = stateIcon {
                Image(systemName: icon.0)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(icon.1)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(hovering ? 0.05 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var subtitle: String {
        var parts: [String] = []
        if note.pages.count > 1 { parts.append("\(note.pages.count) tabs") }
        if let deleted = note.deletedAt {
            parts.append("deleted \(ago(deleted))")
        } else {
            parts.append(ago(note.updated))
        }
        return parts.joined(separator: " · ")
    }

    private var stateIcon: (String, String)? {
        if note.deletedAt != nil { return ("trash", "In Recently Deleted") }
        if !note.isOpen { return ("moon.zzz", "Closed") }
        if note.dock != nil { return ("sidebar.right", "Docked to the screen edge") }
        return nil
    }
}

private struct NoteDetailView: View {
    let note: Note
    let actions: NotesActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(Color(nsColor: note.color.swatch))
                        .frame(width: 14, height: 14)
                    Text(note.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                }
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if note.deletedAt == nil {
                        Button(note.isOpen ? "Show" : "Open") { actions.open(note.id, nil) }
                            .keyboardShortcut(.defaultAction)
                        if note.isOpen { Button("Close") { actions.close(note.id) } }
                        Button("Delete", role: .destructive) { actions.delete(note.id) }
                        Spacer()
                        colours
                    } else {
                        Button("Restore") { actions.restore(note.id) }
                            .keyboardShortcut(.defaultAction)
                        Button("Delete Forever…", role: .destructive) { actions.deleteForever(note.id) }
                        Spacer()
                    }
                }
                .controlSize(.regular)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.pages.count == 1 ? "1 tab" : "\(note.pages.count) tabs")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 2)
                    ForEach(Array(note.pages.enumerated()), id: \.element.id) { index, page in
                        TabCardView(page: page, index: index, isCurrent: index == note.current, color: note.color,
                                    canOpen: note.deletedAt == nil) {
                            actions.open(note.id, index)
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    private var colours: some View {
        HStack(spacing: 5) {
            ForEach(NoteColor.allCases, id: \.self) { color in
                Button { actions.setColor(note.id, color) } label: {
                    Circle()
                        .fill(Color(nsColor: color.swatch))
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.primary.opacity(note.color == color ? 0.65 : 0), lineWidth: 1.5).padding(-3))
                }
                .buttonStyle(.plain)
                .help(color.name)
            }
        }
    }

    private var status: String {
        var parts: [String] = []
        if let deleted = note.deletedAt {
            parts.append("In Recently Deleted since \(deleted.formatted(date: .abbreviated, time: .omitted))")
        } else if !note.isOpen {
            parts.append("Closed")
        } else if let edge = note.dock {
            parts.append("Docked to the \(edge.rawValue) edge")
        } else {
            parts.append(note.collapsed ? "Open, folded" : "Open")
        }
        parts.append("edited \(ago(note.updated))")
        parts.append("created \(note.created.formatted(date: .abbreviated, time: .omitted))")
        return parts.joined(separator: " · ")
    }
}

private struct TabCardView: View {
    let page: NotePage
    let index: Int
    let isCurrent: Bool
    let color: NoteColor
    let canOpen: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(page.title).fontWeight(.semibold).lineLimit(1)
                        if isCurrent {
                            Text("showing").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                    }
                    let preview = NotesSearch.preview(page.text)
                    Text(preview.isEmpty ? "Nothing else written" : preview)
                        .font(.callout)
                        .foregroundStyle(preview.isEmpty ? .tertiary : .secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if canOpen && hovering {
                    Text("Open").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: color.fill).opacity(hovering && canOpen ? 1 : 0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.primary.opacity(isCurrent ? 0.18 : 0.06), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
        .onHover { hovering = $0 }
        .help(canOpen ? "Open the note at this tab" : "")
    }
}
