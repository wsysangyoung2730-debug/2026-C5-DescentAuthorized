import Foundation

/// XY floor coordinates and Z elevations in metres, as authored in the USD rooms.
struct TourRect: Sendable {
    let minX: Float
    let minY: Float
    let maxX: Float
    let maxY: Float

    init(_ minX: Float, _ minY: Float, _ maxX: Float, _ maxY: Float) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    var center: SIMD2<Float> { [(minX + maxX) / 2, (minY + maxY) / 2] }

    func contains(_ point: SIMD2<Float>) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    func touches(_ point: SIMD2<Float>, radius: Float) -> Bool {
        let dx = max(minX - point.x, point.x - maxX, 0)
        let dy = max(minY - point.y, point.y - maxY, 0)
        return dx * dx + dy * dy < radius * radius
    }
}

final class TourGeometry: Decodable, Sendable {
    struct Blocker: Sendable {
        let area: TourRect
        let bottom: Float
        let top: Float
    }
    struct Platform: Sendable {
        let area: TourRect
        let height: Float
    }

    private struct Cell: Sendable {
        var blockers: [Int] = []
        var platforms: [Int] = []
    }

    /// Each room contains hundreds of measured wall/fixture boxes. Only the boxes
    /// within the walker radius of the current cell need narrow-phase checks.
    private struct Grid: Sendable {
        let area: TourRect
        let stride: Float
        let columns: Int
        let rows: Int
        var cells: [Cell]

        init(area: TourRect, blockers: [Blocker], platforms: [Platform]) {
            self.area = area
            let width = area.maxX - area.minX, depth = area.maxY - area.minY
            stride = max(2.0, max(width, depth) / 96)
            columns = max(1, Int(ceil(width / stride)))
            rows = max(1, Int(ceil(depth / stride)))
            cells = Array(repeating: Cell(), count: columns * rows)
            for (index, fixture) in blockers.enumerated() {
                register(fixture.area, index: index, slots: \.blockers)
            }
            for (index, surface) in platforms.enumerated() {
                register(surface.area, index: index, slots: \.platforms)
            }
        }

        private func column(_ x: Float) -> Int { min(columns-1, max(0, Int(((x - area.minX) / stride).rounded(.down)))) }
        private func row(_ y: Float) -> Int { min(rows-1, max(0, Int(((y - area.minY) / stride).rounded(.down)))) }

        private mutating func register(_ rect: TourRect, index: Int, slots: WritableKeyPath<Cell, [Int]>) {
            let radius = TourMovement.radius
            for y in row(rect.minY - radius)...row(rect.maxY + radius) {
                for x in column(rect.minX - radius)...column(rect.maxX + radius) {
                    cells[y * columns + x][keyPath: slots].append(index)
                }
            }
        }

        func cell(at point: SIMD2<Float>) -> Cell {
            cells[row(point.y) * columns + column(point.x)]
        }
    }

    private let grid: Grid
    let spawn: SIMD2<Float>
    let yaw: Float
    let door: SIMD2<Float>?
    let floor: Float
    let ceiling: Float
    let bounds: TourRect
    let blockers: [Blocker]
    let platforms: [Platform]
    let inputPadIndex: Int?
    var inputPad: Platform? { inputPadIndex.map { platforms[$0] } }
    let shellSize: SIMD3<Float>
    let shellCenter: SIMD3<Float>

    enum CodingKeys: String, CodingKey { case spawn, yaw, door, floor, ceiling, bounds, blockers, platforms, inputPad, shell }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        func invalid(_ key: CodingKeys) -> DecodingError {
            .dataCorruptedError(forKey: key, in: fields, debugDescription: "Invalid tour geometry: " + key.rawValue)
        }
        func numbers(_ values: [Float], count: Int, key: CodingKeys) throws -> [Float] {
            guard values.count == count, values.allSatisfy(\.isFinite) else { throw invalid(key) }
            return values
        }
        func rectangle(_ values: [Float], count: Int, key: CodingKeys) throws -> TourRect {
            let row = try numbers(values, count: count, key: key)
            guard row[0] < row[2], row[1] < row[3] else { throw invalid(key) }
            return TourRect(row[0], row[1], row[2], row[3])
        }

