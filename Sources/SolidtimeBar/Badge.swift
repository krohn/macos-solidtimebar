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

/// Eingabe wie „#A1b2C3“, „a1b2c3“ oder „ #a1b2c3 “ als `#a1b2c3`; sonst nil.
func normalizedHex(_ input: String) -> String? {
    var s = input.trimmingCharacters(in: .whitespaces).lowercased()
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, s.allSatisfy(\.isHexDigit) else { return nil }
    return "#" + s
}

extension NSColor {
    /// `#rrggbb` der Farbe (sRGB)
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(
            format: "#%02x%02x%02x",
            Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()),
            Int((c.blueComponent * 255).rounded())
        )
    }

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

/// Rendert die Menubar-Pill: dunkle Kapsel, links die Tagessumme als Segment in
/// Statusfarbe, dahinter die Chips (Timer ohne Projekt, Kunden, Super-Sticky-Projekte) mit Icon in
/// Projektfarbe, Kürzel und heutiger Zeit.
enum Badge {
    private static let height: CGFloat = 18
    private static let segmentInset: CGFloat = 2
    private static let chipPad: CGFloat = 6
    private static let chipSpacing: CGFloat = 2
    private static let gap: CGFloat = 5
    /// Icon so hoch wie die Großbuchstaben des Chip-Texts (12 pt: Versalhöhe 8,5 pt)
    private static let dotSize: CGFloat = 9
    private static let iconWidth = dotSize * MDI.widthRatio
    private static let maxProjectWidth: CGFloat = 120
    private static let background = NSColor(white: 0.13, alpha: 1)

    struct Chip {
        /// Kunde ("" = ohne Kunde); nil bei Projekt-Chips und laufendem Timer ohne Projekt
        let clientId: String?
        /// Super-Sticky-Projekt: Klick startet/stoppt dessen Timer
        var projectId: String? = nil
        /// Kürzel in der Pill
        let name: String
        /// voller Name für den Tooltip
        let fullName: String
        let color: NSColor?
        /// MDI-Icon; nil = Standard-Kreis
        let symbol: String?
        /// heutige Zeit; nil bei 0:00 (dann ohne Zeit)
        let time: String?
        /// Timer läuft gerade in diesem Chip
        let active: Bool
    }

    /// Verdichtungsstufe, falls neben der Kamera-Notch zu wenig Platz ist. Der
    /// laufende Chip bleibt immer vollständig; nur inaktive Chips schrumpfen.
    enum Density: Int, CaseIterable, Comparable {
        case full  // alle Chips mit Name und Zeit
        case noIdleTimes  // inaktive Chips ohne Zeit
        case idleDots  // inaktive Chips nur als Farbpunkt (klickbar, Tooltip)
        case activeOnly  // nur Tagessumme und laufender Chip

        static func < (a: Density, b: Density) -> Bool { a.rawValue < b.rawValue }
    }

    /// Klickbereich eines Chips in Bild-Koordinaten (x).
    struct Hit {
        let range: ClosedRange<CGFloat>
        let chip: Chip
    }

