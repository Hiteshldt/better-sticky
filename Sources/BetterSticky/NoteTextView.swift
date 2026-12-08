import AppKit

extension NSAttributedString.Key {
    // Formatting picked by hand. The editor turns these into fonts and colours each time it restyles.
    static let noteBold = NSAttributedString.Key("betterSticky.bold")
    static let noteItalic = NSAttributedString.Key("betterSticky.italic")
    static let noteUnderline = NSAttributedString.Key("betterSticky.underline")
    static let noteStrike = NSAttributedString.Key("betterSticky.strike")
    static let noteColor = NSAttributedString.Key("betterSticky.color")
    static let noteSize = NSAttributedString.Key("betterSticky.size")
    static let noteStyleKeys: [NSAttributedString.Key] = [.noteBold, .noteItalic, .noteUnderline, .noteStrike, .noteColor, .noteSize]
}

extension TextStyle {
    init(_ attributes: [NSAttributedString.Key: Any]) {
        bold = attributes[.noteBold] != nil
        italic = attributes[.noteItalic] != nil
        underline = attributes[.noteUnderline] != nil
        strike = attributes[.noteStrike] != nil
        color = (attributes[.noteColor] as? String).flatMap(TextColor.init(rawValue:))
        size = (attributes[.noteSize] as? Int) ?? 0
    }

    var attributes: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [:]
        if bold { a[.noteBold] = true }
        if italic { a[.noteItalic] = true }
        if underline { a[.noteUnderline] = true }
        if strike { a[.noteStrike] = true }
        if let color { a[.noteColor] = color.rawValue }
        if size != 0 { a[.noteSize] = size }
        return a
    }

    static func scale(_ size: Int) -> CGFloat {
        switch size {
        case ..<0: return 0.82
        case 1: return 1.25
        case 2: return 1.6
        case 3...: return 2.1
        default: return 1
        }
    }
}

extension TextColor {
    var nsColor: NSColor {
        switch self {
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .gray: return .systemGray
        }
    }
}

/// The note's editor: plain text with light live styling. A title line, # headings,
/// clickable ☐ / ☑ checklists, • bullets and numbered lists that continue on Return, and links.
final class NoteTextView: NSTextView {
    var fontSize: CGFloat = 14 {
        didSet { if oldValue != fontSize { restyle() } }
    }

    var placeholder = "Write something…"
    /// Called after a click or drag in the text ends, so the format bar can appear once a selection is made.
    var onMouseUp: (() -> Void)?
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
        onMouseUp?()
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

    // MARK: Formatting picked by hand