        let start = try numbers(fields.decode([Float].self, forKey: .spawn), count: 2, key: .spawn)
        spawn = [start[0], start[1]]
        if let destination = try fields.decodeIfPresent([Float].self, forKey: .door) {
            let coordinates = try numbers(destination, count: 2, key: .door)
            door = [coordinates[0], coordinates[1]]
        } else {
            door = nil
        }
        yaw = try fields.decodeIfPresent(Float.self, forKey: .yaw) ?? 0
        floor = try fields.decode(Float.self, forKey: .floor)
        ceiling = try fields.decode(Float.self, forKey: .ceiling)
        guard yaw.isFinite, floor.isFinite, ceiling.isFinite, ceiling - floor >= TourMovement.headClearance
        else { throw invalid(.ceiling) }
        bounds = try rectangle(fields.decode([Float].self, forKey: .bounds), count: 4, key: .bounds)
        blockers = try fields.decode([[Float]].self, forKey: .blockers).map { row in
            let area = try rectangle(row, count: 6, key: .blockers)
            guard row[4] <= row[5] else { throw invalid(.blockers) }
            return Blocker(area: area, bottom: row[4], top: row[5])
        }
        platforms = try fields.decode([[Float]].self, forKey: .platforms).map { row in
            Platform(area: try rectangle(row, count: 5, key: .platforms), height: row[4])
        }
        grid = Grid(area: bounds, blockers: blockers, platforms: platforms)
        inputPadIndex = try fields.decodeIfPresent(Int.self, forKey: .inputPad)
        if let inputPadIndex, !platforms.indices.contains(inputPadIndex) { throw invalid(.inputPad) }
        let outer = try fields.decodeIfPresent([Float].self, forKey: .shell)
            ?? [bounds.minX - 5, bounds.minY - 5, bounds.maxX + 5, bounds.maxY + 5, floor - 1, ceiling + 1]
        let shell = try rectangle(outer, count: 6, key: .shell)
        guard outer[4] <= floor, outer[5] >= ceiling,
              shell.contains([bounds.minX, bounds.minY]), shell.contains([bounds.maxX, bounds.maxY])
        else { throw invalid(.shell) }
        // RealityKit is Y-up and looks toward -Z. Back the measured outside faces.
        shellSize = [shell.maxX - shell.minX + 0.40, outer[5] - outer[4] + 0.40, shell.maxY - shell.minY + 0.40]
        shellCenter = [shell.center.x, (outer[4] + outer[5]) / 2, -shell.center.y]
        guard support(at: spawn, from: floor) != nil else { throw invalid(.spawn) }
    }

    static let catalog: [String: TourGeometry] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "TourRoomGeometry", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        // Decode independently: one invalid floor must not remove the other available rooms.
        struct Entry: Decodable {
            let geometry: TourGeometry?
            init(from decoder: Decoder) { geometry = try? TourGeometry(from: decoder) }
        }
        let entries = try? JSONDecoder().decode([String: Entry].self, from: data)
        return entries?.compactMapValues(\.geometry) ?? [:]
    }()

    /// Select a reachable surface underfoot, then check the player's full body against the room.
    /// An upper gallery can be crossed underneath if there is enough headroom.
    fileprivate func support(at point: SIMD2<Float>, from previous: Float) -> Float? {
        guard bounds.contains(point) else { return nil }
        let cell = grid.cell(at: point)
        var support = floor
        for index in cell.platforms {
            let platform = platforms[index]
            if platform.area.contains(point), platform.height <= previous + TourMovement.maximumStep + 0.001 {
                support = max(support, platform.height)
            }
        }
        let head = support + TourMovement.headClearance
        guard previous - support <= TourMovement.maximumStep + 0.001, head <= ceiling else { return nil }
        for index in cell.platforms {
            let platform = platforms[index]
            if platform.height < head + 0.10 && platform.height > support + TourMovement.maximumStep + 0.001
                && platform.area.touches(point, radius: TourMovement.radius) {
                return nil
            }
        }
        for index in cell.blockers {
            let blocker = blockers[index]
            if blocker.top > support + 0.015 && blocker.bottom < head
                && blocker.area.touches(point, radius: TourMovement.radius) { return nil }
        }
        return support
    }

    fileprivate func hitsOverhang(at point: SIMD2<Float>, above clearance: Float, below head: Float) -> Bool {
        let cell = grid.cell(at: point)
        return cell.blockers.contains {
            let blocker = blockers[$0]
            return blocker.bottom >= clearance && blocker.bottom <= head
                && blocker.area.touches(point, radius: TourMovement.radius)
        } || cell.platforms.contains {
            let surface = platforms[$0]
            return surface.height > clearance && surface.height - 0.10 < head
                && surface.area.touches(point, radius: TourMovement.radius)
        }
    }
}

