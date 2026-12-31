import AppKit
import CoreGraphics

/// Pre-renders high-DPI procedural sprites once and caches them for GPU CAEmitterLayer rendering.
/// Keeping textures compact avoids per-frame CPU drawing and keeps memory usage under a few hundred KB.
enum DynamicWeatherSprites {
    struct LeafSprite {
        let image: CGImage
        let displaySize: CGFloat
    }

    static let rainFar: CGImage = makeRaindrop(width: 2, height: 34, alpha: 0.24, tipGlow: false)
    static let rainMid: CGImage = makeRaindrop(width: 3, height: 56, alpha: 0.44, tipGlow: true)
    static let rainNear: CGImage = makeRaindrop(width: 5, height: 86, alpha: 0.28, tipGlow: true)

    static let snowFar: CGImage = makeSoftDisc(diameter: 8, coreAlpha: 0.50, innerStop: 0.42)
    static let snowMidPuff: CGImage = makeSoftDisc(diameter: 14, coreAlpha: 0.86, innerStop: 0.34)
    static let snowCrystal: CGImage = makeCrystalFlake(diameter: 22)
    static let snowNearBokeh: CGImage = makeSoftDisc(diameter: 38, coreAlpha: 0.34, innerStop: 0.16)

    // Delicate water sprites for building roof puddles, side-edge sliding beads, and micro-splashes.
    static let waterBead: CGImage = makeWaterBead(width: 8, height: 26)
    static let waterSplash: CGImage = makeSoftDisc(diameter: 8, coreAlpha: 0.72, innerStop: 0.30)
    static let waterPuddle: CGImage = makeWaterPuddle(width: 120, height: 14)

    static let autumnLeaves: [LeafSprite] = [
        LeafSprite(image: makeLeaf(kind: .maple, base: NSColor(red: 0.80, green: 0.23, blue: 0.15, alpha: 1),
                                   highlight: NSColor(red: 0.96, green: 0.46, blue: 0.24, alpha: 1)), displaySize: 22),
        LeafSprite(image: makeLeaf(kind: .maple, base: NSColor(red: 0.88, green: 0.39, blue: 0.12, alpha: 1),
                                   highlight: NSColor(red: 0.98, green: 0.66, blue: 0.28, alpha: 1)), displaySize: 20),
        LeafSprite(image: makeLeaf(kind: .oak, base: NSColor(red: 0.89, green: 0.58, blue: 0.15, alpha: 1),
                                   highlight: NSColor(red: 0.98, green: 0.80, blue: 0.35, alpha: 1)), displaySize: 21),
        LeafSprite(image: makeLeaf(kind: .oak, base: NSColor(red: 0.72, green: 0.33, blue: 0.16, alpha: 1),
                                   highlight: NSColor(red: 0.90, green: 0.53, blue: 0.26, alpha: 1)), displaySize: 19),
        LeafSprite(image: makeLeaf(kind: .birch, base: NSColor(red: 0.88, green: 0.72, blue: 0.20, alpha: 1),
                                   highlight: NSColor(red: 0.98, green: 0.88, blue: 0.44, alpha: 1)), displaySize: 18),
        LeafSprite(image: makeLeaf(kind: .birch, base: NSColor(red: 0.58, green: 0.16, blue: 0.17, alpha: 1),
                                   highlight: NSColor(red: 0.84, green: 0.34, blue: 0.25, alpha: 1)), displaySize: 18)
    ]

    private enum LeafKind { case maple, oak, birch }

