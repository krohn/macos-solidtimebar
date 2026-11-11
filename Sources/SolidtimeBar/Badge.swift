import AppKit

/// Farbstatus der heutigen Arbeitszeit.
enum WorkStatus: Int, Comparable {
    case green, yellow, red

    // Farbschwellen in Sekunden
    static let thresholdGreen = 6 * 3600 + 30 * 60  // < 6:30 -> grün
    static let thresholdYellow = 7 * 3600 + 30 * 60  // < 7:30 -> gelb, sonst rot

    init(totalSeconds: Int) {
        if totalSeconds < Self.thresholdGreen {
            self = .green
        } else if totalSeconds < Self.thresholdYellow {
            self = .yellow
        } else {
            self = .red
        }
    }

    var label: String {
        switch self {
        case .green: "Grün"
        case .yellow: "Gelb"
        case .red: "Rot"
        }
    }

    var color: NSColor {
        switch self {
        case .green: NSColor(srgbRed: 76 / 255, green: 217 / 255, blue: 100 / 255, alpha: 1)
        case .yellow: NSColor(srgbRed: 1, green: 204 / 255, blue: 0, alpha: 1)
        case .red: NSColor(srgbRed: 1, green: 69 / 255, blue: 58 / 255, alpha: 1)
        }
    }

    static func < (a: WorkStatus, b: WorkStatus) -> Bool { a.rawValue < b.rawValue }
}

/// Sekunden als `h:mm`.
func formatDuration(_ seconds: Int) -> String {
    let s = max(seconds, 0)
    return String(format: "%d:%02d", s / 3600, (s % 3600) / 60)
}

extension NSColor {
    /// Farbe aus `#rrggbb` (Solidtime-Projektfarben); nil bei ungültigem Wert.
    convenience init?(hex: String?) {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
            green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Rendert die Menubar-Pill: dunkle Kapsel, rechts die Tagessumme als Segment in
/// Statusfarbe. Bei laufendem Timer links davon Projekt-Punkt (Projektfarbe),
/// Projektname und heutige Zeit des Projekts.
enum Badge {
    private static let height: CGFloat = 18
    private static let segmentInset: CGFloat = 2
    private static let padX: CGFloat = 8
    private static let gap: CGFloat = 6
    private static let dotSize: CGFloat = 8
    private static let maxProjectWidth: CGFloat = 150
    private static let background = NSColor(white: 0.13, alpha: 1)

    struct Running {
        let project: String
        let projectColor: NSColor?
        let projectTime: String
    }

    static func image(total: String, color: NSColor, running: Running?) -> NSImage {
        let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let totalFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

        // Ohne Timer: Segment nur getönt, damit „läuft nicht“ sofort erkennbar ist
        let segmentFill = running == nil ? color.withAlphaComponent(0.28) : color
        let totalText = NSAttributedString(string: total, attributes: [
            .font: totalFont,
            .foregroundColor: running == nil ? color : NSColor(white: 0.08, alpha: 1),
        ])
        let segmentWidth = ceil(totalText.size().width) + 12
        let segmentHeight = height - 2 * segmentInset

        var name: NSAttributedString?
        var time: NSAttributedString?
        var leftWidth: CGFloat = 0
        if let running {
            let n = NSAttributedString(string: running.project, attributes: [
                .font: nameFont, .foregroundColor: NSColor.white,
            ])
            let t = NSAttributedString(string: running.projectTime, attributes: [
                .font: timeFont, .foregroundColor: NSColor(white: 1, alpha: 0.6),
            ])
            name = truncated(n, maxWidth: maxProjectWidth)
            time = t
            leftWidth = padX + dotSize + gap + ceil(name!.size().width) + gap + ceil(t.size().width) + gap
        }

        let width = (running == nil ? segmentInset : leftWidth) + segmentWidth + segmentInset
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            background.setFill()
            NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()

            if let running, let name, let time {
                var x = padX
                (running.projectColor ?? .white).setFill()
                NSBezierPath(ovalIn: NSRect(x: x, y: (height - dotSize) / 2, width: dotSize, height: dotSize)).fill()
                x += dotSize + gap
                name.draw(at: NSPoint(x: x, y: (height - name.size().height) / 2))
                x += ceil(name.size().width) + gap
                time.draw(at: NSPoint(x: x, y: (height - time.size().height) / 2))
            }

            let segment = NSRect(
                x: rect.width - segmentInset - segmentWidth, y: segmentInset,
                width: segmentWidth, height: segmentHeight
            )
            segmentFill.setFill()
            NSBezierPath(roundedRect: segment, xRadius: segmentHeight / 2, yRadius: segmentHeight / 2).fill()
            let ts = totalText.size()
            totalText.draw(at: NSPoint(x: segment.midX - ts.width / 2, y: segment.midY - ts.height / 2))
            return true
        }
        image.isTemplate = false  // wichtig: sonst würde macOS die Farben ignorieren
        return image
    }

    /// Kürzt den Text mit „…“, bis er in `maxWidth` passt.
    private static func truncated(_ s: NSAttributedString, maxWidth: CGFloat) -> NSAttributedString {
        guard s.size().width > maxWidth else { return s }
        let attrs = s.attributes(at: 0, effectiveRange: nil)
        var text = s.string
        while !text.isEmpty {
            text.removeLast()
            let candidate = NSAttributedString(
                string: text.trimmingCharacters(in: .whitespaces) + "…", attributes: attrs
            )
            if candidate.size().width <= maxWidth { return candidate }
        }
        return s
    }
}