struct TourMovement: Equatable {
    let geometry: TourGeometry
    private(set) var position: SIMD2<Float>
    private(set) var yaw: Float
    private(set) var pitch: Float = 0
    private(set) var groundHeight: Float
    private var viewGround: Float
    var cameraHeight: Float { viewGround + Self.eyeHeight }

    static let eyeHeight: Float = 1.65
    static let headClearance: Float = 1.82
    static let maximumStep: Float = 0.55
    static let maximumPitch: Float = .pi / 5
    static let speed: Float = 2.9
    fileprivate static let radius: Float = 0.40
    private static let verticalSpeed: Float = 2.4

    init(geometry: TourGeometry) {
        self.geometry = geometry
        position = geometry.spawn
        yaw = geometry.yaw
        groundHeight = geometry.support(at: geometry.spawn, from: geometry.floor) ?? geometry.floor
        viewGround = groundHeight
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.geometry === rhs.geometry && lhs.position == rhs.position && lhs.yaw == rhs.yaw
            && lhs.pitch == rhs.pitch && lhs.viewGround == rhs.viewGround && lhs.groundHeight == rhs.groundHeight
    }

    func canStand(at point: SIMD2<Float>) -> Bool {
        geometry.support(at: point, from: groundHeight) != nil
    }

    mutating func look(horizontal: Float, vertical: Float) {
        guard horizontal.isFinite, vertical.isFinite else { return }
        yaw = atan2(sin(yaw + horizontal), cos(yaw + horizontal))
        pitch = min(max(pitch + vertical, -Self.maximumPitch), Self.maximumPitch)
    }

    mutating func advance(stick: SIMD2<Float>, elapsed: TimeInterval) {
        guard elapsed.isFinite, elapsed > 0, stick.x.isFinite, stick.y.isFinite else { return }
        let time = Float(min(elapsed, 0.10))
        let magnitude = hypot(stick.x, stick.y)
        let input = stick / max(1, magnitude)
        let forward = SIMD2<Float>(sin(yaw), cos(yaw))
        let right = SIMD2<Float>(forward.y, -forward.x)
        let delta = (right * input.x + forward * input.y) * (Self.speed * time)
        // Substeps smaller than the player's radius prevent tunneling through thin props.
        let count = max(1, Int(ceil(hypot(delta.x, delta.y) / 0.06)))
        let step = delta / Float(count)
        for _ in 0..<count {
            if step.x != 0 { move(to: [position.x + step.x, position.y]) }
            if step.y != 0 { move(to: [position.x, position.y + step.y]) }
            let rise = Self.verticalSpeed * time / Float(count)
            viewGround += max(-rise, min(rise, groundHeight - viewGround))
        }
    }

    private mutating func move(to point: SIMD2<Float>) {
        guard let height = geometry.support(at: point, from: groundHeight) else { return }
        // While a downward step settles, keep the camera clear of low overhangs.
        if viewGround > height {
            let head = viewGround + Self.eyeHeight + 0.08
            if geometry.hitsOverhang(at: point, above: height + Self.headClearance, below: head) { return }
        }
        position = point
        groundHeight = height
    }
}

