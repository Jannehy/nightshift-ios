import ImageIO
import UIKit

/// Covers, kept in memory at the size they are shown.
///
/// `AsyncImage` starts over whenever a row comes back on screen and decodes
/// the full picture while scrolling. Here a cover is shrunk once, away from
/// the main thread, and is simply there the next time.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var running: [String: Task<UIImage?, Never>] = [:]

    private init() { memory.totalCostLimit = 48 * 1024 * 1024 }

    /// The cover if it is at hand, without waiting for anything.
    func remembered(_ name: String) -> UIImage? {
        memory.object(forKey: name as NSString)
    }

    /// Loads a cover; two places asking for the same one share the download.
    func image(_ name: String, pixels: Int,
               load: @escaping @Sendable () async throws -> Data) async -> UIImage? {
        if let known = remembered(name) { return known }
        let task = lock.withLock {
            if let known = running[name] { return known }
            let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let data = try? await load() else { return nil }
                return Self.shrink(data, to: pixels)
            }
            running[name] = task
            return task
        }
        let image = await task.value
        lock.withLock { running[name] = nil }
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale) * 4
            memory.setObject(image, forKey: name as NSString, cost: cost)
        }
        return image
    }

    func forget() { memory.removeAllObjects() }

    /// Decodes to a picture whose shorter side is `pixels` long, never larger
    /// than the original. Whoever shows it crops the rest.
    private static func shrink(_ data: Data, to pixels: Int) -> UIImage? {
        let plain = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, plain),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, plain) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int, min(width, height) > 0
        else { return nil }
        let longest = pixels * max(width, height) / min(width, height)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(1, longest)] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
}
