import AppKit
import Combine
import CoreGraphics
import IOKit.ps
import SwiftUI

enum DynamicWeatherRenderer {
    static let leafColors: [NSColor] = [
        NSColor(red: 0.86, green: 0.26, blue: 0.16, alpha: 1.0), // Crimson maple
        NSColor(red: 0.94, green: 0.44, blue: 0.15, alpha: 1.0), // Burnt orange
        NSColor(red: 0.96, green: 0.66, blue: 0.18, alpha: 1.0), // Marigold amber
        NSColor(red: 0.92, green: 0.78, blue: 0.26, alpha: 1.0), // Golden ochre
        NSColor(red: 0.78, green: 0.36, blue: 0.18, alpha: 1.0), // Copper russet
        NSColor(red: 0.66, green: 0.18, blue: 0.19, alpha: 1.0)  // Deep burgundy
    ]

    static func draw(
        in ctx: CGContext,
        size: CGSize,
        simulation: DynamicWeatherSimulation,
        mix: DynamicWeatherMix,
        focusedCutout: CGRect?,
        clipActiveWindow: Bool
    ) {
        let fade = CGFloat(simulation.fade)
        guard fade > 0.005 else { return }

        ctx.saveGState()

        // 1. In Behind Active Window mode, punch out the interior of the focused window while
        // preserving its top 2 pt rim so snow, rain ripples, and leaves gather naturally on top.
        if clipActiveWindow, let cutout = focusedCutout {
            let interior = CGRect(
                x: cutout.minX,
                y: cutout.minY + 2,
                width: cutout.width,
                height: max(0, cutout.height - 2)
            )
            if interior.width > 0 && interior.height > 0 {
                let outer = CGRect(origin: .zero, size: size)
                ctx.addRect(outer)
                ctx.addPath(CGPath(roundedRect: interior, cornerWidth: 10, cornerHeight: 10, transform: nil))
                ctx.clip(using: .evenOdd)
            }
        }

        // 2. Sunlight volumetric god rays (backmost atmospheric layer).
        if mix.sunlight > 0.01 {
            drawSunlight(in: ctx, size: size, intensity: mix.sunlight, time: simulation.elapsedTime, fade: fade)
        }

        // 3. Soft drifting atmospheric fog bands.
        if mix.fog > 0.01 {
            drawFog(in: ctx, size: size, intensity: mix.fog, time: simulation.elapsedTime, wind: mix.wind, fade: fade)
        }

        // 4. Translucent wind streak wisps at stronger breezes.
        if !simulation.windWisps.isEmpty {
            drawWindWisps(in: ctx, wisps: simulation.windWisps, fade: fade)
        }

        // 5. Dust motes illuminated inside sunbeams.
        if !simulation.dustMotes.isEmpty {
            drawSunMotes(in: ctx, motes: simulation.dustMotes, time: simulation.elapsedTime, fade: fade)
        }

        // 6. Rain streaks (far -> near).
        if !simulation.rainDrops.isEmpty {
            drawRain(in: ctx, drops: simulation.rainDrops, windX: simulation.currentWindX, fade: fade)
        }

        // 7. Snowflakes (far -> mid).
        if !simulation.snowFlakes.isEmpty {
            drawSnow(in: ctx, flakes: simulation.snowFlakes, includeNearBokeh: false, fade: fade)
        }

        // 8. Window top-edge accumulation & splashes (drawn UNCLIPPED along the top rim).
        ctx.restoreGState()
        ctx.saveGState()

        if !simulation.shelves.isEmpty {
            for acc in simulation.shelves.values {
                if acc.wetLevel > 0.02 {
                    drawWetRim(in: ctx, shelf: acc.shelf, wetLevel: acc.wetLevel, time: simulation.elapsedTime, fade: fade)
                }
                if acc.snowHeights.contains(where: { $0 > 0.25 }) {
                    drawSnowDrift(in: ctx, shelf: acc.shelf, heights: acc.snowHeights, fade: fade)
                }
                if !acc.settledLeaves.isEmpty {
                    for leaf in acc.settledLeaves {
                        let x = CGFloat(Double(acc.shelf.minX) + leaf.offsetX)
                        let y = acc.shelf.topY - CGFloat(leaf.size * 0.20)
                        ctx.saveGState()
                        ctx.translateBy(x: x, y: y)
                        ctx.rotate(by: CGFloat(leaf.angle))
                        drawLeafShape(in: ctx, kind: leaf.kind, size: CGFloat(leaf.size),
                                      color: leafColors[leaf.colorIndex % leafColors.count],
                                      alpha: 0.94 * fade, shadow: true)
                        ctx.restoreGState()
                    }
                }
            }
        }

        if !simulation.splashes.isEmpty {
            drawSplashes(in: ctx, splashes: simulation.splashes, fade: fade)
        }

        // Re-apply active window cutout for falling leaves & near bokeh flakes so focused text stays clear.
        ctx.restoreGState()
        ctx.saveGState()
        if clipActiveWindow, let cutout = focusedCutout {
            let interior = CGRect(
                x: cutout.minX,
                y: cutout.minY + 2,
                width: cutout.width,
                height: max(0, cutout.height - 2)
            )
            if interior.width > 0 && interior.height > 0 {
                let outer = CGRect(origin: .zero, size: size)
                ctx.addRect(outer)
                ctx.addPath(CGPath(roundedRect: interior, cornerWidth: 10, cornerHeight: 10, transform: nil))
                ctx.clip(using: .evenOdd)
            }
        }

        // 9. Falling autumn leaves with 3D-like horizontal tumble foreshortening.
        if !simulation.fallingLeaves.isEmpty {
            for leaf in simulation.fallingLeaves {
                let tumbleScale = max(0.20, abs(cos(leaf.tumblePhase)))
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(leaf.x), y: CGFloat(leaf.y))
                ctx.rotate(by: CGFloat(leaf.spinAngle))
                ctx.scaleBy(x: CGFloat(tumbleScale), y: 1.0)
                let color = leafColors[leaf.colorIndex % leafColors.count]
                let alpha = min(0.95, 0.72 + leaf.depth * 0.14) * Double(fade)
                drawLeafShape(in: ctx, kind: leaf.kind, size: CGFloat(leaf.size),
                              color: color, alpha: CGFloat(alpha), shadow: false)
                ctx.restoreGState()
            }
        }