#if DEBUG
extension TourMovement {
    /// Exercise the same collision steps as a held joystick before capturing a QA view.
    static func preview(_ viewpoint: String, geometry: TourGeometry, sceneID: String) -> Self {
        var pose = Self(geometry: geometry)
        if viewpoint == "platform" {
            pose.approachPlatform()
            return pose
        }
        if !sceneID.hasPrefix("floor07_") {
            pose.previewDirection(viewpoint)
            return pose
        }
        let boss = sceneID == "floor07_coordinate_administrator"
        func walk(_ direction: SIMD2<Float>, metres: Float) {
            for _ in 0..<Int(ceil(metres / (speed / 60))) {
                pose.advance(stick: direction, elapsed: 1.0 / 60)
            }
        }
        if boss && ["door", "diagonal"].contains(viewpoint) {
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
        if boss && ["left", "right"].contains(viewpoint) {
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

    private mutating func walkWorld(_ direction: SIMD2<Float>, distance: Float) {
        guard distance > 0 else { return }
        let length = hypot(direction.x, direction.y)
        guard length > 0 else { return }
        let unit = direction / length
        let local = SIMD2<Float>(unit.x * cos(yaw) - unit.y * sin(yaw), unit.x * sin(yaw) + unit.y * cos(yaw))
        var remaining = distance
        while remaining > 0.0001 {
            let step = min(remaining, 0.145)
            advance(stick: local, elapsed: TimeInterval(step / Self.speed))
            remaining -= step
        }
    }

    private mutating func previewDirection(_ name: String) {
        let forward = SIMD2<Float>(sin(yaw), cos(yaw))
        let right = SIMD2<Float>(forward.y, -forward.x)
        let reach = max(geometry.bounds.maxX - geometry.bounds.minX, geometry.bounds.maxY - geometry.bounds.minY)
        switch name {
        case "left", "right":
            let sign: Float = name == "left" ? -1 : 1
            walkWorld(right * sign, distance: reach)
            look(horizontal: -sign * .pi / 2, vertical: 0)
        case "back":
            walkWorld(-forward, distance: reach)
            look(horizontal: .pi, vertical: 0)
        case "door":
            let start = self
            let target = geometry.door ?? (position + forward * reach)
            let direction = target - position
            walkWorld(direction, distance: hypot(direction.x, direction.y))
            if geometry.door != nil, hypot(position.x - target.x, position.y - target.y) > 1.1 {
                self = start.search(toward: target, initialBest: self) { pose in
                    hypot(pose.position.x - target.x, pose.position.y - target.y) < 0.75
                }
            }
            let rest = target - position
            look(horizontal: atan2(rest.x, rest.y) - yaw, vertical: 0)
        case "diagonal":
            walkWorld(right - forward, distance: reach)
            look(horizontal: .pi * 0.75, vertical: 0)
        case "pitch-up", "pitch-down":
            walkWorld(right, distance: 1.5)
            look(horizontal: -.pi / 4, vertical: name == "pitch-up" ? .pi : -.pi)
        default: break
        }
    }

    private mutating func approachPlatform() {
        guard let pad = geometry.inputPad else { return }
        let start = self
        func reached(_ pose: Self) -> Bool {
            pad.area.contains(pose.position) && abs(pose.groundHeight - pad.height) < 0.001
        }
        func settled(_ candidate: Self) -> Self {
            var result = candidate
            for _ in 0..<5 { result.advance(stick: .zero, elapsed: 0.10) }
            return result
        }
        // The QA viewpoint targets the room's actual magic input board.
        var direct = start
        let direction = pad.area.center - start.position
        direct.walkWorld(direction, distance: hypot(direction.x, direction.y))
        if reached(direct) {
            self = settled(direct)
            return
        }
        // A cupboard or wall can block the direct route.
        let candidate = start.search(toward: pad.area.center, initialBest: direct, reached: reached)
        if reached(candidate) { self = settled(candidate) }
    }

    /// Debug evidence follows a physically reachable path. Score grid positions by
    /// their distance to the requested target, retaining the closest achievable pose.
    private func search(toward target: SIMD2<Float>, initialBest: Self, reached: (Self) -> Bool) -> Self {
        let spacing: Float = 0.28
        func distance(_ pose: Self) -> Float { hypot(pose.position.x - target.x, pose.position.y - target.y) }
        var best = initialBest
        var bestDistance = distance(best)
        var bucket = Int(distance(self) / spacing)
        var frontier = [bucket: [self]]
        var remaining = 1
        var visited: Set<SIMD3<Int32>> = [[0, 0, Int32((groundHeight * 100).rounded())]]
        let directions: [SIMD2<Float>] = [[0, 1], [1, 0], [-1, 0], [0, -1]]
        while remaining > 0 && visited.count < 35_000 {
            guard let current = frontier[bucket]?.popLast() else { bucket += 1; continue }
            remaining -= 1
            for direction in directions {
                var next = current
                next.walkWorld(direction, distance: spacing)
                let achieved = next.position - current.position
                guard hypot(achieved.x, achieved.y) >= spacing - 0.001 else { continue }
                if reached(next) { return next }
                let offset = (next.position - position) / spacing
                let key = SIMD3<Int32>(Int32(offset.x.rounded()), Int32(offset.y.rounded()), Int32((next.groundHeight * 100).rounded()))
                guard visited.insert(key).inserted else { continue }
                let distance = distance(next)
                if distance < bestDistance { bestDistance = distance; best = next }
                let rank = Int(distance / spacing)
                frontier[rank, default: []].append(next)
                remaining += 1
                bucket = min(bucket, rank)
            }
        }
        return best
    }
}
#endif
