import AppKit

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

extension NoteColor {
    private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private var light: NSColor {
        switch self {
        case .yellow: return rgb(1.00, 0.95, 0.64)
        case .orange: return rgb(1.00, 0.87, 0.72)
        case .pink: return rgb(1.00, 0.84, 0.88)
        case .purple: return rgb(0.89, 0.86, 1.00)
        case .blue: return rgb(0.82, 0.91, 1.00)
        case .green: return rgb(0.84, 0.95, 0.82)
        case .gray: return rgb(0.94, 0.94, 0.93)
        }
    }

    private var dark: NSColor {
        switch self {
        case .yellow: return rgb(0.36, 0.33, 0.17)
        case .orange: return rgb(0.40, 0.28, 0.17)
        case .pink: return rgb(0.40, 0.22, 0.28)
        case .purple: return rgb(0.29, 0.25, 0.42)
        case .blue: return rgb(0.17, 0.28, 0.40)
        case .green: return rgb(0.19, 0.32, 0.21)
        case .gray: return rgb(0.23, 0.23, 0.24)
        }
    }

    /// A stronger tone for the little colour dots in menus and buttons.
    var swatch: NSColor {
        switch self {
        case .yellow: return rgb(0.99, 0.82, 0.22)
        case .orange: return rgb(1.00, 0.62, 0.30)
        case .pink: return rgb(1.00, 0.52, 0.64)
        case .purple: return rgb(0.66, 0.56, 1.00)
        case .blue: return rgb(0.40, 0.66, 1.00)
        case .green: return rgb(0.42, 0.80, 0.46)
        case .gray: return rgb(0.66, 0.66, 0.66)
        }
    }

    var fill: NSColor {
        NSColor(name: nil) { appearance in appearance.isDark ? self.dark : self.light }
    }

    var header: NSColor {
        NSColor(name: nil) { appearance in
            appearance.isDark
                ? (self.dark.blended(withFraction: 0.08, of: .white) ?? self.dark)
                : (self.light.blended(withFraction: 0.05, of: .black) ?? self.light)
        }
    }

    func swatchImage(diameter: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            self.swatch.setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.15).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

enum Links {
    static let kofi = URL(string: "https://ko-fi.com/hiteshgupta")!
}