        // 10. Near-camera blurred bokeh snowflakes.
        if !simulation.snowFlakes.isEmpty {
            drawSnow(in: ctx, flakes: simulation.snowFlakes, includeNearBokeh: true, fade: fade)
        }

        ctx.restoreGState()
    }

    private static func drawSunlight(in ctx: CGContext, size: CGSize, intensity: Double, time: Double, fade: CGFloat) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let baseAlpha = CGFloat(intensity) * fade

        // Soft warm upper glow originating around the camera notch.
        let glowColors = [
            NSColor(red: 1.0, green: 0.88, blue: 0.58, alpha: 0.30 * baseAlpha).cgColor,
            NSColor(red: 1.0, green: 0.82, blue: 0.44, alpha: 0.11 * baseAlpha).cgColor,
            NSColor(red: 1.0, green: 0.80, blue: 0.40, alpha: 0.0).cgColor
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.42, 1.0]) {
            let center = CGPoint(x: size.width * 0.5, y: -size.height * 0.06)
            ctx.drawRadialGradient(
                gradient,
                startCenter: center, startRadius: 12,
                endCenter: center, endRadius: max(size.width, size.height) * 0.78,
                options: [.drawsAfterEndLocation]
            )
        }

        // Softly feathered volumetric sunbeams (horizontal fade across each beam eliminates hard polygon edges).
        let beams: [(topX: CGFloat, halfWidth: CGFloat, angle: CGFloat, lengthFrac: CGFloat, weight: CGFloat, phase: Double)] = [
            (0.24, 92, 0.30, 0.96, 0.13, 0.0),
            (0.39, 138, 0.28, 1.08, 0.16, 1.3),
            (0.51, 165, 0.25, 1.12, 0.18, 2.5),
            (0.63, 120, 0.27, 1.04, 0.13, 3.8),
            (0.76, 86, 0.31, 0.92, 0.09, 5.0)
        ]

        ctx.saveGState()
        ctx.setBlendMode(.screen)
        for beam in beams {
            let shimmer = 0.78 + 0.22 * sin(time * 0.42 + beam.phase)
            let peak = beam.weight * CGFloat(shimmer) * baseAlpha
            let originX = size.width * beam.topX
            let length = size.height * beam.lengthFrac

            // One seamless feathered beam masked vertically — zero diagonal band seams.
            ctx.saveGState()
            ctx.translateBy(x: originX, y: -24)
            ctx.rotate(by: -beam.angle)
            let hw = beam.halfWidth * 1.25
            let beamRect = CGRect(x: -hw, y: 0, width: hw * 2, height: length)
            let rayColors = [
                NSColor(red: 1.0, green: 0.90, blue: 0.60, alpha: 0.0).cgColor,
                NSColor(red: 1.0, green: 0.90, blue: 0.62, alpha: peak * 0.42).cgColor,
                NSColor(red: 1.0, green: 0.93, blue: 0.68, alpha: peak).cgColor,
                NSColor(red: 1.0, green: 0.90, blue: 0.62, alpha: peak * 0.42).cgColor,
                NSColor(red: 1.0, green: 0.90, blue: 0.60, alpha: 0.0).cgColor
            ] as CFArray
            if let maskCtx = CGContext(
                data: nil, width: 1, height: 64, bitsPerComponent: 8, bytesPerRow: 1,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ), let hGrad = CGGradient(colorsSpace: colorSpace, colors: rayColors, locations: [0.0, 0.24, 0.5, 0.76, 1.0]) {
                let ptr = maskCtx.data!.assumingMemoryBound(to: UInt8.self)
                for row in 0..<64 {
                    let t = Double(row) / 63.0
                    let v = pow(t, 1.55)
                    ptr[row] = UInt8(max(0, min(255, (v * 255.0).rounded())))
                }
                if let maskImage = maskCtx.makeImage() {
                    ctx.clip(to: beamRect, mask: maskImage)
                    ctx.drawLinearGradient(hGrad,
                                           start: CGPoint(x: -hw, y: 0),
                                           end: CGPoint(x: hw, y: 0),
                                           options: [])
                }
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func drawFog(in ctx: CGContext, size: CGSize, intensity: Double, time: Double, wind: Double, fade: CGFloat) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let baseAlpha = CGFloat(intensity) * fade

        // Subtle atmospheric veil from the top edge.
        let veilColors = [
            NSColor(red: 0.78, green: 0.83, blue: 0.88, alpha: 0.20 * baseAlpha).cgColor,
            NSColor(red: 0.74, green: 0.80, blue: 0.86, alpha: 0.09 * baseAlpha).cgColor,
            NSColor(red: 0.72, green: 0.78, blue: 0.85, alpha: 0.0).cgColor
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: veilColors, locations: [0.0, 0.38, 1.0]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height * 0.62), options: [])
        }

        // Drifting layered mist ellipses.
        let speed = 12.0 + wind * 26.0
        let puffs: [(yFrac: CGFloat, wFrac: CGFloat, hFrac: CGFloat, alpha: CGFloat, offset: Double)] = [
            (0.18, 0.62, 0.34, 0.14, 0.0),
            (0.36, 0.70, 0.36, 0.11, 420.0),
            (0.76, 0.74, 0.38, 0.13, 860.0),
            (0.92, 0.82, 0.34, 0.16, 210.0)
        ]
        for puff in puffs {
            let span = Double(size.width + 600)
            let rawX = (puff.offset + time * speed).truncatingRemainder(dividingBy: span) - 300
            let center = CGPoint(x: CGFloat(rawX), y: size.height * puff.yFrac + CGFloat(sin(time * 0.3 + puff.offset) * 14))
            let radius = max(size.width * puff.wFrac, size.height * puff.hFrac) * 0.55
            let puffColors = [
                NSColor(white: 0.86, alpha: puff.alpha * baseAlpha).cgColor,
                NSColor(white: 0.80, alpha: 0.0).cgColor
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: puffColors, locations: [0.0, 1.0]) {
                ctx.saveGState()
                ctx.translateBy(x: center.x, y: center.y)
                ctx.scaleBy(x: 1.5, y: 0.52)
                ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 8,
                                       endCenter: .zero, endRadius: radius, options: [])
                ctx.restoreGState()
            }
        }
    }

    private static func drawWindWisps(in ctx: CGContext, wisps: [DynamicWeatherSimulation.WindWisp], fade: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        for wisp in wisps {
            let path = CGMutablePath()
            let start = CGPoint(x: wisp.x, y: wisp.y)
            let end = CGPoint(x: wisp.x + wisp.length, y: wisp.y)
            let cp1 = CGPoint(x: wisp.x + wisp.length * 0.35, y: wisp.y + wisp.curve)
            let cp2 = CGPoint(x: wisp.x + wisp.length * 0.70, y: wisp.y - wisp.curve * 0.65)
            path.move(to: start)
            path.addCurve(to: end, control1: cp1, control2: cp2)
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(red: 0.88, green: 0.93, blue: 0.98, alpha: CGFloat(wisp.opacity) * fade).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawSunMotes(in ctx: CGContext, motes: [DynamicWeatherSimulation.SunMote],
                                     time: Double, fade: CGFloat) {
        ctx.saveGState()
        for mote in motes {
            let pulse = 0.6 + 0.4 * sin(time * 1.4 + mote.phase)
            let alpha = CGFloat(mote.opacity * pulse) * fade
            let rect = CGRect(x: mote.x - mote.radius, y: mote.y - mote.radius,
                              width: mote.radius * 2, height: mote.radius * 2)
            ctx.setFillColor(NSColor(red: 1.0, green: 0.94, blue: 0.74, alpha: alpha).cgColor)
            ctx.fillEllipse(in: rect)
        }
        ctx.restoreGState()
    }

    private static func drawRain(in ctx: CGContext, drops: [DynamicWeatherSimulation.RainDrop],
                                 windX: Double, fade: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        for drop in drops {
            let dx = windX * 0.92 * (0.55 + drop.depth * 0.45) * (drop.length / max(1, drop.speed))
            let tail = CGPoint(x: drop.x - dx, y: drop.y - drop.length)
            let mid = CGPoint(x: drop.x - dx * 0.38, y: drop.y - drop.length * 0.38)
            let head = CGPoint(x: drop.x, y: drop.y)
            let w = CGFloat(0.7 + drop.depth * 1.15)
            // Tapered streak: soft transparent tail leading into a brighter droplet head.
            ctx.move(to: tail)
            ctx.addLine(to: mid)
            ctx.setStrokeColor(NSColor(red: 0.72, green: 0.84, blue: 1.0, alpha: CGFloat(drop.opacity * 0.38) * fade).cgColor)
            ctx.setLineWidth(w * 0.72)
            ctx.strokePath()

            ctx.move(to: mid)
            ctx.addLine(to: head)
            ctx.setStrokeColor(NSColor(red: 0.82, green: 0.91, blue: 1.0, alpha: CGFloat(drop.opacity) * fade).cgColor)
            ctx.setLineWidth(w)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawWetRim(in ctx: CGContext, shelf: WeatherWindowShelf, wetLevel: Double,
                                   time: Double, fade: CGFloat) {
        let alpha = CGFloat(wetLevel * 0.58) * fade
        let rect = CGRect(x: shelf.minX, y: shelf.topY - 1.5, width: shelf.width, height: 3.0)
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(NSColor(red: 0.72, green: 0.86, blue: 1.0, alpha: alpha).cgColor)
        ctx.fillPath()

        // Delicate travelling shimmer along the wet window edge.
        let shimmerCount = max(1, Int(shelf.width / 160))
        for i in 0..<shimmerCount {
            let phase = (time * 0.55 + Double(i) * 0.37).truncatingRemainder(dividingBy: 1.0)
            let x = shelf.minX + CGFloat(phase) * shelf.width
            let r = CGRect(x: x - 14, y: shelf.topY - 1.0, width: 28, height: 2.0)
            ctx.setFillColor(NSColor(white: 1.0, alpha: alpha * 0.75 * CGFloat(sin(phase * .pi))).cgColor)
            ctx.fill(r)
        }
        ctx.restoreGState()
    }

    private static func drawSplashes(in ctx: CGContext, splashes: [DynamicWeatherSimulation.RainSplash], fade: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        for splash in splashes {
            let t = splash.age / splash.lifetime
            let alpha = CGFloat((1.0 - t) * 0.65) * fade
            guard alpha > 0.01 else { continue }
            let arcHeight = CGFloat(sin(t * .pi) * 5.5 * splash.scale)
            let d1x = CGFloat(splash.x + splash.vx1 * t * 0.25)
            let d2x = CGFloat(splash.x + splash.vx2 * t * 0.25)
            let dy = CGFloat(splash.y) - arcHeight
            ctx.setFillColor(NSColor(red: 0.82, green: 0.91, blue: 1.0, alpha: alpha).cgColor)
            ctx.fillEllipse(in: CGRect(x: d1x - 1.0, y: dy - 1.0, width: 2.0, height: 2.0))
            ctx.fillEllipse(in: CGRect(x: d2x - 1.0, y: dy - 1.0, width: 2.0, height: 2.0))

            // Subtle horizontal crown ripple on the surface.
            let rippleW = CGFloat((3.0 + t * 10.0) * splash.scale)
            ctx.setStrokeColor(NSColor(red: 0.80, green: 0.90, blue: 1.0, alpha: alpha * 0.75).cgColor)
            ctx.setLineWidth(0.9)
            ctx.stroke(CGRect(x: CGFloat(splash.x) - rippleW / 2, y: CGFloat(splash.y) - 0.5, width: rippleW, height: 1.0))
        }
        ctx.restoreGState()
    }

    private static func drawSnow(in ctx: CGContext, flakes: [DynamicWeatherSimulation.SnowFlake],
                                 includeNearBokeh: Bool, fade: CGFloat) {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        ctx.saveGState()
        for flake in flakes {
            let isNear = flake.depth == 2
            guard isNear == includeNearBokeh else { continue }
            let alpha = CGFloat(flake.opacity) * fade
            if isNear {
                // Soft out-of-focus bokeh circle for near-camera depth.
                let colors = [
                    NSColor(red: 0.96, green: 0.98, blue: 1.0, alpha: alpha * 0.85).cgColor,
                    NSColor(red: 0.92, green: 0.96, blue: 1.0, alpha: alpha * 0.28).cgColor,
                    NSColor(red: 0.90, green: 0.95, blue: 1.0, alpha: 0.0).cgColor
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.52, 1.0]) {
                    let center = CGPoint(x: flake.x, y: flake.y)
                    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: CGFloat(flake.radius), options: [])
                }
            } else {
                let rect = CGRect(x: flake.x - flake.radius, y: flake.y - flake.radius,
                                  width: flake.radius * 2, height: flake.radius * 2)
                ctx.setFillColor(NSColor(red: 0.95, green: 0.98, blue: 1.0, alpha: alpha).cgColor)
                ctx.fillEllipse(in: rect)
            }
        }
        ctx.restoreGState()
    }

    private static func drawSnowDrift(in ctx: CGContext, shelf: WeatherWindowShelf, heights: [Double], fade: CGFloat) {
        guard heights.count >= 2 else { return }
        let bucketW = CGFloat(DynamicWeatherSimulation.snowBucketWidth)
        let path = CGMutablePath()
        let baseY = shelf.topY + 1.0
        path.move(to: CGPoint(x: shelf.minX, y: baseY))

        for (index, h) in heights.enumerated() {
            let x = shelf.minX + CGFloat(index) * bucketW
            let clampedX = min(shelf.maxX, x)
            let y = shelf.topY - CGFloat(h)
            if index == 0 {
                path.addLine(to: CGPoint(x: clampedX, y: shelf.topY - CGFloat(h * 0.35)))
            } else {
                let prevX = shelf.minX + CGFloat(index - 1) * bucketW
                let prevY = shelf.topY - CGFloat(heights[index - 1])
                let midX = (prevX + clampedX) / 2
                let midY = (prevY + y) / 2
                path.addQuadCurve(to: CGPoint(x: midX, y: midY), control: CGPoint(x: prevX, y: prevY))
            }
        }
        path.addLine(to: CGPoint(x: shelf.maxX, y: baseY))
        path.closeSubpath()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let maxH = CGFloat(heights.max() ?? 4.0)
        let colors = [
            NSColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 0.94 * fade).cgColor,
            NSColor(red: 0.85, green: 0.91, blue: 0.98, alpha: 0.86 * fade).cgColor
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: shelf.minX, y: shelf.topY - maxH),
                end: CGPoint(x: shelf.minX, y: baseY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    private static func drawLeafShape(in ctx: CGContext, kind: DynamicWeatherSimulation.LeafKind,
                                      size: CGFloat, color: NSColor, alpha: CGFloat, shadow: Bool) {
        let path = CGMutablePath()
        switch kind {
        case .maple:
            // Classic stylized 5-lobed autumn maple silhouette.
            path.move(to: CGPoint(x: 0, y: size * 0.65))
            path.addLine(to: CGPoint(x: -size * 0.08, y: size * 0.25))
            path.addLine(to: CGPoint(x: -size * 0.52, y: size * 0.28))
            path.addLine(to: CGPoint(x: -size * 0.36, y: size * 0.02))
            path.addLine(to: CGPoint(x: -size * 0.72, y: -size * 0.14))
            path.addLine(to: CGPoint(x: -size * 0.32, y: -size * 0.28))
            path.addLine(to: CGPoint(x: -size * 0.40, y: -size * 0.50))
            path.addLine(to: CGPoint(x: -size * 0.16, y: -size * 0.42))
            path.addLine(to: CGPoint(x: 0, y: -size * 0.82))
            path.addLine(to: CGPoint(x: size * 0.16, y: -size * 0.42))
            path.addLine(to: CGPoint(x: size * 0.40, y: -size * 0.50))
            path.addLine(to: CGPoint(x: size * 0.32, y: -size * 0.28))
            path.addLine(to: CGPoint(x: size * 0.72, y: -size * 0.14))
            path.addLine(to: CGPoint(x: size * 0.36, y: size * 0.02))
            path.addLine(to: CGPoint(x: size * 0.52, y: size * 0.28))
            path.addLine(to: CGPoint(x: size * 0.08, y: size * 0.25))
            path.closeSubpath()
        case .oak:
            path.move(to: CGPoint(x: 0, y: size * 0.62))
            path.addQuadCurve(to: CGPoint(x: -size * 0.36, y: size * 0.20), control: CGPoint(x: -size * 0.26, y: size * 0.42))
            path.addQuadCurve(to: CGPoint(x: -size * 0.42, y: -size * 0.16), control: CGPoint(x: -size * 0.58, y: 0.02 * size))
            path.addQuadCurve(to: CGPoint(x: 0, y: -size * 0.72), control: CGPoint(x: -size * 0.28, y: -size * 0.58))
            path.addQuadCurve(to: CGPoint(x: size * 0.42, y: -size * 0.16), control: CGPoint(x: size * 0.28, y: -size * 0.58))
            path.addQuadCurve(to: CGPoint(x: size * 0.36, y: size * 0.20), control: CGPoint(x: size * 0.58, y: 0.02 * size))
            path.addQuadCurve(to: CGPoint(x: 0, y: size * 0.62), control: CGPoint(x: size * 0.26, y: size * 0.42))
            path.closeSubpath()
        case .birch:
            path.move(to: CGPoint(x: 0, y: size * 0.62))
            path.addQuadCurve(to: CGPoint(x: -size * 0.44, y: 0), control: CGPoint(x: -size * 0.46, y: size * 0.32))
            path.addQuadCurve(to: CGPoint(x: 0, y: -size * 0.70), control: CGPoint(x: -size * 0.26, y: -size * 0.48))
            path.addQuadCurve(to: CGPoint(x: size * 0.44, y: 0), control: CGPoint(x: size * 0.26, y: -size * 0.48))
            path.addQuadCurve(to: CGPoint(x: 0, y: size * 0.62), control: CGPoint(x: size * 0.46, y: size * 0.32))
            path.closeSubpath()
        }

        if shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 2.5,
                          color: NSColor.black.withAlphaComponent(0.32 * alpha).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        } else {
            ctx.addPath(path)
            ctx.setFillColor(color.withAlphaComponent(alpha).cgColor)
            ctx.fillPath()
        }

        // Delicate central vein highlight.
        ctx.move(to: CGPoint(x: 0, y: size * 0.56))
        ctx.addLine(to: CGPoint(x: 0, y: -size * 0.52))
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.22 * alpha).cgColor)
        ctx.setLineWidth(0.7)
        ctx.strokePath()
    }
}

