import AppKit
import CoreText
import SwiftUI

/// Material Design Icons (Pictogrammers, Apache-2.0) als Font aus `Resources/mdi`:
/// `icons.tsv` ordnet Namen ihren Codepoints zu.
enum MDI {
    /// Standard-Icon für Kunden und Projekte ohne eigene Wahl
    static let fallback = "circle"

    /// Ressourcen im Bundle, ohne Bundle (`swift run`) aus dem Repo.
    private static let directory: URL? = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("mdi"),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        // Sources/SolidtimeBar/MDI.swift -> Repo-Root/Resources/mdi
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repo.appendingPathComponent("Resources/mdi")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }()

    /// CTFontDescriptor ist unveränderlich und threadsicher, nur nicht als Sendable markiert
    nonisolated(unsafe) private static let descriptor: CTFontDescriptor? = {
        guard let url = directory?.appendingPathComponent("materialdesignicons-webfont.ttf"),
              let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]
        else { return nil }
        return list.first
    }()

    /// Name -> Zeichen; Reihenfolge wie in der Bibliothek (alphabetisch)
    private static let table: (names: [String], glyphs: [String: String]) = {
        guard let url = directory?.appendingPathComponent("icons.tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return ([], [:]) }
        return parse(text)
    }()

    /// Zeilen „name<TAB>hex-codepoint“; ungültige Zeilen fallen weg.
    static func parse(_ text: String) -> (names: [String], glyphs: [String: String]) {
        var names: [String] = []
        var glyphs: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, let code = UInt32(parts[1], radix: 16),
                  let scalar = Unicode.Scalar(code) else { continue }
            names.append(String(parts[0]))
            glyphs[String(parts[0])] = String(Character(scalar))
        }
        return (names, glyphs)
    }

    static var names: [String] { table.names }

    static func contains(_ name: String) -> Bool { table.glyphs[name] != nil }

    /// Zeichen eines Icons; unbekannte Namen fallen auf `fallback` zurück.
    static func glyph(_ name: String?) -> String {
        table.glyphs[name ?? fallback] ?? table.glyphs[fallback] ?? "●"
    }

    static func font(size: CGFloat) -> NSFont {
        guard let descriptor else { return .systemFont(ofSize: size) }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
    }

    /// Breite eines Pill-Icons im Verhältnis zur Höhe: Platz für breite Formen
    static let widthRatio: CGFloat = 1.3

    /// Icon in `color` für die Pill: die sichtbare Form (ohne den Leerraum des
    /// 24er-Rasters) genau `size` hoch, zentriert in einem Feld `size * widthRatio` breit.
    /// Nur sehr breite Formen werden kleiner, damit sie ins Feld passen.
    static func image(_ name: String?, color: NSColor, size: CGFloat) -> NSImage {
        let font = font(size: 100) as CTFont
        var chars = Array(glyph(name).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
        let path = CTFontCreatePathForGlyph(font, glyphs[0], nil)
        return NSImage(size: NSSize(width: size * widthRatio, height: size), flipped: false) { rect in
            guard let path, let context = NSGraphicsContext.current?.cgContext else { return false }
            let bounds = path.boundingBoxOfPath
            guard bounds.width > 0, bounds.height > 0 else { return false }
            let scale = min(rect.width / bounds.width, rect.height / bounds.height)
            context.translateBy(
                x: rect.midX - bounds.midX * scale, y: rect.midY - bounds.midY * scale
            )
            context.scaleBy(x: scale, y: scale)
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
            return true
        }
    }

    /// Alte SF-Symbol-Namen (vor der Umstellung auf MDI) auf MDI abbilden.
    static func migrate(_ name: String) -> String? {
        if contains(name) { return name }
        let map = [
            "circle.fill": "circle", "square.fill": "square", "triangle.fill": "triangle",
            "diamond.fill": "rhombus", "hexagon.fill": "hexagon", "star.fill": "star",
            "heart.fill": "heart", "bolt.fill": "lightning-bolt", "leaf.fill": "leaf",
            "flag.fill": "flag", "shield.fill": "shield", "moon.fill": "moon-waning-crescent",
        ]
        return map[name]
    }
}

/// MDI-Icon als SwiftUI-View; Farbe über `foregroundStyle`.
struct MDIIcon: View {
    let name: String?
    var size: CGFloat = 12

    var body: some View {
        Text(MDI.glyph(name))
            .font(Font(MDI.font(size: size) as CTFont))
            .frame(width: size, height: size)
    }
}
