import SwiftUI

struct ArtworkView: View {
    let url: URL?
    var size: CGFloat = 60
    var corner: CGFloat = 8

    @State private var loaded: UIImage?
    @State private var loadedURL: URL?
    @State private var failedURL: URL?

    private var pixels: Int { Int(size * 3) }

    var body: some View {
        ZStack {
            if let picture {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                placeholder
                if url != nil, failedURL != url { ProgressView().controlSize(.small) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: url) {
            guard let url, picture == nil else { return }
            let image = await ImageStore.shared.image(name(url), pixels: pixels) {
                let (data, _) = try await URLSession.shared.data(from: url)
                return data
            }
            if let image {
                loaded = image
                loadedURL = url
            } else if !Task.isCancelled {
                failedURL = url
            }
        }
    }

    private func name(_ url: URL) -> String { "\(pixels) \(url.absoluteString)" }

    /// A cover seen before is there with the first frame, not one later.
    private var picture: UIImage? {
        guard let url else { return nil }
        return loadedURL == url ? loaded : ImageStore.shared.remembered(name(url))
    }

    private var placeholder: some View {
        ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.35))
                .foregroundStyle(.secondary)
        }
    }
}