private final class DynamicWeatherCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    var simulation = DynamicWeatherSimulation()
    var mix = DynamicWeatherMix.zero
    var focusedCutout: CGRect?
    var clipActiveWindow = true

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        DynamicWeatherRenderer.draw(
            in: ctx,
            size: bounds.size,
            simulation: simulation,
            mix: mix,
            focusedCutout: focusedCutout,
            clipActiveWindow: clipActiveWindow
        )
    }
}

private final class DynamicWeatherWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DynamicWeatherOverlayController {
    private let store: DynamicWeatherStore
    private let activeScreenProvider: () -> NSScreen?

    private struct ScreenSurface {
        let screenID: CGDirectDisplayID
        let displayBounds: CGRect
        let window: DynamicWeatherWindow
        let canvas: DynamicWeatherCanvasView
        var snapshot = WeatherWindowSnapshot()
    }

    private var surfaces: [CGDirectDisplayID: ScreenSurface] = [:]
    private var configCancellable: AnyCancellable?
    private var mixCancellable: AnyCancellable?
    private var frameTimer: Timer?
    private var lastTickTime: TimeInterval = 0
    private var lastShelfScanTime: TimeInterval = 0
    private var lastPowerCheckTime: TimeInterval = 0
    private var lastPointerGlobal: NSPoint?
    private var pointerVelocity: CGVector = .zero
    private var onBattery = false
    private var currentFPS: Double = 0

