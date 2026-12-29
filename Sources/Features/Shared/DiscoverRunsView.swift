import SwiftUI

/// Library-growth runs as a whole, like the bar on the web pages.
///
/// The console only ever shows the package that is running, forty songs at a
/// time; a run of 2000 is fifty of them. This says how far the whole run is,
/// and when it should be through. Several people can have a run; they go
/// through the queue one after another, so only the first one moves.
@MainActor
final class DiscoverRunsModel: ObservableObject {
    @Published private(set) var runs: [DiscoverRun] = []

    func load(session: Session) async {
        guard session.discoverAllowed, let client = session.client else {
            if !runs.isEmpty { runs = [] }
            return
        }
        guard let all = try? await client.discoverRuns() else { return }
        let shown = all.filter { $0.total > 0 }
        if shown != runs { runs = shown }
    }

    /// Polls while the view is on screen: every 15 s while something moves,
    /// every minute otherwise.
    func watch(session: Session) async {
        while !Task.isCancelled {
            await load(session: session)
            let moving = runs.contains { !$0.isFinished && !$0.isStalled }
            try? await Task.sleep(nanoseconds: UInt64(moving ? 15 : 60) * 1_000_000_000)
        }
    }
}

struct DiscoverRunsCard: View {
    let runs: [DiscoverRun]

    private var named: Bool {
        Set(runs.map { ($0.account ?? $0.user ?? "").lowercased() }).count > 1
    }

    var body: some View {
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(runs) { run in
                    DiscoverRunRow(run: run, named: named)
                }
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct DiscoverRunRow: View {
    let run: DiscoverRun
    let named: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(headline)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Spacer()
                Text("\(Int((run.fraction * 100).rounded())) %")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(tint)
            }
            ProgressView(value: run.fraction)
                .tint(tint)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var tint: Color {
        if run.isFinished { return .green }
        if run.isStalled { return .red }
        return .accentColor
    }

    private var icon: String {
        if run.isFinished { return "checkmark.circle.fill" }
        if run.isStalled { return "exclamationmark.triangle.fill" }
        if run.isWaiting { return "clock" }
        return "sparkles"
    }

    private var headline: String {
        let text = String(format: NSLocalizedString(
            run.isFinished ? "Library grown: %d of %d songs done"
                           : "Growing the library: %d of %d songs", comment: ""),
            run.checked, run.total)
        let who = run.account ?? run.user ?? ""
        return named && !who.isEmpty ? "\(who) · \(text)" : text
    }

    private var detail: String {
        var parts: [String] = []
        if run.isStalled {
            parts.append(String(format: NSLocalizedString("Interrupted after package %d of %d (restart)", comment: ""),
                                run.donePackages, run.packages))
        } else if run.isWaiting {
            parts.append(String(format: NSLocalizedString("Waiting in the queue · %d packages", comment: ""),
                                run.packages))
        } else if !run.isFinished {
            parts.append(String(format: NSLocalizedString("Package %d of %d", comment: ""),
                                min(run.donePackages + 1, run.packages), run.packages))
        }
        parts.append(String(format: NSLocalizedString("%d downloaded", comment: ""), run.loaded))
        if run.missing > 0 {
            parts.append(String(format: NSLocalizedString("%d not found", comment: ""), run.missing))
        }
        if let eta = run.eta {
            parts.append(String(format: NSLocalizedString("done around %@", comment: ""),
                                eta.formatted(date: .omitted, time: .shortened)))
        }
        return parts.joined(separator: " · ")
    }
}
