import Foundation

/// Ground coordinates are metres in the F07A USD: x runs right, y runs toward the door.
/// The renderer converts this Z-up floor plan to RealityKit's Y-up coordinates.
struct FloorSevenTourMovement: Equatable {
    private(set) var position = SIMD2<Float>(0, -7.5)
    private(set) var yaw: Float = 0
    private(set) var pitch: Float = 0
    static let eyeHeight: Float = 1.65
    static let maximumPitch: Float = .pi / 5
    static let speed: Float = 2.9
    private static let clearance: Float = 0.40

    struct Footprint {
        let x: ClosedRange<Float>
        let y: ClosedRange<Float>

        init(_ x: ClosedRange<Float>, _ y: ClosedRange<Float>) {
            self.x = x
            self.y = y
        }

        func intersectsWalker(at point: SIMD2<Float>) -> Bool {
            let nearestX = min(max(point.x, x.lowerBound), x.upperBound)
            let nearestY = min(max(point.y, y.lowerBound), y.upperBound)
            let dx = point.x - nearestX
            let dy = point.y - nearestY
            return dx * dx + dy * dy < clearance * clearance
        }
    }

    // Ground projections measured from the authored room. The outer edge stays
    // inside the wall ribs; the passage ends before the closed door at y=15.32.
    private static let obstacles = [
        Footprint(-11 ... -2, 11.75 ... 16.25),      // passage shoulders
        Footprint(2 ... 11, 11.75 ... 16.25),
        Footprint(-2.7 ... 2.7, -2.85 ... 0.65),     // input platform
        Footprint(-1.6 ... 1.6, 3.46 ... 6.74),      // central marking instrument
        Footprint(-2.81 ... -1.99, 4.69 ... 5.51),   // paired beacons
        Footprint(1.99 ... 2.81, 4.69 ... 5.51),
        Footprint(-5.50 ... -3.90, 3.85 ... 7.35),   // partitions, console and bench
        Footprint(4.80 ... 6.40, 3.95 ... 7.45),
        Footprint(6.29 ... 8.91, 4.70 ... 6.50),
        Footprint(-7.75 ... -5.05, 2.95 ... 5.45),
        Footprint(-4.44 ... -2.76, 7.95 ... 9.65),   // theodolite and reference
        Footprint(2.23 ... 4.17, 10.29 ... 11.51),
        Footprint(-10.38 ... -8.22, 7.92 ... 9.68),
        Footprint(-6.92 ... -3.28, 10.85 ... 11.55),
        Footprint(4.88 ... 8.12, 9.81 ... 11.59),
        Footprint(-10.56 ... -8.84, -7.27 ... -4.13),
        Footprint(8.84 ... 10.56, -7.27 ... -4.13),
        Footprint(-9.05 ... -6.35, -1.10 ... 0.90),  // crate, rail, spool and side gate
        Footprint(-10.31 ... -7.89, 1.04 ... 2.96),
        Footprint(6.81 ... 9.19, -0.70 ... 1.70),
        Footprint(9.03 ... 11.17, -1.73 ... 1.73)
    ]

    static func canStand(at point: SIMD2<Float>) -> Bool {
        (-10.05 ... 10.05).contains(point.x)
            && (-8.50 ... 14.86).contains(point.y)
            && !obstacles.contains { $0.intersectsWalker(at: point) }
    }

    mutating func look(horizontal: Float, vertical: Float) {
        guard horizontal.isFinite, vertical.isFinite else { return }
        yaw = atan2(sin(yaw + horizontal), cos(yaw + horizontal))
        pitch = min(max(pitch + vertical, -Self.maximumPitch), Self.maximumPitch)
    }

    /// Resolving each axis independently lets a diagonal input slide along walls.
    mutating func advance(stick: SIMD2<Float>, elapsed: TimeInterval) {
        guard elapsed.isFinite, elapsed > 0, stick.x.isFinite, stick.y.isFinite else { return }
        let magnitude = hypot(stick.x, stick.y)
        guard magnitude > 0 else { return }
        let input = stick / max(1, magnitude)
        let forward = SIMD2<Float>(sin(yaw), cos(yaw))
        let right = SIMD2<Float>(forward.y, -forward.x)
        let delta = (right * input.x + forward * input.y)
            * (Self.speed * Float(min(elapsed, 0.10)))
        // A slow rendering frame cannot jump over even a thin prop or a corner.
        let steps = max(1, Int(ceil(hypot(delta.x, delta.y) / 0.06)))
        let step = delta / Float(steps)
        for _ in 0..<steps {
            let candidateX = SIMD2<Float>(position.x + step.x, position.y)
            if Self.canStand(at: candidateX) { position = candidateX }
            let candidateY = SIMD2<Float>(position.x, position.y + step.y)
            if Self.canStand(at: candidateY) { position = candidateY }
        }
    }
}

#if DEBUG
extension FloorSevenTourMovement {
    /// Exercise the same collision steps as a held joystick before capturing a QA view.
    static func preview(_ viewpoint: String) -> Self {
        var pose = Self()
        func walk(_ direction: SIMD2<Float>, metres: Float) {
            for _ in 0..<Int(ceil(metres / (speed / 60))) {
                pose.advance(stick: direction, elapsed: 1.0 / 60)
            }
        }
        switch viewpoint {
        case "left", "right":
            let side: Float = viewpoint == "left" ? -1 : 1
            walk([0, -1], metres: 2)
            walk([side, 0], metres: 15)
            pose.look(horizontal: -side * .pi / 3, vertical: 0)
        case "diagonal":
            walk([1, -1], metres: 25)
            pose.look(horizontal: .pi * 0.75, vertical: 0)
        case "pitch-up", "pitch-down":
            walk([-1, 0], metres: 3.5)
            walk([0, 1], metres: 7.5)
            pose.look(horizontal: -.pi / 4, vertical: viewpoint == "pitch-up" ? .pi : -.pi)
        case "back":
            walk([1, 0], metres: 3.5)
            walk([0, 1], metres: 9)
            pose.look(horizontal: .pi, vertical: 0)
        case "door":
            walk([1, 0], metres: 3.5)
            walk([0, 1], metres: 16.5)
            walk([-1, 0], metres: 3.5)
            walk([0, 1], metres: 12)
        default:
            break
        }
        return pose
    }
}
#endif
