import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var backups: BackupManager
    let app: AppController

    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            BackupsTab(backups: backups, app: app).tabItem { Label("Backups", systemImage: "clock.arrow.circlepath") }
            AboutTab(app: app).tabItem { Label("About", systemImage: "heart") }
        }
        .frame(width: 500, height: 470)
    }
}

private struct GeneralTab: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        LoginItem.set(on)
                        UserDefaults.standard.set(true, forKey: "loginItemDecided")
                        launchAtLogin = LoginItem.isEnabled || LoginItem.needsApproval
                    }
                if LoginItem.needsApproval {
                    Text("Allow Better Sticky in System Settings › General › Login Items.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Notes") {
                LabeledContent("Opacity") {
                    Slider(value: $prefs.opacity, in: 0.4...1)
                    Text("\(Int(prefs.opacity * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                LabeledContent("Text size") {
                    Slider(value: $prefs.fontSize, in: 11...22, step: 1)
                    Text("\(Int(prefs.fontSize)) pt").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                LabeledContent("New note colour") {
                    HStack(spacing: 8) {
                        ForEach(NoteColor.allCases, id: \.self) { color in
                            Button { prefs.defaultColor = color } label: {
                                Circle().fill(Color(nsColor: color.swatch))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(Color.primary.opacity(prefs.defaultColor == color ? 0.7 : 0), lineWidth: 2).padding(-3))
                            }
                            .buttonStyle(.plain)
                            .help(color.name)
                        }
                    }
                }
                Picker("Docked notes open on", selection: $prefs.revealOnHover) {
                    Text("Hover").tag(true)
                    Text("Click").tag(false)
                }
                Toggle("Show text formatting when selecting text", isOn: $prefs.showFormatBar)
            }
            Section("Shortcuts (work in every app)") {
                LabeledContent("New note") { ShortcutRecorder(shortcut: $prefs.newNoteShortcut) }
                LabeledContent("Show or hide all notes") { ShortcutRecorder(shortcut: $prefs.toggleShortcut) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct BackupsTab: View {
    @ObservedObject var backups: BackupManager
    @ObservedObject private var prefs = Prefs.shared
    let app: AppController
    @State private var clouds = CloudFolders.detect()

    var body: some View {
        Form {
            Section {
                Text("Every day, Better Sticky saves a copy of all your notes. A restore always saves your current notes first.")
                    .font(.callout).foregroundStyle(.secondary)
                Stepper("Keep the last \(prefs.keepBackups) days", value: $prefs.keepBackups, in: 7...365, step: 7)
                LabeledContent("Saved on this Mac") {
                    Button("Show in Finder") { app.revealBackups() }
                }
                Picker("Also copy to", selection: $backups.extraFolderPath) {
                    Text("Nowhere else").tag(String?.none)
                    ForEach(clouds) { Text($0.name).tag(Optional($0.path)) }
                    if let path = backups.extraFolderPath, !clouds.contains(where: { $0.path == path }) {
                        Text((path as NSString).abbreviatingWithTildeInPath).tag(Optional(path))
                    }
                }
                HStack {
                    Spacer()
                    Button("Choose Folder…") { chooseFolder() }
                }
            }
            Section {
                HStack {
                    Button("Back Up Now") { backups.backupNow() }
                    Button("Restore from File…") { app.restoreFromFile() }
                    Spacer()
                    Button("Export as Markdown…") { app.exportAllMarkdown() }
                }
                if let last = backups.lastBackup {
                    Text("Last backup \(last.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                }
                if let error = backups.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Backups") {
                if backups.files.isEmpty {
                    Text("No backups yet").foregroundStyle(.secondary)
                }
                ForEach(backups.files.prefix(40)) { file in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.date.formatted(date: .abbreviated, time: .shortened))
                            Text("\(file.noteCount) notes · \(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))\(file.isSnapshot ? " · before a restore" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") { app.restore(from: file.url) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { clouds = CloudFolders.detect(); backups.refresh() }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url { backups.extraFolderPath = url.path }
    }
}

private struct AboutTab: View {
    let app: AppController

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 84, height: 84)
            Text("Better Sticky").font(.title2.bold())
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .font(.caption).foregroundStyle(.secondary)
            Text("Simple sticky notes that stay on top.\nFree and open source. No account, no tracking.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { app.openKofi() } label: {
                Label("Support on Ko-fi", systemImage: "heart.fill")
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 1.0, green: 0.37, blue: 0.36))
            Text("Every feature stays free.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// Click, then type a shortcut. Esc cancels.
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(recording ? "Type a shortcut…" : (shortcut?.display ?? "None")) { toggle() }
                .frame(minWidth: 110)
            if shortcut != nil && !recording {
                Button { shortcut = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Turn off this shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func toggle() {
        if recording { stop(); return }
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            if let new = Shortcut(event: event) {
                shortcut = new
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKeyCenter.shared.resume()
    }
}