    init(store: DynamicWeatherStore, activeScreenProvider: @escaping () -> NSScreen?) {
        self.store = store
        self.activeScreenProvider = activeScreenProvider
    }

    func start() {
        configCancellable = store.$configuration
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
        mixCancellable = store.$activeMix
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reconcile),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reconcile),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reconcile),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        reconcile()
    }

    func stop() {
        stopTimer()
        configCancellable = nil
        mixCancellable = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for surface in surfaces.values {
            surface.window.orderOut(nil)
        }
        surfaces.removeAll()
    }

    @objc func reconcile() {
        let config = store.configuration
        let batteryNow = Self.isRunningOnBattery()
        onBattery = batteryNow

        if config.enabled && config.pauseOnBattery && batteryNow {
            store.runtimePauseReason = "Paused on battery"
        } else if store.runtimePauseReason == "Paused on battery" {
            store.runtimePauseReason = nil
        }

        let mix = store.activeMix
        let shouldKeepRunning = config.enabled && !mix.isEmpty && store.runtimePauseReason == nil
        let hasActiveFade = surfaces.values.contains { $0.canvas.simulation.fade > 0.01 }

        guard shouldKeepRunning || hasActiveFade else {
            stopTimer()
            for surface in surfaces.values {
                surface.canvas.simulation.reset()
                surface.window.orderOut(nil)
            }
            surfaces.removeAll()
            return
        }

        let targetScreens = resolvedScreens(for: config.displays)
        let targetIDs = Set(targetScreens.compactMap { $0.displayID })

        // Tear down obsolete screen overlays.
        for id in Array(surfaces.keys) where !targetIDs.contains(id) {
            surfaces[id]?.window.orderOut(nil)
            surfaces.removeValue(forKey: id)
        }

        // Create or update overlays for target screens.
        for screen in targetScreens {
            guard let id = screen.displayID else { continue }
            let quartzBounds = CGDisplayBounds(id)
            if var surface = surfaces[id] {
                if surface.window.frame != screen.frame {
                    surface.window.setFrame(screen.frame, display: false)
                }
                applyWindowOptions(surface.window, config: config)
                surface = ScreenSurface(
                    screenID: id,
                    displayBounds: quartzBounds,
                    window: surface.window,
                    canvas: surface.canvas,
                    snapshot: surface.snapshot
                )
                surfaces[id] = surface
            } else {
                let window = DynamicWeatherWindow(
                    contentRect: screen.frame,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.hidesOnDeactivate = false
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                let canvas = DynamicWeatherCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
                canvas.autoresizingMask = [.width, .height]
                window.contentView = canvas
                applyWindowOptions(window, config: config)
                window.orderFrontRegardless()
                surfaces[id] = ScreenSurface(
                    screenID: id,
                    displayBounds: quartzBounds,
                    window: window,
                    canvas: canvas
                )
            }
        }

        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let budget = config.performance.resolvedBudget(onBattery: onBattery, lowPowerMode: lowPower)
        ensureTimer(fps: budget.fps)
    }

    private func applyWindowOptions(_ window: DynamicWeatherWindow, config: DynamicWeatherConfiguration) {
        let level: NSWindow.Level = switch config.layer {
        case .desktopOnly:
            NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .behindActiveWindow, .aboveWindows:
            NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        }
        if window.level != level { window.level = level }

        let fullscreenBehavior: NSWindow.CollectionBehavior = config.hideInFullscreen ? .fullScreenNone : .fullScreenAuxiliary
        let desiredBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary, fullscreenBehavior]
        if window.collectionBehavior != desiredBehavior {
            window.collectionBehavior = desiredBehavior
        }

        let sharing: NSWindow.SharingType = config.hideFromCapture ? .none : .readOnly
        if window.sharingType != sharing {
            window.sharingType = sharing
        }
    }

    private func resolvedScreens(for mode: DynamicWeatherDisplays) -> [NSScreen] {
        switch mode {
        case .allDisplays:
            NSScreen.screens
        case .activeDisplay:
            [activeScreenProvider() ?? NSScreen.main ?? NSScreen.screens.first].compactMap { $0 }
        }
    }

    private func ensureTimer(fps: Double) {
        if frameTimer != nil && abs(currentFPS - fps) < 0.5 { return }
        stopTimer()
        currentFPS = fps
        let interval = 1.0 / max(12.0, fps)
        lastTickTime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopTimer() {
        frameTimer?.invalidate()
        frameTimer = nil
        currentFPS = 0
        lastPointerGlobal = nil
        pointerVelocity = .zero
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastTickTime
        lastTickTime = now

        // Re-check battery state every 15 seconds while active.
        if now - lastPowerCheckTime >= 15.0 {
            lastPowerCheckTime = now
            let batteryNow = Self.isRunningOnBattery()
            if batteryNow != onBattery {
                onBattery = batteryNow
                reconcile()
                return
            }
        }

        let config = store.configuration
        let effectiveMix = store.runtimePauseReason == nil ? store.activeMix : .zero
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let budget = config.performance.resolvedBudget(
            onBattery: onBattery,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        let needsWindowScan = config.settleOnWindows || config.layer == .behindActiveWindow || config.hideInFullscreen
        let scanInterval = onBattery ? 0.20 : 0.10
        let shouldScan = needsWindowScan && (now - lastShelfScanTime >= scanInterval)
        if shouldScan {
            lastShelfScanTime = now
        }

        let focusedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let finderPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier

        // Sample pointer position without requesting Accessibility or global input monitoring.
        let globalPointer: NSPoint? = (config.cursorInteraction && (effectiveMix.snow > 0.01 || effectiveMix.leaves > 0.01))
            ? NSEvent.mouseLocation
            : nil
        if let globalPointer {
            if let prev = lastPointerGlobal, dt > 0.001 {
                let rawDX = (globalPointer.x - prev.x) / dt
                let rawDY = (prev.y - globalPointer.y) / dt // flip Y for top-left space
                pointerVelocity = CGVector(dx: max(-600, min(600, rawDX)), dy: max(-600, min(600, rawDY)))
            } else {
                pointerVelocity = .zero
            }
            lastPointerGlobal = globalPointer
        } else {
            lastPointerGlobal = nil
            pointerVelocity = .zero
        }

        var anyVisibleContent = false
        for id in Array(surfaces.keys) {
            guard var surface = surfaces[id] else { continue }
            if shouldScan {
                surface.snapshot = WeatherWindowScanner.scan(
                    displayBounds: surface.displayBounds,
                    focusedPID: focusedPID,
                    finderPID: finderPID
                )
                surfaces[id] = surface
            }

            let screenMix = (config.hideInFullscreen && surface.snapshot.hasFullscreenApp) ? .zero : effectiveMix
            let localPointer: CGPoint? = globalPointer.flatMap { gp in
                let wf = surface.window.frame
                guard wf.contains(gp) else { return nil }
                return CGPoint(x: gp.x - wf.minX, y: wf.maxY - gp.y)
            }

            surface.canvas.mix = screenMix
            surface.canvas.focusedCutout = surface.snapshot.focusedCutout
            surface.canvas.clipActiveWindow = (config.layer == .behindActiveWindow)
            surface.canvas.simulation.step(
                dt: dt,
                mix: screenMix,
                size: surface.canvas.bounds.size,
                visibleShelves: surface.snapshot.shelves,
                pointer: localPointer,
                pointerVelocity: pointerVelocity,
                settleOnWindows: config.settleOnWindows,
                cursorInteraction: config.cursorInteraction,
                nearCameraDepth: config.nearCameraDepth,
                particleScale: budget.particleScale,
                reduceMotion: reduceMotion
            )
            if surface.canvas.simulation.fade > 0.01 || !screenMix.isEmpty {
                anyVisibleContent = true
            }
            surface.canvas.needsDisplay = true
        }

        if !anyVisibleContent && (!config.enabled || store.activeMix.isEmpty || store.runtimePauseReason != nil) {
            stopTimer()
            for surface in surfaces.values {
                surface.window.orderOut(nil)
            }
            surfaces.removeAll()
        }
    }

    private static func isRunningOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
