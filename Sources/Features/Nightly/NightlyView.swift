import SwiftUI

/// The nightly sync as a card on the download page, like on the web: the
/// schedule, a button to run it now, and its own log while it runs.
///
/// It used to be a tab of its own. Discover and the playlist manager needed
/// the room, and a screen that is mostly one button did not earn a tab.
struct NightlyCard: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var monitor: JobMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "moon.stars.fill")
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nightly sync")
                        .font(.subheadline.weight(.medium))
                    Text(scheduleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    guard let client = session.client else { return }
                    Task { @MainActor in await monitor.start { try await client.startNightly() } }
                } label: {
                    Label("Run now", systemImage: "play.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(monitor.state.isBusy)
            }

            Text("Keeps all sync playlists up to date, tags new files and rewrites the m3u8 playlists.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if monitor.state.isBusy || !monitor.lines.isEmpty {
                Divider()
                JobStatusView(monitor: monitor)
                ConsoleView(lines: monitor.lines, isRunning: monitor.state.isBusy, height: 320)
            }

            if let error = monitor.errorMessage {
                ErrorBanner(message: error) { monitor.errorMessage = nil }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var scheduleText: String {
        guard let cron = session.me?.nightlySchedule, !cron.isEmpty else {
            return NSLocalizedString("Unknown", comment: "")
        }
        return CronDescription.describe(cron)
    }
}

/// Turns the handful of cron shapes Nightshift actually uses into plain text;
/// anything else falls back to the raw expression.
enum CronDescription {
    static func describe(_ cron: String) -> String {
        let parts = cron.split(separator: " ").map(String.init)
        guard parts.count == 5 else { return cron }
        let (minute, hour, dayOfMonth, month, weekday) = (parts[0], parts[1], parts[2], parts[3], parts[4])
        guard let m = Int(minute), let h = Int(hour),
              dayOfMonth == "*", month == "*" else { return cron }
        let time = String(format: "%02d:%02d", h, m)
        if weekday == "*" {
            return String(format: NSLocalizedString("Daily at %@", comment: ""), time)
        }
        if let day = Int(weekday), (0...7).contains(day) {
            let names = Calendar.current.weekdaySymbols  // index 0 = Sunday
            let name = names[day % 7]
            return String(format: NSLocalizedString("%@ at %@", comment: ""), name, time)
        }
        return cron
    }
}
