import SwiftUI

/// A bar as long as its share of the width. A shape instead of a measured
/// frame, so a page full of them costs nothing to scroll.
struct ShareBar: Shape {
    var share: Double

    func path(in rect: CGRect) -> Path {
        let width = min(max(0, rect.width * CGFloat(share)), rect.width)
        guard width > 0 else { return Path() }
        let bar = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        return Path(roundedRect: bar, cornerRadius: min(width, rect.height) / 2)
    }
}