    /// `offline`: Wolke hinter der Tagessumme (Solidtime nicht erreichbar oder Aktionen warten)
    static func image(
        total: String, color: NSColor, chips: [Chip] = [], density: Density = .full, offline: Bool = false
    ) -> (image: NSImage, hits: [Hit]) {
        let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let totalFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let running = chips.contains(where: \.active)
        // Zeilenhöhe des Chip-Texts, auch für Chips ohne sichtbaren Namen
        let lineHeight = NSAttributedString(string: "A", attributes: [.font: nameFont]).size().height

        // Ohne Timer: Segment nur getönt, damit „läuft nicht“ sofort erkennbar ist
        let segmentFill = running ? color : color.withAlphaComponent(0.28)
        let totalText = NSAttributedString(string: total, attributes: [
            .font: totalFont,
            .foregroundColor: running ? NSColor(white: 0.08, alpha: 1) : color,
        ])
        let segmentHeight = height - 2 * segmentInset
        let offlineWidth: CGFloat = offline ? iconWidth + 3 : 0
        let segment = NSRect(
            x: segmentInset, y: segmentInset, width: ceil(totalText.size().width) + 12 + offlineWidth,
            height: segmentHeight
        )

        // Chips nacheinander rechts vom Segment anordnen
        struct Layout {
            let chip: Chip
            let rect: NSRect
            let name: NSAttributedString
            let time: NSAttributedString
        }
        var layouts: [Layout] = []
        var x = segment.maxX
        for chip in chips where chip.active || density < .activeOnly {
            let showName = chip.active || density < .idleDots
            let showTime = chip.time != nil && (chip.active || density == .full)
            let name = !showName ? NSAttributedString() : truncated(NSAttributedString(string: chip.name, attributes: [
                .font: nameFont, .foregroundColor: NSColor(white: 1, alpha: chip.active ? 1 : 0.6),
            ]), maxWidth: maxProjectWidth)
            let time = !showTime ? NSAttributedString() : NSAttributedString(string: chip.time ?? "", attributes: [
                .font: timeFont, .foregroundColor: NSColor(white: 1, alpha: chip.active ? 0.6 : 0.4),
            ])
            var width = chipPad + iconWidth + chipPad
            if showName { width += gap + ceil(name.size().width) }
            if showTime { width += gap + ceil(time.size().width) }
            let rect = NSRect(x: x + chipSpacing, y: segmentInset, width: width, height: segmentHeight)
            layouts.append(Layout(chip: chip, rect: rect, name: name, time: time))
            x = rect.maxX
        }

        let width = x + segmentInset
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            background.setFill()
            NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()

            segmentFill.setFill()
            NSBezierPath(roundedRect: segment, xRadius: segmentHeight / 2, yRadius: segmentHeight / 2).fill()
            let ts = totalText.size()
            totalText.draw(at: NSPoint(x: segment.minX + 6, y: segment.midY - ts.height / 2))
            if offline {
                let textColor = running ? NSColor(white: 0.08, alpha: 1) : color
                MDI.image("cloud-off-outline", color: textColor, size: dotSize).draw(
                    in: NSRect(x: segment.minX + 6 + ceil(ts.width) + 3, y: segment.midY - dotSize / 2,
                               width: iconWidth, height: dotSize)
                )
            }

            for l in layouts {
                // laufender Chip hell hinterlegt, Favoriten ohne Timer gedimmt;
                // Super-Sticky-Projekte immer etwas heller als Kunden
                let isProject = l.chip.projectId != nil
                let fill: CGFloat = l.chip.active ? (isProject ? 0.24 : 0.16) : (isProject ? 0.09 : 0)
                if fill > 0 {
                    NSColor(white: 1, alpha: fill).setFill()
                    NSBezierPath(roundedRect: l.rect, xRadius: segmentHeight / 2, yRadius: segmentHeight / 2).fill()
                }
                var cx = l.rect.minX + chipPad
                // Icon mittig auf der Versalhöhe des Texts
                let baseline = (height - lineHeight) / 2 - nameFont.descender
                let iconY = baseline + nameFont.capHeight / 2 - dotSize / 2
                MDI.image(l.chip.symbol, color: l.chip.color ?? .white, size: dotSize).draw(
                    in: NSRect(x: cx, y: iconY, width: iconWidth, height: dotSize),
                    from: .zero, operation: .sourceOver, fraction: l.chip.active ? 1 : 0.6
                )
                cx += iconWidth + gap
                l.name.draw(at: NSPoint(x: cx, y: (height - l.name.size().height) / 2))
                cx += ceil(l.name.size().width) + gap
                l.time.draw(at: NSPoint(x: cx, y: (height - l.time.size().height) / 2))
            }
            return true
        }
        image.isTemplate = false  // wichtig: sonst würde macOS die Farben ignorieren
        let hits = layouts.map { Hit(range: $0.rect.minX - chipSpacing...$0.rect.maxX, chip: $0.chip) }
        return (image, hits)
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

/// Automatische Kurznamen (max. 3 Zeichen) für die Chips, eindeutig innerhalb von `names`.
/// Namen mit ≤ 3 Zeichen bleiben unverändert. Sonst gewinnt der erste freie
/// Kandidat: kurzes Wort im Namen (hinten zuerst, z. B. „meetings-hbt“ → „hbt“),
/// Anfang des letzten Worts, Anfangsbuchstaben der Wörter, Anfang des Namens.
/// `fixed` enthält eigene Kürzel aus den Einstellungen (beliebig lang, gleicher Index, nil = automatisch).
func shortNames(_ names: [String], fixed: [String?] = []) -> [String] {
    let fixedAt = { (i: Int) in i < fixed.count ? fixed[i] : nil }
    // eigene Kürzel und unveränderte Namen zuerst reservieren, damit sie nie verdrängt werden
    var used = Set(names.indices.compactMap { i in fixedAt(i) ?? (names[i].count <= 3 ? names[i] : nil) }
        .map { $0.lowercased() })
    return names.indices.map { i in
        let name = names[i]
        if let own = fixedAt(i) { return own }
        guard name.count > 3 else { return name }
        let words = name.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        var candidates = words.reversed().filter { (2...3).contains($0.count) }
        if let last = words.last { candidates.append(String(last.prefix(3))) }
        if words.count > 1 { candidates.append(String(words.prefix(3).compactMap(\.first))) }
        let compact = words.joined()
        candidates.append(String(compact.prefix(3)))
        // Notlösung bei Kollision: zwei Buchstaben plus Ziffer
        candidates += (2...9).map { String(compact.prefix(2)) + String($0) }
        let pick = candidates.first { !$0.isEmpty && !used.contains($0) } ?? String(compact.prefix(3))
        used.insert(pick)
        return pick
    }
}
