import AppKit
import SwiftUI

/// Kopfbereich des Menüs: Tages-/Wochensumme und laufender Timer.
struct MenuHeader: View {
    static let width: CGFloat = 300

    let today: String
    let todayColor: Color
    let week: String
    let running: (project: String, description: String?, color: Color, symbol: String)?
    /// heutige Zeit je Projekt, absteigend sortiert
    let distribution: [DistributionBar.Segment]
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Heute").font(.caption).foregroundStyle(.secondary)
                    Text(today)
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .foregroundStyle(todayColor)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Diese Woche").font(.caption).foregroundStyle(.secondary)
                    Text(week).font(.system(size: 15, weight: .medium).monospacedDigit())
                }
            }

            if !distribution.isEmpty {
                DistributionBar(segments: distribution)
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if let running {
                HStack(spacing: 8) {
                    Image(systemName: running.symbol).font(.system(size: 9, weight: .bold))
                        .foregroundStyle(running.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(running.project).font(.callout.weight(.medium)).lineLimit(1)
                        if let description = running.description, description != running.project {
                            Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } else {
                Label("Kein laufender Timer", systemImage: "pause.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: Self.width, alignment: .leading)
    }

    /// Als Menüeintrag verpackt (nicht anklickbar).
    func menuItem() -> NSMenuItem {
        let host = NSHostingView(rootView: self)
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }
}

/// Balken über die volle Breite: Anteil der Projekte an der heutigen Zeit.
/// Hover zeigt Projektname und Stunden in der Zeile darunter.
struct DistributionBar: View {
    struct Segment: Identifiable {
        let id: String
        let name: String
        let color: Color
        let seconds: Int
    }

    let segments: [Segment]
    @State private var hovered: Segment?

    private var total: Int { max(segments.reduce(0) { $0 + $1.seconds }, 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let gaps = CGFloat(segments.count - 1)
                let available = geo.size.width - gaps
                HStack(spacing: 1) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .opacity(hovered == nil || hovered?.id == segment.id ? 1 : 0.35)
                            .frame(width: max(available * CGFloat(segment.seconds) / CGFloat(total), 1))
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside {
                                    hovered = segment
                                } else if hovered?.id == segment.id {
                                    hovered = nil
                                }
                            }
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())

            // feste Höhe, damit das Menü beim Hovern nicht springt
            Group {
                if let hovered {
                    HStack(spacing: 6) {
                        Circle().fill(hovered.color).frame(width: 7, height: 7)
                        Text(hovered.name).lineLimit(1)
                        Spacer()
                        Text("\(formatDuration(hovered.seconds)) h · \(hovered.seconds * 100 / total) %")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(segments.count == 1 ? "1 Projekt" : "\(segments.count) Projekte")
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
            .frame(height: 14)
        }
    }
}
