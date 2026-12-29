import Foundation
import SwiftUI

/// The part of a job that moves several times a second: the log and the
/// progress. On its own, so that only the console and the bar follow it and
/// not every page that wants to know whether something is running.
@MainActor
final class JobFeed: ObservableObject {
    @Published fileprivate(set) var lines: [LogLine] = []
    @Published fileprivate(set) var tally = LogTally()
    @Published fileprivate(set) var statusMessage: String?
    @Published fileprivate(set) var progress: Double?
    @Published fileprivate(set) var trackCounter: String?

    private static let maxLines = 2000

    fileprivate func append(_ texts: [String]) {
        guard !texts.isEmpty else { return }
        let next = (lines.last?.id ?? -1) + 1
        set(lines + texts.enumerated().map { LogLine(id: next + $0, text: $1) })
    }

    fileprivate func set(_ all: [LogLine]) {
        lines = Array(all.suffix(Self.maxLines))
        let count = LogTally(lines)
        if count != tally { tally = count }
    }

    fileprivate func clear() {
        lines = []
        tally = LogTally()
        statusMessage = nil
        progress = nil
        trackCounter = nil
    }

    /// The lines of a log file. Usually it has only grown: what is on screen
    /// stays, and only the new lines are read. Nil when nothing is new.
    fileprivate nonisolated static func read(_ log: LogState, after known: [LogLine]) -> [LogLine]? {
        let texts = log.lines.filter { !$0.isEmpty }.suffix(maxLines)
        let grown = !known.isEmpty && texts.count >= known.count
            && zip(texts, known).allSatisfy { $0 == $1.text }
        if grown, texts.count == known.count { return nil }
        let kept = grown ? known : []
        let next = (kept.last?.id ?? -1) + 1
        return kept + texts.dropFirst(kept.count).enumerated().map { LogLine(id: next + $0, text: $1) }
    }
}

/// Drives one of the server's two live logs.
///
/// While the app owns a job id it reads the SSE stream; after a cold start –
/// when a download begun on another device or before the app was killed is
/// still running – it falls back to polling the log endpoint, which is what
/// the web UI does to restore its view.
@MainActor
final class JobMonitor: ObservableObject {

    enum Source {
        case download
        case nightly
    }

