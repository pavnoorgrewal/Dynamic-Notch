import AppKit
import ImageIO

guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: MakeIcon.swift <iconset-directory> <source-image>")
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[2])
guard let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let sourceImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
    fatalError("Could not read app icon image at \(sourceURL.path)")
}

func render(points: Int, scale: Int) throws {
    let pixels = points * scale
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Could not render the \(pixels) pixel app icon")
    }
    let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    context.clear(bounds)
    context.interpolationQuality = .high
    // The artwork itself has a small black safety margin around the neon frame.
    // Crop that margin so the frame fills the macOS icon mask edge to edge.
    let edgeScale: CGFloat = 1.17
    let bleed = (edgeScale - 1) / 2
    let artworkBounds = CGRect(x: -bounds.width * bleed, y: -bounds.height * bleed,
                               width: bounds.width * edgeScale, height: bounds.height * edgeScale)
    context.draw(sourceImage, in: artworkBounds)

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        fatalError("Could not encode the \(pixels) pixel app icon")
    }
    let suffix = scale == 2 ? "@2x" : ""
    try png.write(to: directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
}

for points in [16, 32, 128, 256, 512] {
    try render(points: points, scale: 1)
    try render(points: points, scale: 2)
}
