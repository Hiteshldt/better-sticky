<div align="center">

<img src="docs/images/icon.png" width="112" alt="Better Sticky icon">

# Better Sticky

**Free sticky notes for Mac that stay on top of everything, and tuck into the edge of your screen.**

An open-source alternative to Apple's Stickies, with checklists, tabs, formatting and daily backups.

Free and open source · No account · Nothing leaves your Mac · macOS 14+ · Apple silicon and Intel

<a href="https://github.com/Hiteshldt/better-sticky/releases/latest/download/Better-Sticky.zip"><img src="https://img.shields.io/badge/Download_for_Mac-free-1f2328?style=for-the-badge&logo=apple&logoColor=white" alt="Download for Mac" height="42"></a>

[![Latest release](https://img.shields.io/github/v/release/Hiteshldt/better-sticky?label=latest&color=f5c542)](https://github.com/Hiteshldt/better-sticky/releases/latest)
[![MIT licence](https://img.shields.io/badge/licence-MIT-9ece6a)](LICENSE)
[![Support on Ko-fi](https://img.shields.io/badge/♥_Support-Ko--fi-ff5e5b?logo=ko-fi&logoColor=white)](https://ko-fi.com/hiteshgupta)

<a href="https://macnative.io/apps/better-sticky?utm_source=macnative-badge&utm_medium=referral" target="_blank" rel="noopener"><img src="https://macnative.io/badge?kind=listed&theme=dark&slug=better-sticky&small=1&rounded=1" alt="Listed on MacNative" width="168" height="44" /></a>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.jpg">
  <img src="docs/images/hero.jpg" alt="Better Sticky notes floating over an app, with tabs, a formatting bar, and notes docked to the right edge of the screen" width="100%">
</picture>

</div>

## Why

Notes for the thing you're doing right now belong next to it, not in another app you have to switch to.
Better Sticky keeps them on top of every window, even full-screen ones. When you need the space back, a note tucks into the side of the screen as a slim tab and slides out when you hover over it.

It is a small native app (about 4 MB), with no account, no sync server and no tracking. Your notes are a JSON file on your Mac, backed up every day.

## What it does

### Tuck notes into the screen edge

<img src="docs/images/dock.gif" alt="A note dragged to the right edge shrinks into a slim tab, then slides out on hover" width="640">

Drag a note against the left or right edge and it becomes a slim tab. Hover over the tab (or click it, your choice in Settings) and the note slides out. Move away and it slides straight back.
A faint tab shows where the note will land before you let go. For a big note, grab the coloured dot at its top left: the note shrinks to its tab while you carry it.

### Tabs inside one note

<img src="docs/images/tabs.jpg" alt="A yellow note with three tabs: Launch day, Ideas and Groceries" width="420">

Keep several pages in one note. Press ⌘T or click **+**. Drag tabs to reorder them, middle-click or ⌘W to close one, ⇧⌘T to bring it back. Right-click a tab to move it to its own note or into another one.

### Format what matters

<img src="docs/images/format.jpg" alt="A formatting bar above selected text, with size, bold, italic, underline, strikethrough and colour buttons" width="460">

Select some text and a small bar appears: smaller or bigger, **bold**, *italic*, underline, ~~strikethrough~~, and seven colours. Or use ⌘B, ⌘I, ⌘U, ⇧⌘X, ⌘+ and ⌘−.

### Every note in one place

<img src="docs/images/all-notes.jpg" alt="The All Notes window: a searchable list of notes on the left and the selected note's tabs on the right" width="100%">

**All Notes** (⌘O, or from the menu bar) lists every note: open, closed, docked and recently deleted. Search across every tab, open a note straight at the tab you want, change colours, close, delete or restore.

### And the small things

- **Always on top**, over full-screen apps and on every desktop. Use the pin to turn it off for one note.
- **Stays where you put it.** Position, size, colour, folded and docked state all come back after a restart. "Open at login" is on by default.
- **Checklists and lists.** Type `[] ` for a checklist (click the box to tick it), `- ` for bullets, `1. ` for numbered lists, `#` for headings. Links are clickable.
- **Fold** a note down to its title with a double-click on its top bar.
- **Seven colours** that look right in light and dark mode.
- **Hide a note from screen sharing** and screenshots.
- **Arrange** every note into a stack or a grid from the menu bar.
- **Recently Deleted** keeps deleted notes, and closed tabs that had writing in them, for 30 days.
- **Menu bar only**, so there is no Dock icon.

## Install

1. [**Download Better-Sticky.zip**](https://github.com/Hiteshldt/better-sticky/releases/latest/download/Better-Sticky.zip) and open it.
2. Drag **Better Sticky** into your **Applications** folder.
3. Open it. The first time, macOS says it can't check the app for malicious software, because Better Sticky isn't notarized by Apple (that needs a paid developer account). Close that message, then open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

<details>
<summary>Prefer the Terminal?</summary>

After moving the app to Applications, this removes the download flag so it opens normally:

```bash
xattr -dr com.apple.quarantine "/Applications/Better Sticky.app"
```
</details>

**Updating:** download the new zip and replace the app in Applications. Your notes stay where they are.
**Uninstalling:** quit it from the menu bar and delete the app. Your notes are in `~/Library/Application Support/Better Sticky` if you want to remove them too.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⇧⌘N | New note, from any app (change it in Settings) |
| ⇧⌘H | Show or hide all notes, from any app (change it in Settings) |
| ⌘O | All Notes: find, open and manage every note |
| ⌘N | New note |
| ⌘T | New tab |
| ⌘W | Close the tab (or the note, if it has one tab) |
| ⇧⌘T | Reopen the last closed tab |
| ⌘1 … ⌘9 | Go to a tab (⌘9 is the last one) |
| ⌃Tab, ⇧⌘], ⌥⌘→ | Next tab |
| ⌃⇧Tab, ⇧⌘[, ⌥⌘← | Previous tab |
| ⌘B, ⌘I, ⌘U, ⇧⌘X | Bold, italic, underline, strikethrough |
| ⌘+ / ⌘− | Selected text bigger or smaller |
| ⌘L | Turn the selected lines into a checklist |
| ⇧⌘W | Close the note (reopen it from All Notes or the menu bar) |
| Esc | Tuck a note that slid out of the edge back in |
| Double-click the top bar | Fold or unfold |

## Your notes are safe

- **Saved as you type**, to `~/Library/Application Support/Better Sticky/notes.json`.
- **Daily backups** in the same folder, kept for 30 days (you can change that).
- **Cloud copy:** each backup can also go to iCloud Drive, Google Drive, OneDrive, Dropbox or any folder you pick.
- **Restore** any backup from **Settings › Backups**. Your current notes are saved first, so you can switch back.
- **Export** everything as Markdown, one file per note. Bold, italic and strikethrough carry over.
- **Damaged file?** It is set aside, never overwritten, and the last good copy loads instead.

## Questions

**Is it really free?** Yes, every feature, with no account and no ads. If it helps you, you can [buy me a coffee](https://ko-fi.com/hiteshgupta).

**Does it sync between Macs?** Not live. Point the daily backup at iCloud Drive or another cloud folder, and restore it on the other Mac.

**Does it work on Intel Macs?** Yes. The app is universal, and needs macOS 14 Sonoma or later.

**Why does macOS warn me the first time?** Apps that aren't notarized by Apple get that warning. The code is all here, and you can build it yourself (below).

## Build it yourself

Needs macOS 14 or later and the Xcode command line tools.

```bash
git clone https://github.com/Hiteshldt/better-sticky.git
cd better-sticky
zsh scripts/build-app.sh --install
```

This builds `Better Sticky.app`, copies it to `/Applications` and opens it. Without `--install`, it makes the release zip in `dist/`.
Run the tests with `swift test`. The screenshots and the demo video are rendered from the app's real views by `BS_MARKETING_OUT=./out swift test --filter MarketingRender`.

## Support

Bug reports and ideas are welcome in [Issues](https://github.com/Hiteshldt/better-sticky/issues).
If Better Sticky makes your day a little easier, you can [support it on Ko-fi](https://ko-fi.com/hiteshgupta). Every feature stays free.

## Licence

[MIT](LICENSE)
