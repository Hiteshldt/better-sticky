# Better Sticky

Simple sticky notes for Mac that stay on top, even over full-screen apps.
Put a note anywhere, or tuck it into the side of the screen, and it stays there, restarts included.

[![Support on Ko-fi](https://img.shields.io/badge/♥%20Support-Ko--fi-ff5e5b?logo=ko-fi&logoColor=white)](https://ko-fi.com/hiteshgupta)

Free and open source. Native Swift, about 1.6 MB, no account, no tracking, nothing leaves your Mac.

## What it does

- **Always on top.** Notes float above every window and every desktop, full-screen apps too. Use the pin to turn this off for one note.
- **Docks to the side.** Drag a note against the left or right edge of the screen and it becomes a slim tab. A faint tab shows where it will land before you let go. For a big note, grab the coloured dot at the top left: the note shrinks to its tab while you carry it, and opens back up if you drop it anywhere else. Hover over the tab (or click it, your choice) and the note slides out. Move away and it slides back. Drag the tab up and down the edge, or pull it out to free the note.
- **Stays where you put it.** Position, size, colour, folded and docked state all come back after quitting or restarting the Mac. "Open at login" is on by default.
- **Tabs.** Keep several pages in one note. Press ⌘T or click **+** in the top bar. Drag tabs to reorder them, right-click a tab to move it to its own note or into another note. Middle-click or ⌘W closes a tab, and ⇧⌘T brings it back.
- **Lots of notes.** Make as many as you like. Open any of them from the **+** menu on a note or from the menu bar.
- **Fold.** Double-click the top bar to fold a note down to its title.
- **Text formatting.** Select some text and a small bar appears above it: make it smaller or bigger, bold, italic, underlined or crossed out, or give it a colour. You can turn the bar off in Settings and use the shortcuts instead.
- **Checklists and lists.** Type `[] ` for a checklist (click the box to tick it), `- ` for bullets, `1. ` for numbered lists, and `#` for headings. The first line is the title, and links can be clicked.
- **Colours.** Yellow, orange, pink, purple, blue, green and grey, in light and dark mode.
- **Hide from screen sharing.** You can keep a single note out of screenshots and shared screens.
- **Arrange.** Stack or tile every note from the menu bar.
- **Recently Deleted.** Deleted notes, and closed tabs that had writing in them, stay there for 30 days.
- **Menu bar only.** There's no Dock icon, and every note is listed in the menu bar menu, including closed ones.

## Backups

- **Every day:** a copy of all notes is saved to `~/Library/Application Support/Better Sticky/Backups`. The last 30 days are kept, and you can change that.
- **Cloud copy:** each backup can also go to iCloud Drive, Google Drive, OneDrive, Dropbox, or any folder you pick.
- **Restore:** pick any backup in **Settings › Backups**. Your current notes are saved first, so you can always switch back.
- **Export:** save all your notes as Markdown files, one file per note. Bold, italic and crossed-out text carry over.
- **Damaged files:** if the notes file is ever damaged, it is set aside, never overwritten, and the last good copy loads instead.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⇧⌘N | New note, from any app (can be changed in Settings) |
| ⇧⌘H | Show or hide all notes, from any app (can be changed in Settings) |
| ⌘T | New tab in this note |
| ⌘W | Close the tab (or the note, if it has only one tab) |
| ⇧⌘T | Reopen the last closed tab |
| ⌘1 … ⌘9 | Go to a tab (⌘9 is the last one) |
| ⌃Tab, ⇧⌘], ⌥⌘→ | Next tab |
| ⌃⇧Tab, ⇧⌘[, ⌥⌘← | Previous tab |
| ⌘N | New note |
| ⌘L | Turn the selected lines into a checklist |
| ⌘B, ⌘I, ⌘U | Bold, italic, underline |
| ⇧⌘X | Strikethrough |
| ⌘+ / ⌘− | Make the selected text bigger or smaller |
| ⇧⌘W | Close the note (reopen it from the menu bar) |
| Esc | Tuck a note that slid out of the edge back in |
| Double-click top bar | Fold or unfold |

## Install

[Download the latest release](https://github.com/Hiteshldt/better-sticky/releases/latest), unzip it, and move **Better Sticky** to Applications.
The app isn't notarized yet, so the first time macOS may say it can't check it. Open **System Settings › Privacy & Security** and click **Open Anyway** (you only need to do this once).

Or build it yourself (macOS 14 or later, Xcode command line tools):

```bash
zsh scripts/build-app.sh --install
```

This builds `Better Sticky.app`, copies it to `/Applications` and opens it. Without `--install`, it makes the release zip in `dist/`.

Run the tests with `swift test`.

## Support

If Better Sticky helps you, you can [buy me a coffee](https://ko-fi.com/hiteshgupta). Every feature stays free.

## License

MIT
