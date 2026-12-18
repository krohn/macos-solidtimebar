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

/// Form vor Projektnamen: pro Kunde wählbares SF Symbol, gefüllt in Projektfarbe.
enum ProjectIcon {
    static let fallback = "circle.fill"
    /// Vorschläge: gefüllt, schlicht und auch bei 10 pt klar unterscheidbar
    static let choices = [
        "circle.fill", "square.fill", "triangle.fill", "diamond.fill", "hexagon.fill", "star.fill",
        "heart.fill", "bolt.fill", "leaf.fill", "flag.fill", "shield.fill", "moon.fill",
    ]

    /// Symbol in `color`, mittig in ein Quadrat der Kantenlänge `size` eingepasst.
    static func image(_ symbol: String?, color: NSColor, size: CGFloat) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .bold)
            .applying(.init(paletteColors: [color]))
        let base = NSImage(systemSymbolName: symbol ?? fallback, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let base else { return false }
            // seitenverhältnistreu einpassen
            let scale = min(rect.width / base.size.width, rect.height / base.size.height)
            let s = NSSize(width: base.size.width * scale, height: base.size.height * scale)
            base.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height))
            return true
        }
        image.isTemplate = false
        return image
    }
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

/// Rendert die Menubar-Pill: dunkle Kapsel, links die Tagessumme als Segment in
/// Statusfarbe, dahinter die Chips (laufender Task, Favoriten) mit Punkt in
/// Projektfarbe, Projektname und heutiger Zeit des Projekts.
enum Badge {
    private static let height: CGFloat = 18
    private static let segmentInset: CGFloat = 2
    private static let chipPad: CGFloat = 6
    private static let chipSpacing: CGFloat = 2
    private static let gap: CGFloat = 5
    private static let dotSize: CGFloat = 10
    private static let maxProjectWidth: CGFloat = 120
    private static let background = NSColor(white: 0.13, alpha: 1)

    struct Chip {
        /// nil bei laufendem Timer ohne Projekt
        let projectId: String?
        /// Kurzname in der Pill
        let name: String
        /// voller Projektname für den Tooltip
        let fullName: String
        let color: NSColor?
        /// Form aus dem Kunden-Icon (SF Symbol); nil = Punkt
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

    static func image(
        total: String, color: NSColor, chips: [Chip] = [], density: Density = .full
    ) -> (image: NSImage, hits: [Hit]) {
        let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let totalFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let running = chips.contains(where: \.active)

        // Ohne Timer: Segment nur getönt, damit „läuft nicht“ sofort erkennbar ist
        let segmentFill = running ? color : color.withAlphaComponent(0.28)
        let totalText = NSAttributedString(string: total, attributes: [
            .font: totalFont,
            .foregroundColor: running ? NSColor(white: 0.08, alpha: 1) : color,
        ])
        let segmentHeight = height - 2 * segmentInset
        let segment = NSRect(
            x: segmentInset, y: segmentInset, width: ceil(totalText.size().width) + 12, height: segmentHeight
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
            var width = chipPad + dotSize + chipPad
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
            totalText.draw(at: NSPoint(x: segment.midX - ts.width / 2, y: segment.midY - ts.height / 2))

            for l in layouts {
                // laufender Chip hell hinterlegt, Favoriten ohne Timer gedimmt
                if l.chip.active {
                    NSColor(white: 1, alpha: 0.16).setFill()
                    NSBezierPath(roundedRect: l.rect, xRadius: segmentHeight / 2, yRadius: segmentHeight / 2).fill()
                }
                var cx = l.rect.minX + chipPad
                ProjectIcon.image(l.chip.symbol, color: l.chip.color ?? .white, size: dotSize).draw(
                    in: NSRect(x: cx, y: (height - dotSize) / 2, width: dotSize, height: dotSize),
                    from: .zero, operation: .sourceOver, fraction: l.chip.active ? 1 : 0.6
                )
                cx += dotSize + gap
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

/// Kurznamen (max. 3 Zeichen) für die Chips, eindeutig innerhalb von `names`.
/// Namen mit ≤ 3 Zeichen bleiben unverändert. Sonst gewinnt der erste freie
/// Kandidat: kurzes Wort im Namen (hinten zuerst, z. B. „meetings-hbt“ → „hbt“),
/// Anfang des letzten Worts, Anfangsbuchstaben der Wörter, Anfang des Namens.
/// `fixed` enthält eigene Kürzel aus den Einstellungen (gleicher Index, nil = automatisch).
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