    enum State: Equatable {
        case idle
        case queued(Int)
        case running
        case finished(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .queued, .running: return true
            case .idle, .finished, .failed: return false
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// Whether there is anything in the console.
    @Published private(set) var hasLog = false
    @Published private(set) var queue: QueueStatus?
    @Published var errorMessage: String?

    let feed = JobFeed()
    let source: Source
    private unowned let session: Session
    private var streamTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    /// Events of the stream that are not on screen yet.
    private var waiting: [JobEvent] = []
    private var delivery: Task<Void, Never>?
    /// Goes up with every job begun here: a log asked for before it is of no
    /// use any more.
    private var turn = 0

    init(source: Source, session: Session) {
        self.source = source
        self.session = session
    }

    private var client: APIClient? { session.client }

    // MARK: - Starting work

    /// Runs the given endpoint call and attaches to the job it returns.
    func start(_ makeJob: @escaping () async throws -> JobRef) async {
        guard !state.isBusy else { return }
        turn += 1
        errorMessage = nil
        forgetLog()
        state = .queued(0)
        do {
            let job = try await makeJob()
            attach(to: job)
        } catch APIError.unauthorized {
            state = .idle
            await session.handleUnauthorized()
        } catch {
            state = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
        await refreshQueue()
    }

    private func attach(to job: JobRef) {
        state = job.position > 0 ? .queued(job.position) : .running
        if job.position > 0 {
            feed.statusMessage = String(
                format: NSLocalizedString("Queued – %d ahead", comment: ""),
                job.position)
        }
        if let count = job.trackCount {
            feed.trackCounter = String(
                format: NSLocalizedString("%d tracks", comment: ""), count)
        }
        listen(jobID: job.jobID)
    }

    private func listen(jobID: String) {
        streamTask?.cancel()
        pollTask?.cancel()
        guard let client else { return }
        streamTask = Task { [weak self] in
            do {
                for try await event in client.events(forJob: jobID) {
                    guard !Task.isCancelled else { return }
                    self?.receive(event)
                }
                guard !Task.isCancelled else { return }
                self?.deliver()
                self?.streamTask = nil
                // Stream ended without a terminal event (server restart, timeout):
                // fall back to the log file so the UI does not hang on "running".
                if let self, self.state.isBusy { await self.restore() }
            } catch APIError.unauthorized {
                self?.streamTask = nil
                await self?.session.handleUnauthorized()
            } catch {
                guard !Task.isCancelled else { return }
                self?.deliver()
                self?.streamTask = nil
                await self?.restore()
            }
        }
    }

    /// A busy download says several things a second. They are put on screen
    /// together, ten times a second at most.
    private func receive(_ event: JobEvent) {
        waiting.append(event)
        if event.isTerminal {
            deliver()
        } else if delivery == nil {
            delivery = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                self?.deliver()
            }
        }
    }

    private func deliver() {
        delivery?.cancel()
        delivery = nil
        let events = waiting
        waiting = []
        guard !events.isEmpty else { return }

        var next = state
        if case .queued = next { next = .running }
        var message = feed.statusMessage, progress = feed.progress, counter = feed.trackCounter
        for event in events {
            switch event.type {
            case "status":
                message = event.message
                if let p = event.progress { progress = Double(p) / 100 }
            case "progress":
                if let p = event.progress { progress = Double(p) / 100 }
                if let current = event.current, let total = event.total, total > 0 {
                    counter = "\(current)/\(total)"
                }
            case "done":
                progress = 1
                message = event.message
                next = .finished(event.message ?? NSLocalizedString("Done", comment: ""))
            case "error":
                message = event.message
                next = .failed(event.message ?? NSLocalizedString("Failed", comment: ""))
            default:
                break
            }
        }
        feed.append(events.compactMap(\.logLine))
        if message != feed.statusMessage { feed.statusMessage = message }
        if progress != feed.progress { feed.progress = progress }
        if counter != feed.trackCounter { feed.trackCounter = counter }
        if next != state { state = next }
        noteLog()
    }

    private func noteLog() {
        if hasLog == feed.lines.isEmpty { hasLog.toggle() }
    }

    private func forgetLog() {
        delivery?.cancel()
        delivery = nil
        waiting = []
        feed.clear()
        noteLog()
    }

    // MARK: - Restoring after a cold start

    /// Reads the server-side log file and, if work is still in flight, keeps
    /// polling until it finishes.
    func restore() async {
        guard let client else { return }
        do {
            let asked = turn
            let log = try await fetchLog(client)
            await adopt(log, asked: asked)
            if log.isRunning && streamTask == nil { startPolling() }
        } catch APIError.unauthorized {
            await session.handleUnauthorized()
        } catch {
            // A missing log is normal on a fresh server – stay quiet.
        }
        await refreshQueue()
    }

    /// A finished run stops the polling. Discover queues one job per package
    /// of 40, so without this the screen stayed on "Done" of the last package
    /// until it was opened again. Called every few seconds while the screen is
    /// visible; cheap when nothing new has started.
    func pickUpNext() async {
        guard !state.isBusy, streamTask == nil, let client else { return }
        let asked = turn
        guard let log = try? await fetchLog(client), log.isRunning, asked == turn else { return }
        await adopt(log, asked: asked)
        startPolling()
        await refreshQueue()
    }

    private func fetchLog(_ client: APIClient) async throws -> LogState {
        switch source {
        case .download: return try await client.downloadLog()
        case .nightly: return try await client.nightlyLog()
        }
    }

    private func adopt(_ log: LogState, asked: Int) async {
        // Only adopt the file while no live stream is feeding the view.
        guard asked == turn, streamTask == nil || feed.lines.isEmpty else { return }
        let known = feed.lines
        let (lines, counts) = await Task.detached(priority: .userInitiated) {
            (JobFeed.read(log, after: known), log.isRunning ? log.counts : nil)
        }.value
        guard asked == turn, streamTask == nil || feed.lines.isEmpty else { return }
        if let lines { feed.set(lines) }
        noteLog()

        let next: State
        if log.failed {
            next = .failed(NSLocalizedString("Failed", comment: ""))
        } else if log.finished {
            next = .finished(NSLocalizedString("Done", comment: ""))
            if feed.progress != 1 { feed.progress = 1 }
        } else if log.isRunning {
            next = .running
            // No stream, so no progress events – read the counts off the log.
            if let counts {
                if feed.progress != counts.fraction { feed.progress = counts.fraction }
                let counter = "\(counts.done)/\(counts.total)"
                if feed.trackCounter != counter { feed.trackCounter = counter }
            }
        } else {
            next = .idle
        }
        if next != state { state = next }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, let client = self.client else { return }
                let asked = self.turn
                guard let log = try? await self.fetchLog(client) else { continue }
                await self.adopt(log, asked: asked)
                if !log.isRunning { return }
            }
        }
    }

    func refreshQueue() async {
        guard let client else { return }
        let fresh = try? await client.queue()
        if fresh != queue { queue = fresh }
    }

    /// Detach from the current job without cancelling server-side work – the
    /// server has no cancel endpoint, so this only clears the view.
    func clear() {
        streamTask?.cancel()
        pollTask?.cancel()
        streamTask = nil
        pollTask = nil
        turn += 1
        forgetLog()
        state = .idle
        errorMessage = nil
    }
}
