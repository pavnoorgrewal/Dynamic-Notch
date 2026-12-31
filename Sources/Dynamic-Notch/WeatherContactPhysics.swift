import CoreGraphics

struct WeatherRoofImpact: Equatable {
    let windowID: Int
    let point: CGPoint
}

enum WeatherContactPhysics {
    static func firstImpact(from previous: CGPoint, to next: CGPoint,
                            on buildings: [WeatherBuilding]) -> WeatherRoofImpact? {
        let fall = previous.y - next.y
        guard fall > 0 else { return nil }
        var earliest: CGFloat = 2
        var hit: WeatherRoofImpact?
        for building in buildings {
            let time = (previous.y - building.topY) / fall
            guard time >= 0, time <= 1, time < earliest else { continue }
            let x = previous.x + (next.x - previous.x) * time
            guard building.visibleRoofSpans.contains(where: { $0.contains(x) }) else { continue }
            hit = WeatherRoofImpact(windowID: building.windowID, point: CGPoint(x: x, y: building.topY))
            earliest = time
        }
        return hit
    }
}

struct WeatherRoofDeposit: Equatable {
    static let binCount = 24

    // Position is relative to the window, so neither moving it nor changing z-order recreates the deposit.
    private(set) var levels = Array(repeating: CGFloat.zero, count: Self.binCount)
    private(set) var total: CGFloat = 0

    static func fraction(at index: Int) -> CGFloat { (CGFloat(index) + 0.5) / CGFloat(binCount) }

    mutating func collect(_ amount: CGFloat, at fraction: CGFloat) {
        let center = Int(min(0.999, max(0, fraction)) * CGFloat(Self.binCount))
        for index in max(0, center - 1)...min(Self.binCount - 1, center + 1) {
            let next = min(1, levels[index] + amount * (index == center ? 1 : 0.26))
            total += next - levels[index]
            levels[index] = next
        }
    }

    mutating func take(at index: Int, limit: CGFloat) -> CGFloat {
        let removed = min(levels[index], limit)
        levels[index] -= removed
        total = max(0, total - removed)
        return removed
    }

    mutating func drainRain(wind: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard total > 0.002 else { return (0, 0) }
        let ridge = min(0.8, max(0.2, 0.5 - wind * 0.26))
        var next = levels
        var left: CGFloat = 0
        var right: CGFloat = 0
        for index in levels.indices {
            let amount = levels[index]
            let flow = amount * 0.35
            next[index] -= flow + amount * 0.035
            let target = index + (Self.fraction(at: index) < ridge ? -1 : 1)
            if levels.indices.contains(target) {
                next[target] += flow
            } else if target < 0 {
                left += flow
            } else {
                right += flow
            }
        }
        levels = next.map { min(1, max(0, $0)) }
        total = levels.reduce(0, +)
        return (left, right)
    }

    func level(at fraction: CGFloat) -> CGFloat {
        let index = min(CGFloat(Self.binCount - 1), max(0, fraction * CGFloat(Self.binCount) - 0.5))
        let lower = Int(index)
        let upper = min(Self.binCount - 1, lower + 1)
        return levels[lower] + (levels[upper] - levels[lower]) * (index - CGFloat(lower))
    }
}

struct WeatherWindowMotion {
    private var sampledAt: Double
    private var sampledVelocity = CGVector.zero

    init(at time: Double) { sampledAt = time }

    func velocity(at time: Double) -> CGVector {
        let damping = exp(-max(0, time - sampledAt - 0.055) / 0.16)
        return CGVector(dx: sampledVelocity.dx * damping, dy: sampledVelocity.dy * damping)
    }

    /// Returns the direction of a brisk reversal or stop, when the settled snow can slip.
    mutating func move(from previous: CGRect, to next: CGRect, at time: Double) -> CGFloat? {
        let dx = next.minX - previous.minX
        let dy = next.maxY - previous.maxY
        guard abs(dx) > 0.25 || abs(dy) > 0.25 || previous.size != next.size else { return nil }
        guard abs(next.width - previous.width) <= 2, abs(next.height - previous.height) <= 2,
              hypot(dx, dy) <= 95 else {
            sampledVelocity = .zero
            sampledAt = time
            return nil
        }
        let before = velocity(at: time)
        let elapsed = min(0.12, max(1.0 / 60, time - sampledAt))
        let targetX = max(-650, min(650, dx / elapsed))
        let targetY = max(-520, min(520, dy / elapsed))
        sampledVelocity = CGVector(dx: before.dx * 0.35 + targetX * 0.65,
                                   dy: before.dy * 0.35 + targetY * 0.65)
        sampledAt = time
        let change = before.dx - targetX
        guard abs(before.dx) > 200, abs(change) > 360, abs(before.dx) > abs(before.dy) * 0.7 else {
            return nil
        }
        return change > 0 ? 1 : -1
    }
}

struct WeatherEdgeFlow {
    var distance: CGFloat = 0
    private(set) var speed: CGFloat
    private(set) var age = 0.0
    let amount: CGFloat

    init(amount: CGFloat, speed: CGFloat) {
        self.amount = amount
        self.speed = speed
    }

    mutating func advance(seconds: Double, windowVelocity: CGVector) {
        age += seconds
        let terminal = 135 + amount * 310
        let target = max(45, terminal + windowVelocity.dy * 0.24)
        let drag: CGFloat = 2.0
        let damping = exp(-drag * seconds)
        distance += target * seconds + (speed - target) * (1 - damping) / drag
        speed = target + (speed - target) * damping
    }
}

enum WeatherReleaseMaterial: Equatable {
    case water, snow

    var lifetime: Double { self == .water ? 1.15 : 2.7 }
}

struct WeatherReleasedMotion {
    let material: WeatherReleaseMaterial
    private let fallScale: CGFloat
    var point: CGPoint
    private(set) var velocity: CGVector
    private(set) var age: Double

    init(material: WeatherReleaseMaterial, point: CGPoint, velocity: CGVector, delay: Double = 0,
         fallScale: CGFloat = 1) {
        self.material = material
        self.fallScale = fallScale
        self.point = point
        self.velocity = velocity
        self.age = -delay
    }

    var isVisible: Bool { age >= 0 }
    var expired: Bool { age >= material.lifetime }

    var opacity: Double {
        guard isVisible else { return 0 }
        let fadeFrom = material.lifetime * 0.72
        return max(0, min(1, (material.lifetime - age) / (material.lifetime - fadeFrom)))
    }

    mutating func advance(seconds: Double, wind: CGFloat) {
        age += seconds
        guard isVisible else { return }
        let dt = min(age, seconds)
        let water = material == .water
        let resistance = water ? 1.45 : 2.0
        let terminal = CGVector(dx: wind * (water ? 38 : 61),
                                dy: water ? -620 : -132 * fallScale)
        let damping = exp(-resistance * dt)
        let distanceFactor = (1 - damping) / resistance
        point.x += terminal.dx * dt + (velocity.dx - terminal.dx) * distanceFactor
        point.y += terminal.dy * dt + (velocity.dy - terminal.dy) * distanceFactor
        velocity = CGVector(dx: terminal.dx + (velocity.dx - terminal.dx) * damping,
                            dy: terminal.dy + (velocity.dy - terminal.dy) * damping)
    }
}
