import AppKit
import SwiftUI

/// Kopfbereich des Menüs: Tages-/Wochensumme und laufender Timer.
struct MenuHeader: View {
    static let width: CGFloat = 300

    let today: String
    let todayColor: Color
    let week: String
    let running: (project: String, description: String?, color: Color)?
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

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            } else if let running {
                HStack(spacing: 8) {
                    Circle().fill(running.color).frame(width: 8, height: 8)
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