    private static func makeBitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        draw(ctx)
        return ctx.makeImage()!
    }

    private static func makeRaindrop(width: Int, height: Int, alpha: CGFloat, tipGlow: Bool) -> CGImage {
        let pad = 2
        let w = width + pad * 2
        return makeBitmap(width: w, height: height) { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let midX = CGFloat(w) / 2
            let h = CGFloat(height)
            // Standard CG image space: y=0 is bottom (rounded droplet tip), y=h is top (vanishing tail).
            let path = CGMutablePath()
            path.move(to: CGPoint(x: midX, y: h))
            path.addQuadCurve(to: CGPoint(x: midX - CGFloat(width) / 2, y: CGFloat(width) * 0.9),
                              control: CGPoint(x: midX - CGFloat(width) * 0.32, y: h * 0.42))
            path.addArc(center: CGPoint(x: midX, y: CGFloat(width) * 0.9),
                        radius: CGFloat(width) / 2,
                        startAngle: .pi, endAngle: 0, clockwise: false)
            path.addQuadCurve(to: CGPoint(x: midX, y: h),
                              control: CGPoint(x: midX + CGFloat(width) * 0.32, y: h * 0.42))
            path.closeSubpath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let colors = [
                NSColor(red: 0.88, green: 0.94, blue: 1.0, alpha: alpha).cgColor,
                NSColor(red: 0.78, green: 0.88, blue: 1.0, alpha: alpha * 0.52).cgColor,
                NSColor(red: 0.72, green: 0.84, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.35, 1.0]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: midX, y: 0), end: CGPoint(x: midX, y: h), options: [])
            }
            ctx.restoreGState()

            if tipGlow {
                let glowColors = [
                    NSColor(red: 0.95, green: 0.98, blue: 1.0, alpha: alpha * 0.85).cgColor,
                    NSColor(red: 0.82, green: 0.92, blue: 1.0, alpha: 0.0).cgColor
                ] as CFArray
                if let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0]) {
                    let center = CGPoint(x: midX, y: CGFloat(width) * 0.95)
                    ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: CGFloat(width) * 0.95, options: [])
                }
            }
        }
    }

    private static func makeSoftDisc(diameter: Int, coreAlpha: CGFloat, innerStop: CGFloat) -> CGImage {
        makeBitmap(width: diameter, height: diameter) { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let r = CGFloat(diameter) / 2
            let center = CGPoint(x: r, y: r)
            let midStop = max(0.32, min(0.65, innerStop + 0.25))
            let colors = [
                NSColor(red: 0.97, green: 0.99, blue: 1.0, alpha: coreAlpha).cgColor,
                NSColor(red: 0.96, green: 0.98, blue: 1.0, alpha: coreAlpha * 0.88).cgColor,
                NSColor(red: 0.93, green: 0.97, blue: 1.0, alpha: coreAlpha * 0.34).cgColor,
                NSColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, innerStop * 0.9, midStop, 1.0]) {
                ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: r, options: [])
            }
        }
    }

    private static func makeCrystalFlake(diameter: Int) -> CGImage {
        makeBitmap(width: diameter, height: diameter) { ctx in
            let center = CGPoint(x: CGFloat(diameter) / 2, y: CGFloat(diameter) / 2)
            let arm = CGFloat(diameter) * 0.40
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 0.88).cgColor)
            ctx.setLineWidth(1.2)

            for i in 0..<6 {
                let angle = CGFloat(i) * (.pi / 3.0)
                ctx.saveGState()
                ctx.translateBy(x: center.x, y: center.y)
                ctx.rotate(by: angle)
                ctx.move(to: .zero)
                ctx.addLine(to: CGPoint(x: 0, y: arm))
                ctx.move(to: CGPoint(x: 0, y: arm * 0.56))
                ctx.addLine(to: CGPoint(x: -arm * 0.28, y: arm * 0.80))
                ctx.move(to: CGPoint(x: 0, y: arm * 0.56))
                ctx.addLine(to: CGPoint(x: arm * 0.28, y: arm * 0.80))
                ctx.strokePath()
                ctx.restoreGState()
            }

            ctx.setFillColor(NSColor(white: 1.0, alpha: 0.95).cgColor)
            ctx.fillEllipse(in: CGRect(x: center.x - 1.5, y: center.y - 1.5, width: 3.0, height: 3.0))
        }
    }

    private static func makeLeaf(kind: LeafKind, base: NSColor, highlight: NSColor) -> CGImage {
        let px = 64
        return makeBitmap(width: px, height: px) { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let s: CGFloat = 24
            ctx.translateBy(x: CGFloat(px) / 2, y: CGFloat(px) / 2)

            let path = CGMutablePath()
            switch kind {
            case .maple:
                path.move(to: CGPoint(x: 0, y: -s * 0.68))
                path.addLine(to: CGPoint(x: -s * 0.08, y: -s * 0.28))
                path.addLine(to: CGPoint(x: -s * 0.56, y: -s * 0.30))
                path.addQuadCurve(to: CGPoint(x: -s * 0.38, y: -s * 0.02), control: CGPoint(x: -s * 0.44, y: -s * 0.14))
                path.addLine(to: CGPoint(x: -s * 0.84, y: s * 0.18))
                path.addQuadCurve(to: CGPoint(x: -s * 0.34, y: s * 0.34), control: CGPoint(x: -s * 0.52, y: s * 0.22))
                path.addLine(to: CGPoint(x: -s * 0.44, y: s * 0.58))
                path.addQuadCurve(to: CGPoint(x: -s * 0.18, y: s * 0.48), control: CGPoint(x: -s * 0.30, y: s * 0.50))
                path.addLine(to: CGPoint(x: 0, y: s * 0.92))
                path.addLine(to: CGPoint(x: s * 0.18, y: s * 0.48))
                path.addQuadCurve(to: CGPoint(x: s * 0.44, y: s * 0.58), control: CGPoint(x: s * 0.30, y: s * 0.50))
                path.addLine(to: CGPoint(x: s * 0.34, y: s * 0.34))
                path.addQuadCurve(to: CGPoint(x: s * 0.84, y: s * 0.18), control: CGPoint(x: s * 0.52, y: s * 0.22))
                path.addLine(to: CGPoint(x: s * 0.38, y: -s * 0.02))
                path.addQuadCurve(to: CGPoint(x: s * 0.56, y: -s * 0.30), control: CGPoint(x: s * 0.44, y: -s * 0.14))
                path.addLine(to: CGPoint(x: s * 0.08, y: -s * 0.28))
                path.closeSubpath()
            case .oak:
                path.move(to: CGPoint(x: 0, y: -s * 0.68))
                path.addQuadCurve(to: CGPoint(x: -s * 0.40, y: -s * 0.32), control: CGPoint(x: -s * 0.28, y: -s * 0.56))
                path.addQuadCurve(to: CGPoint(x: -s * 0.32, y: -s * 0.06), control: CGPoint(x: -s * 0.56, y: -s * 0.16))
                path.addQuadCurve(to: CGPoint(x: -s * 0.54, y: s * 0.24), control: CGPoint(x: -s * 0.62, y: s * 0.08))
                path.addQuadCurve(to: CGPoint(x: -s * 0.28, y: s * 0.52), control: CGPoint(x: -s * 0.48, y: s * 0.44))
                path.addQuadCurve(to: CGPoint(x: 0, y: s * 0.86), control: CGPoint(x: -s * 0.18, y: s * 0.80))
                path.addQuadCurve(to: CGPoint(x: s * 0.28, y: s * 0.52), control: CGPoint(x: s * 0.18, y: s * 0.80))
                path.addQuadCurve(to: CGPoint(x: s * 0.54, y: s * 0.24), control: CGPoint(x: s * 0.48, y: s * 0.44))
                path.addQuadCurve(to: CGPoint(x: s * 0.32, y: -s * 0.06), control: CGPoint(x: s * 0.62, y: s * 0.08))
                path.addQuadCurve(to: CGPoint(x: s * 0.40, y: -s * 0.32), control: CGPoint(x: s * 0.56, y: -s * 0.16))
                path.addQuadCurve(to: CGPoint(x: 0, y: -s * 0.68), control: CGPoint(x: s * 0.28, y: -s * 0.56))
                path.closeSubpath()
            case .birch:
                path.move(to: CGPoint(x: 0, y: -s * 0.68))
                path.addQuadCurve(to: CGPoint(x: -s * 0.54, y: -s * 0.04), control: CGPoint(x: -s * 0.52, y: -s * 0.44))
                path.addQuadCurve(to: CGPoint(x: 0, y: s * 0.88), control: CGPoint(x: -s * 0.42, y: s * 0.48))
                path.addQuadCurve(to: CGPoint(x: s * 0.54, y: -s * 0.04), control: CGPoint(x: s * 0.42, y: s * 0.48))
                path.addQuadCurve(to: CGPoint(x: 0, y: -s * 0.68), control: CGPoint(x: s * 0.52, y: -s * 0.44))
                path.closeSubpath()
            }

            // Soft autumn gradient fill for organic richness.
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let colors = [highlight.cgColor, base.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: -s * 0.4, y: s * 0.8),
                    end: CGPoint(x: s * 0.4, y: -s * 0.6),
                    options: []
                )
            }
            ctx.restoreGState()

            // Delicate stem and midrib veins.
            ctx.setLineCap(.round)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.24).cgColor)
            ctx.setLineWidth(1.15)
            ctx.move(to: CGPoint(x: 0, y: -s * 0.96))
            ctx.addLine(to: CGPoint(x: 0, y: s * 0.70))
            ctx.strokePath()

            ctx.setLineWidth(0.75)
            ctx.move(to: CGPoint(x: 0, y: -s * 0.08))
            ctx.addLine(to: CGPoint(x: -s * 0.34, y: s * 0.16))
            ctx.move(to: CGPoint(x: 0, y: -s * 0.08))
            ctx.addLine(to: CGPoint(x: s * 0.34, y: s * 0.16))
            ctx.move(to: CGPoint(x: 0, y: s * 0.24))
            ctx.addLine(to: CGPoint(x: -s * 0.22, y: s * 0.44))
            ctx.move(to: CGPoint(x: 0, y: s * 0.24))
            ctx.addLine(to: CGPoint(x: s * 0.22, y: s * 0.44))
            ctx.strokePath()
        }
    }

    private static func makeWaterBead(width: Int, height: Int) -> CGImage {
        makeBitmap(width: width, height: height) { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let midX = CGFloat(width) / 2
            let h = CGFloat(height)
            let r = CGFloat(width) * 0.38
            // Teardrop bead: rounded heavy bottom, tapered glistening wet tail above.
            let path = CGMutablePath()
            path.move(to: CGPoint(x: midX, y: h - 1))
            path.addQuadCurve(to: CGPoint(x: midX - r, y: r + 1.5),
                              control: CGPoint(x: midX - r * 0.45, y: h * 0.45))
            path.addArc(center: CGPoint(x: midX, y: r + 1.5), radius: r, startAngle: .pi, endAngle: 0, clockwise: false)
            path.addQuadCurve(to: CGPoint(x: midX, y: h - 1),
                              control: CGPoint(x: midX + r * 0.45, y: h * 0.45))
            path.closeSubpath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let colors = [
                NSColor(red: 0.86, green: 0.94, blue: 1.0, alpha: 0.72).cgColor,
                NSColor(red: 0.72, green: 0.86, blue: 1.0, alpha: 0.34).cgColor,
                NSColor(red: 0.68, green: 0.84, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.42, 1.0]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: midX, y: 0), end: CGPoint(x: midX, y: h), options: [])
            }
            ctx.restoreGState()

            // Crisp micro-specular gleam inside the rounded droplet head.
            ctx.setFillColor(NSColor(white: 1.0, alpha: 0.78).cgColor)
            ctx.fillEllipse(in: CGRect(x: midX - r * 0.48, y: r * 0.9, width: 1.7, height: 2.3))
        }
    }

    private static func makeWaterPuddle(width: Int, height: Int) -> CGImage {
        makeBitmap(width: width, height: height) { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let w = CGFloat(width)
            let h = CGFloat(height)
            // Soft organic shallow meniscus dome tapering transparently to zero at both left/right edges (no hard bar!).
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 4, y: 1))
            path.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.56), control: CGPoint(x: w * 0.12, y: h * 0.52))
            path.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.48), control: CGPoint(x: w * 0.45, y: h * 0.68))
            path.addQuadCurve(to: CGPoint(x: w - 4, y: 1), control: CGPoint(x: w * 0.84, y: h * 0.58))
            path.closeSubpath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let colors = [
                NSColor(red: 0.74, green: 0.87, blue: 1.0, alpha: 0.0).cgColor,
                NSColor(red: 0.76, green: 0.88, blue: 1.0, alpha: 0.34).cgColor,
                NSColor(red: 0.84, green: 0.93, blue: 1.0, alpha: 0.42).cgColor,
                NSColor(red: 0.74, green: 0.87, blue: 1.0, alpha: 0.30).cgColor,
                NSColor(red: 0.74, green: 0.87, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.20, 0.50, 0.80, 1.0]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: 0), options: [])
            }
            ctx.restoreGState()

            // Subtle specular highlight arcs along the curved top meniscus.
            ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.38).cgColor)
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: w * 0.26, y: h * 0.42))
            ctx.addQuadCurve(to: CGPoint(x: w * 0.48, y: h * 0.47), control: CGPoint(x: w * 0.37, y: h * 0.56))
            ctx.strokePath()
        }
    }
}
