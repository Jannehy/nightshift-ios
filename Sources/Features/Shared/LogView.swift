import SwiftUI

/// Monospaced live log that sticks to the bottom while new lines arrive.
///
/// The height is fixed on purpose: the log sits inside a scrolling page, so
/// without a definite height it would simply grow and push everything else off
/// screen instead of scrolling within its own frame.
struct LogView: View {
    let lines: [LogLine]
    var height: CGFloat = 280

    @State private var isPlaced = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        Text(line.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(line.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id(Self.bottomAnchor)
                }
                .textSelection(.enabled)
                .padding(10)
            }
            .frame(height: height)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            // A restored log – finished or still running – arrives complete, so
            // the interesting end would otherwise sit far below the fold.
            .task(id: lines.last?.id) {
                guard !lines.isEmpty else { return }
                // The lazy stack needs one turn of the run loop before the
                // bottom anchor exists to scroll to.
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(isPlaced ? .easeOut(duration: 0.15) : nil) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
                isPlaced = true
            }
        }
    }

    private static let bottomAnchor = "log-bottom"
}

extension LogKind {
    var color: Color {
        switch self {
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        case .plain: return .primary.opacity(0.85)
        }
    }
}

private extension LogLine {
    var color: Color { isRule && kind == .plain ? .secondary : kind.color }
}