    // The editor is plain text to AppKit, so it doesn't pick up formatting from the text around the cursor.
    // Do it here: typing carries on with the formatting of the character before the cursor.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting, let storage = textStorage, ranges.count == 1, let sel = ranges.first?.rangeValue, sel.length == 0 else { return }
        let style = sel.location > 0 && sel.location <= storage.length
            ? TextStyle(storage.attributes(at: sel.location - 1, effectiveRange: nil))
            : TextStyle()
        var typing = typingAttributes
        NSAttributedString.Key.noteStyleKeys.forEach { typing[$0] = nil }
        typing.merge(style.attributes) { $1 }
        typingAttributes = typing
    }

    /// The formatting runs of the text, to save with the tab.
    var styleRuns: [StyleRun] {
        guard let storage = textStorage else { return [] }
        var runs: [StyleRun] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            let style = TextStyle(attributes)
            guard !style.isPlain else { return }
            if let last = runs.last, last.style == style, last.at + last.len == range.location {
                runs[runs.count - 1].len += range.length
            } else {
                runs.append(StyleRun(at: range.location, len: range.length, style: style))
            }
        }
        return runs
    }

    /// Puts saved formatting back on freshly loaded text.
    func apply(_ runs: [StyleRun]) {
        guard let storage = textStorage else { return }
        let n = storage.length
        storage.beginEditing()
        // New text takes on the attributes of what it replaced: start clean.
        NSAttributedString.Key.noteStyleKeys.forEach { storage.removeAttribute($0, range: NSRange(location: 0, length: n)) }
        for run in runs where run.at < n {
            let range = NSRange(location: run.at, length: min(run.len, n - run.at))
            storage.addAttributes(run.style.attributes, range: range)
        }
        storage.endEditing()
        restyle()
    }

    enum Toggle { case bold, italic, underline, strike }

    /// What the selection has in common (or what typing will use, with nothing selected).
    var selectionStyle: TextStyle {
        let sel = selectedRange()
        guard sel.length > 0, let storage = textStorage else { return TextStyle(typingAttributes) }
        var all: TextStyle?
        var bold = true, italic = true, underline = true, strike = true
        var color: TextColor?? = nil
        storage.enumerateAttributes(in: sel) { attributes, _, _ in
            let s = TextStyle(attributes)
            if all == nil { all = s }
            bold = bold && s.bold
            italic = italic && s.italic
            underline = underline && s.underline
            strike = strike && s.strike
            if color == nil { color = .some(s.color) } else if color! != s.color { color = .some(nil) }
        }
        return TextStyle(bold: bold, italic: italic, underline: underline, strike: strike, color: color ?? nil, size: all?.size ?? 0)
    }

    func toggle(_ which: Toggle) {
        let current = selectionStyle
        let on: Bool
        switch which {
        case .bold: on = !current.bold
        case .italic: on = !current.italic
        case .underline: on = !current.underline
        case .strike: on = !current.strike
        }
        changeStyle { style in
            switch which {
            case .bold: style.bold = on
            case .italic: style.italic = on
            case .underline: style.underline = on
            case .strike: style.strike = on
            }
        }
    }

    func setTextColor(_ color: TextColor?) {
        changeStyle { $0.color = color }
    }

    /// Makes the selected text a step bigger (1) or smaller (-1).
    func stepSize(_ step: Int) {
        let size = min(max(selectionStyle.size + step, TextStyle.sizes.lowerBound), TextStyle.sizes.upperBound)
        changeStyle { $0.size = size }
    }

    /// Changes the selected text's formatting as one undoable step. With nothing selected, it changes what you type next.
    private func changeStyle(_ change: (inout TextStyle) -> Void) {
        let sel = selectedRange()
        guard let storage = textStorage else { return }
        guard sel.length > 0 else {
            var style = TextStyle(typingAttributes)
            change(&style)
            var typing = typingAttributes
            NSAttributedString.Key.noteStyleKeys.forEach { typing[$0] = nil }
            typing.merge(style.attributes) { $1 }
            typingAttributes = typing
            return
        }
        guard shouldChangeText(in: sel, replacementString: nil) else { return }
        var pieces: [(NSRange, TextStyle)] = []
        storage.enumerateAttributes(in: sel) { attributes, range, _ in
            var style = TextStyle(attributes)
            change(&style)
            pieces.append((range, style))
        }
        storage.beginEditing()
        for (range, style) in pieces {
            NSAttributedString.Key.noteStyleKeys.forEach { storage.removeAttribute($0, range: range) }
            storage.addAttributes(style.attributes, range: range)
        }
        storage.endEditing()
        didChangeText()
        setSelectedRange(sel)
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
        // Start from plain text again, but keep the formatting picked by hand.
        for key: NSAttributedString.Key in [.strikethroughStyle, .underlineStyle, .link, .backgroundColor] {
            storage.removeAttribute(key, range: full)
        }
        storage.addAttributes(base, range: full)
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
        applyPickedStyles(storage, full: full)
        storage.endEditing()
        // Typing carries on with the formatting it was using.
        var typing = base
        for key in NSAttributedString.Key.noteStyleKeys { typing[key] = typingAttributes[key] }
        typingAttributes = typing
    }

    /// Turns hand-picked formatting into fonts, colours and lines, on top of the note's own styling.
    private func applyPickedStyles(_ storage: NSTextStorage, full: NSRange) {
        var pieces: [(NSRange, TextStyle, NSFont)] = []
        storage.enumerateAttributes(in: full) { attributes, range, _ in
            let style = TextStyle(attributes)
            guard !style.isPlain else { return }
            pieces.append((range, style, attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: fontSize)))
        }
        for (range, style, base) in pieces {
            var font = base
            if style.size != 0 {
                font = NSFont(descriptor: font.fontDescriptor, size: (font.pointSize * TextStyle.scale(style.size)).rounded()) ?? font
            }
            var traits = font.fontDescriptor.symbolicTraits
            if style.bold { traits.insert(.bold) }
            if style.italic { traits.insert(.italic) }
            if traits != font.fontDescriptor.symbolicTraits {
                font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
            }
            storage.addAttribute(.font, value: font, range: range)
            if let color = style.color { storage.addAttribute(.foregroundColor, value: color.nsColor, range: range) }
            if style.underline { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
            if style.strike { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        }
    }
}
