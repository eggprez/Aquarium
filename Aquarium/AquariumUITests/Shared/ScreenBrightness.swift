//  How bright part of the screen is, read off a screenshot: the theme tests'
//  way of seeing that the app really turned light or dark, not just that the
//  Theme row says so.

import XCTest

extension XCUIScreenshot {
    /// The mean brightness, 0–255, of `region` given as fractions of the
    /// screenshot (x, y, width, height from the top left), sampled sparsely.
    func brightness(in region: CGRect) -> Double {
        #if os(macOS)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return -1 }
        #else
        guard let cg = image.cgImage else { return -1 }
        #endif
        guard let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return -1 }
        let w = Double(cg.width), h = Double(cg.height)
        let perRow = cg.bytesPerRow, perPixel = max(3, cg.bitsPerPixel / 8)
        let x0 = Int(region.minX * w), x1 = max(x0 + 1, Int(region.maxX * w))
        let y0 = Int(region.minY * h), y1 = max(y0 + 1, Int(region.maxY * h))
        let step = max(1, min(x1 - x0, y1 - y0) / 12)
        var total = 0.0, count = 0.0
        for y in stride(from: y0, to: min(y1, cg.height), by: step) {
            for x in stride(from: x0, to: min(x1, cg.width), by: step) {
                let i = y * perRow + x * perPixel
                total += (Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])) / 3
                count += 1
            }
        }
        return count > 0 ? total / count : -1
    }
}
