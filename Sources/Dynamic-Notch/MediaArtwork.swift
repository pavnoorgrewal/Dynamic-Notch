import AppKit

/// A small, decoded representation of the cover for use behind the player.
struct MediaArtworkPalette {
    let backdrop: CGImage
    let colors: [NSColor]
    let accent: NSColor?

    init?(cover: CGImage) {
        let side = 12
        let rowBytes = side * 4
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: rowBytes,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data, let backdrop = context.makeImage() else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)

        func average(_ rows: Range<Int>) -> NSColor {
            var red = 0
            var green = 0
            var blue = 0
            for row in rows {
                for column in 0..<side {
                    let offset = row * rowBytes + column * 4
                    red += Int(bytes[offset])
                    green += Int(bytes[offset + 1])
                    blue += Int(bytes[offset + 2])
                }
            }
            let scale = CGFloat(rows.count * side * 255)
            return NSColor(srgbRed: CGFloat(red) / scale, green: CGFloat(green) / scale,
                           blue: CGFloat(blue) / scale, alpha: 1)
        }

        self.backdrop = backdrop
        colors = [average(0..<4), average(4..<8), average(8..<12)].map {
            NSColor(hue: $0.hueComponent, saturation: min(0.62, $0.saturationComponent),
                    brightness: min(0.47, max(0.12, $0.brightnessComponent * 0.68)), alpha: 1)
        }
        let averageColor = average(0..<side)
        if averageColor.saturationComponent > 0.15 {
            accent = NSColor(hue: averageColor.hueComponent, saturation: min(0.60, averageColor.saturationComponent + 0.16),
                             brightness: max(0.81, averageColor.brightnessComponent), alpha: 1)
        } else {
            accent = nil
        }
    }
}

struct MediaArtwork {
    let image: NSImage
    let backdrop: NSImage?
    let colors: [NSColor]
    let accent: NSColor?

    init(image: CGImage, palette: MediaArtworkPalette?) {
        self.image = NSImage(cgImage: image, size: .zero)
        backdrop = palette.map { NSImage(cgImage: $0.backdrop, size: .zero) }
        colors = palette?.colors ?? []
        accent = palette?.accent
    }
}
