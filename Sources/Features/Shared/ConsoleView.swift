import SwiftUI

/// The log, folded away.
///
/// While something runs, two questions matter: is it still going, and did
/// anything go wrong. The header answers both. The lines themselves are for
/// whoever wants them, and start hidden - on a phone they otherwise fill the
/// screen and push everything else out of reach.
struct ConsoleView: View {
    @ObservedObject var feed: JobFeed
    let isRunning: Bool
    var height: CGFloat = 280

    @State private var isOpen = false

    private var errorCount: Int { feed.tally.errors }
    private var missingCount: Int { feed.tally.missing }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Console")
                        .font(.subheadline.weight(.medium))
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(summaryColor)
                    Spacer()
                    Text("\(feed.lines.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                LogView(lines: feed.lines, height: height)
            }
        }
    }

    private var summary: String {
        var parts = [isRunning
            ? NSLocalizedString("running", comment: "console state")
            : NSLocalizedString("done", comment: "console state")]
        if errorCount > 0 {
            parts.append(errorCount == 1
                ? NSLocalizedString("1 error", comment: "console summary")
                : String(format: NSLocalizedString("%d errors", comment: "console summary"),
                         errorCount))
        }
        if missingCount > 0 {
            parts.append(missingCount == 1
                ? NSLocalizedString("1 not found", comment: "console summary")
                : String(format: NSLocalizedString("%d not found", comment: "console summary"),
                         missingCount))
        }
        return parts.joined(separator: " · ")
    }

    private var summaryColor: Color {
        if errorCount > 0 { return .red }
        if missingCount > 0 { return .orange }
        return .secondary
    }
}
