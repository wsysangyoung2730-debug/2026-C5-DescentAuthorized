import Foundation

enum FloorSevenTourRoom: String, CaseIterable, Identifiable {
    case residual
    case boss

    var id: Self { self }

    #if DEBUG
    static var qaLaunchRoom: Self {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "-tour-qa-room"),
              arguments.indices.contains(flag + 1) else { return .residual }
        return Self(rawValue: arguments[flag + 1]) ?? .residual
    }
    #endif
}

/// Ground coordinates are metres in the F07 USDs: x runs right, y runs into the room.
/// The renderer converts this Z-up floor plan to RealityKit's Y-up coordinates.
struct FloorSevenTourMovement: Equatable {
    let room: FloorSevenTourRoom
    private(set) var position: SIMD2<Float>

    init(room: FloorSevenTourRoom = .residual) {
        self.room = room
        position = [0, room == .boss ? -7.8 : -7.5]
    }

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
    private static let residualObstacles = [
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

    // z=0 ground-level fixtures measured from floor07_coordinate_administrator.
    // The overhead gantries and the elevated galleries leave the floor underneath open.
    private static let bossObstacles = [
        Footprint(-2.70 ... 2.70, -2.85 ... 0.65),   // input platform
        Footprint(-4.02 ... 3.98, 5.10 ... 12.56),   // boss stage
        Footprint(-2.80 ... 2.80, 12.61 ... 18.19),  // gyroscopic anchor
        Footprint(-4.15 ... 4.15, 17.88 ... 18.72),  // reference gate
        Footprint(-6.76 ... -3.04, 14.26 ... 17.94), // calibration gantries
        Footprint(3.04 ... 6.76, 14.26 ... 17.94),
        Footprint(-7.15 ... -4.25, 8.04 ... 9.36),   // phase prisms
        Footprint(5.04 ... 6.36, 7.25 ... 10.15),
        Footprint(-6.76 ... -4.64, 5.63 ... 6.97),   // axis totems
        Footprint(4.64 ... 6.76, 5.63 ... 6.97),
        Footprint(-10.90 ... -8.50, -6.54 ... -2.52), // gallery stairs
        Footprint(8.50 ... 10.90, -6.54 ... -2.52),
        Footprint(-10.31 ... -9.09, -8.70 ... -6.50), // entrance cabinets
        Footprint(9.09 ... 10.31, -8.70 ... -6.50),
        Footprint(-11.04 ... -9.76, -1.17 ... 0.57),  // side survey rack
        Footprint(-11.13 ... -9.67, 2.90 ... 5.10),   // sample crate
        Footprint(-8.70 ... -5.70, 0.84 ... 3.76),    // reward stand
        Footprint(9.25 ... 11.55, 0.75 ... 3.25),     // projector
        Footprint(9.45 ... 11.35, 5.37 ... 7.23),     // cable cart
        Footprint(-10.46 ... -8.14, 10.39 ... 12.01), // console
        Footprint(-10.52 ... -8.38, 16.02 ... 17.58), // rear rack
        Footprint(7.34 ... 9.36, 9.52 ... 11.90),     // descent pedestal
        Footprint(7.65 ... 9.05, 12.13 ... 13.47),    // descent stele
        Footprint(10.28 ... 11.32, 13.28 ... 14.32),  // seal warning
        Footprint(6.37 ... 10.33, 15.73 ... 16.75)    // closed descent door
    ] + [-10.50, 10.50].flatMap { (x: Float) in
        [-2, 2, 6].map { (y: Float) in Footprint((x - 0.22)...(x + 0.22), (y - 0.30)...(y + 0.30)) }
    }

    static func canStand(at point: SIMD2<Float>, in room: FloorSevenTourRoom = .residual) -> Bool {
        let insideWalls: Bool
        let obstacles: [Footprint]
        switch room {
        case .residual:
            insideWalls = (-10.05 ... 10.05).contains(point.x) && (-8.50 ... 14.86).contains(point.y)
            obstacles = residualObstacles
        case .boss:
            // Inside the projecting wall rib feet and the front/rear wall faces.
            insideWalls = (-10.95 ... 10.95).contains(point.x) && (-8.60 ... 18.38).contains(point.y)
            obstacles = bossObstacles
        }
        return insideWalls && !obstacles.contains { $0.intersectsWalker(at: point) }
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
            if Self.canStand(at: candidateX, in: room) { position = candidateX }
            let candidateY = SIMD2<Float>(position.x, position.y + step.y)
            if Self.canStand(at: candidateY, in: room) { position = candidateY }
        }
    }
}

#if DEBUG
extension FloorSevenTourMovement {
    /// Exercise the same collision steps as a held joystick before capturing a QA view.
    static func preview(_ viewpoint: String, room: FloorSevenTourRoom = .residual) -> Self {
        var pose = Self(room: room)
        func walk(_ direction: SIMD2<Float>, metres: Float) {
            for _ in 0..<Int(ceil(metres / (speed / 60))) {
                pose.advance(stick: direction, elapsed: 1.0 / 60)
            }
        }
        if room == .boss && ["door", "diagonal"].contains(viewpoint) {
            // Take the clear eastern aisle and pass the stele before facing the door.
            walk([1, 0], metres: 7.65)
            walk([0, 1], metres: 16.1)
            walk([1, 0], metres: 2.08)
            walk([0, 1], metres: 6.50)
            if viewpoint == "door" {
                walk([-1, 0], metres: 1.42)
                walk([0, 1], metres: 3)
            } else {
                walk([1, 0], metres: 3)
                walk([1, 1], metres: 8)
                pose.look(horizontal: .pi / 4, vertical: 0)
            }
            return pose
        }
        if room == .boss && ["left", "right"].contains(viewpoint) {
            let side: Float = viewpoint == "left" ? -1 : 1
            // The entrance cabinets block a direct approach to the outer side walls.
            if viewpoint == "left" {
                walk([-1, 0], metres: 4.9)
                walk([0, 1], metres: 12.3)
                walk([-1, 0], metres: 2.76)
                walk([0, 1], metres: 4)
            } else {
                walk([1, 0], metres: 7.65)
                walk([0, 1], metres: 16.10)
            }
            walk([side, 0], metres: 7.5)
            pose.look(horizontal: -side * .pi / 2.8, vertical: 0)
            return pose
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
