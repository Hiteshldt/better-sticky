import AppKit

/// The note's editor: plain text with light live styling. A title line, # headings,
/// clickable ☐ / ☑ checklists, • bullets and numbered lists that continue on Return, and links.
final class NoteTextView: NSTextView {
    var fontSize: CGFloat = 14 {
        didSet { if oldValue != fontSize { restyle() } }
    }

    var placeholder = "Write something…"
    private var formatting = false
    private var typedSpace = false
    private var showedPlaceholder = true
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func makeScrollable() -> (NSScrollView, NoteTextView) {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 260, height: 200))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false

        let size = scroll.contentSize
        let textView = NoteTextView(frame: NSRect(origin: .zero, size: size))
        textView.minSize = NSSize(width: 0, height: size.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 4
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.insertionPointColor = .labelColor
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textColor = .labelColor
        scroll.documentView = textView
        return (scroll, textView)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        showedPlaceholder = string.isEmpty
        guard string.isEmpty else { return }
        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 0
        (placeholder as NSString).draw(at: NSPoint(x: origin.x + padding, y: origin.y), withAttributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.tertiaryLabelColor
        ])
    }

    // MARK: Editing

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        typedSpace = replacementString == " "
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func didChangeText() {
        if !formatting {
            formatting = true
            if typedSpace { applyTypedShortcut() }
            typedSpace = false
            restyle()
            formatting = false
        }
        if string.isEmpty != showedPlaceholder { needsDisplay = true }
        super.didChangeText()
    }

    /// "[] " at the start of a line becomes ☐, "- " becomes •, and so on.
    private func applyTypedShortcut() {
        let sel = selectedRange()
        guard sel.length == 0 else { return }
        let ns = string as NSString
        let lineStart = ns.lineRange(for: NSRange(location: sel.location, length: 0)).location
        let typed = ns.substring(with: NSRange(location: lineStart, length: sel.location - lineStart))
        for (from, to) in NoteText.shortcuts where typed == from {
            insertText(to, replacementRange: NSRange(location: lineStart, length: (from as NSString).length))
            return
        }
    }

    override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: sel.location - line.location))
        guard let prefix = NoteText.listPrefix(of: before) else {
            super.insertNewline(sender)
            return
        }
        var lineEnd = 0
        ns.getLineStart(nil, end: nil, contentsEnd: &lineEnd, for: line)
        let afterCursor = ns.substring(with: NSRange(location: sel.location, length: max(0, lineEnd - sel.location)))
        if before == prefix, afterCursor.trimmingCharacters(in: .whitespaces).isEmpty, sel.length == 0 {
            // Return on an empty item ends the list.
            insertText("", replacementRange: NSRange(location: line.location, length: (prefix as NSString).length))
            return
        }
        insertText("\n" + NoteText.nextPrefix(after: prefix), replacementRange: sel)
    }

    override func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            super.paste(sender)
            return
        }
        insertText(NoteText.fromMarkdown(text), replacementRange: selectedRange())
    }

    // MARK: Checklists

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = checkboxIndex(at: point) {
            toggleCheckbox(at: index)
            return
        }
        super.mouseDown(with: event)
    }

    private func checkboxIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: p, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        let ns = string as NSString
        guard index < ns.length else { return nil }
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard rect.insetBy(dx: -4, dy: -3).contains(p) else { return nil }
        let char = ns.substring(with: NSRange(location: index, length: 1))
        guard char == "☐" || char == "☑" else { return nil }
        guard ns.lineRange(for: NSRange(location: index, length: 0)).location == index else { return nil }
        return index
    }

    private func toggleCheckbox(at index: Int) {
        let ns = string as NSString
        let current = ns.substring(with: NSRange(location: index, length: 1))
        let keep = selectedRanges
        insertText(current == "☐" ? "☑" : "☐", replacementRange: NSRange(location: index, length: 1))
        selectedRanges = keep
    }

    /// Turns the selected lines into a checklist, or back into plain lines if they already are one.
    func toggleChecklist() {
        let ns = string as NSString
        let range = ns.lineRange(for: selectedRange())
        var lines = ns.substring(with: range).components(separatedBy: "\n")
        let trailingNewline = lines.last == ""
        if trailingNewline { lines.removeLast() }
        let content = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allChecklist = !content.isEmpty && content.allSatisfy { $0.hasPrefix(NoteText.box) || $0.hasPrefix(NoteText.done) }
        let changed = lines.map { line -> String in
            if allChecklist {
                return (line.hasPrefix(NoteText.box) || line.hasPrefix(NoteText.done)) ? String(line.dropFirst(2)) : line
            }
            if line.hasPrefix(NoteText.box) || line.hasPrefix(NoteText.done) { return line }
            let body = line.hasPrefix(NoteText.bullet) ? String(line.dropFirst(2)) : line
            return NoteText.box + body
        }
        insertText(changed.joined(separator: "\n") + (trailingNewline ? "\n" : ""), replacementRange: range)
    }

    // MARK: Styling

    func restyle() {
        guard let storage = textStorage else { return }
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.paragraphSpacing = 3
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let size = fontSize
        storage.beginEditing()
        storage.setAttributes(base, range: full)
        var seenTitle = false
        ns.enumerateSubstrings(in: full, options: [.byLines]) { sub, range, _, _ in
            guard let line = sub else { return }
            let isBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if line.hasPrefix("### ") {
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 1, weight: .semibold), range: range)
            } else if line.hasPrefix("## ") {
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 3, weight: .bold), range: range)
            } else if line.hasPrefix("# ") {
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 6, weight: .bold), range: range)
            } else if !seenTitle, !isBlank, NoteText.listPrefix(of: line) == nil {
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 1, weight: .semibold), range: range)
            }
            if line.hasPrefix("#") {
                let marks = line.prefix(while: { $0 == "#" }).count
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: NSRange(location: range.location, length: marks))
            }
            if line.hasPrefix(NoteText.box) || line.hasPrefix(NoteText.done) {
                let box = NSRange(location: range.location, length: 1)
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 3), range: box)
                if line.hasPrefix(NoteText.done) {
                    storage.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: box)
                    let rest = NSRange(location: range.location + 2, length: max(0, range.length - 2))
                    storage.addAttributes([
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                        .foregroundColor: NSColor.secondaryLabelColor
                    ], range: rest)
                } else {
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: box)
                }
            } else if line.hasPrefix(NoteText.bullet) {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: range.location, length: 1))
            }
            if !isBlank { seenTitle = true }
        }
        if let detector = Self.linkDetector {
            for match in detector.matches(in: storage.string, range: full) {
                if let url = match.url { storage.addAttribute(.link, value: url, range: match.range) }
            }
        }
        storage.endEditing()
        typingAttributes = base
    }
}
