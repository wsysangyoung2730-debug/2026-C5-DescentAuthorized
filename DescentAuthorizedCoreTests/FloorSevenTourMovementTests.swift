import XCTest
@testable import DescentAuthorizedCore

final class TourMovementTests: XCTestCase {
    private func geometry(platforms: [[Float]] = [], blockers: [[Float]] = [],
                          ceiling: Float = 5, spawn: [Float] = [0, 0]) throws -> TourGeometry {
        let fields: [String: Any] = [
            "spawn": spawn, "floor": 0, "ceiling": ceiling, "bounds": [-6, -6, 6, 6],
            "blockers": blockers, "platforms": platforms
        ]
        let data = try JSONSerialization.data(withJSONObject: fields)
        return try JSONDecoder().decode(TourGeometry.self, from: data)
    }

    private func catalog(_ scene: String) throws -> TourGeometry {
        try XCTUnwrap(TourGeometry.catalog[scene], "Missing or invalid tour geometry for " + scene)
    }

    func testCameraRelativeWalkingAndDiagonalSpeed() throws {
        var straight = TourMovement(geometry: try geometry())
        var diagonal = straight
        var turned = straight
        straight.advance(stick: [0, 1], elapsed: 0.05)
        diagonal.advance(stick: [1, 1], elapsed: 0.05)
        turned.look(horizontal: .pi / 2, vertical: 0)
        turned.advance(stick: [0, 1], elapsed: 0.05)
        XCTAssertGreaterThan(straight.position.y, 0)
        XCTAssertEqual(turned.position.y, 0, accuracy: 0.001)
        XCTAssertGreaterThan(turned.position.x, 0)
        XCTAssertEqual(hypot(diagonal.position.x, diagonal.position.y), straight.position.y, accuracy: 0.001)
        turned.look(horizontal: 2 * .pi, vertical: 12)
        XCTAssertEqual(turned.yaw, .pi / 2, accuracy: 0.0001)
        XCTAssertEqual(turned.pitch, TourMovement.maximumPitch)
        turned.look(horizontal: 0.5, vertical: -20)
        XCTAssertEqual(turned.pitch, -TourMovement.maximumPitch)
    }

    func testWalksUpAndDownALowPlatformWithContinuousCameraHeight() throws {
        var pose = TourMovement(geometry: try geometry(platforms: [[-2, 1, 2, 3, 0.49]]))
        var highest: Float = 0
        var climbed = false
        var descended = false
        for _ in 0..<125 {
            let oldHeight = pose.cameraHeight
            pose.advance(stick: [0, 1], elapsed: 1.0 / 60)
            highest = max(highest, pose.cameraHeight)
            XCTAssertLessThanOrEqual(abs(pose.cameraHeight - oldHeight), 0.041)
            if pose.groundHeight > 0 { climbed = true }
            if climbed && pose.groundHeight == 0 { descended = true }
        }
        XCTAssertTrue(climbed && descended)
        XCTAssertEqual(highest, TourMovement.eyeHeight + 0.49, accuracy: 0.001)
        XCTAssertEqual(pose.cameraHeight, TourMovement.eyeHeight, accuracy: 0.001)
    }

    func testStoppedWalkerSettlesOnTheStep() throws {
        var pose = TourMovement(geometry: try geometry(platforms: [[-2, 0.03, 2, 3, 0.42]]))
        pose.advance(stick: [0, 1], elapsed: 1.0 / 60)
        XCTAssertEqual(pose.groundHeight, 0.42)
        XCTAssertLessThan(pose.cameraHeight, TourMovement.eyeHeight + 0.42)
        let position = pose.position
        for _ in 0..<20 { pose.advance(stick: .zero, elapsed: 1.0 / 60) }
        XCTAssertEqual(pose.position, position)
        XCTAssertEqual(pose.cameraHeight, TourMovement.eyeHeight + 0.42, accuracy: 0.001)
    }

    func testClimbsSuccessiveLowStepsAndCannotClipIntoLowCeilingOrTallPlatform() throws {
        let stairs: [[Float]] = [[-1, 1, 1, 4, 0.30], [-1, 2, 1, 4, 0.60], [-1, 3, 1, 4, 0.90]]
        var pose = TourMovement(geometry: try geometry(platforms: stairs))
        for _ in 0..<75 { pose.advance(stick: [0, 1], elapsed: 1.0 / 60) }
        XCTAssertEqual(pose.groundHeight, 0.90)
        // Stepping sideways over all three risers at once would be a fall.
        for _ in 0..<40 { pose.advance(stick: [1, 0], elapsed: 1.0 / 60) }
        XCTAssertLessThanOrEqual(pose.position.x, 1.00)
        var lowCeiling = TourMovement(geometry: try geometry(platforms: stairs, ceiling: 2.22))
        for _ in 0..<100 { lowCeiling.advance(stick: [0, 1], elapsed: 0.10) }
        XCTAssertLessThan(lowCeiling.position.y, 2)
        XCTAssertEqual(lowCeiling.groundHeight, 0.30)
        var tall = TourMovement(geometry: try geometry(platforms: [[-1, 1, 1, 2, 0.75]]))
        for _ in 0..<30 { tall.advance(stick: [0, 1], elapsed: 5) }
        XCTAssertLessThan(tall.position.y, 1)
        XCTAssertEqual(tall.groundHeight, 0)
    }

    func testCannotTunnelThroughPropsOrWalkThroughCeilingAbovePad() throws {
        let underPlatform: [[Float]] = [[-3, 1.00, 3, 1.01, 0, 0.30], [-3, 3, 3, 5, 2.0, 2.5]]
        var blocked = TourMovement(geometry: try geometry(blockers: underPlatform))
        for _ in 0..<60 { blocked.advance(stick: [1, 1], elapsed: 9) }
        XCTAssertTrue(blocked.canStand(at: blocked.position))
        // Straight-on impact stops one body radius short of even a 1 cm prop.
        var straight = TourMovement(geometry: try geometry(blockers: underPlatform))
        for _ in 0..<20 { straight.advance(stick: [0, 1], elapsed: 9) }
        XCTAssertEqual(straight.position.y, 0.6, accuracy: 0.06)
        let roof: [[Float]] = [[-2, 1, 2, 4, 2.0, 2.5]]
        let ground = TourMovement(geometry: try geometry(blockers: roof))
        XCTAssertTrue(ground.canStand(at: [0, 2]))
        let elevated = TourMovement(geometry: try geometry(platforms: [[-1, 1, 1, 3, 0.4]], blockers: roof))
        XCTAssertFalse(elevated.canStand(at: [0, 2]))
    }

    func testAllCataloguedRoomsHaveLegalStartsAClosedDoorAndAProtectiveShell() throws {
        XCTAssertEqual(TourGeometry.catalog.count, 22)
        for (scene, room) in TourGeometry.catalog {
            let pose = TourMovement(geometry: room)
            XCTAssertTrue(pose.canStand(at: pose.position), scene)
            XCTAssertTrue(room.bounds.contains(pose.position), scene)
            let door = try XCTUnwrap(room.door, "Missing closed door for " + scene)
            XCTAssertFalse(pose.canStand(at: door), "The closed door must obstruct the walker in " + scene)
            XCTAssertFalse(pose.canStand(at: [room.bounds.maxX + 0.1, room.bounds.maxY + 0.1]), scene)
            XCTAssertGreaterThan(room.shellSize.x, room.bounds.maxX - room.bounds.minX, scene)
            XCTAssertGreaterThan(room.shellSize.z, room.bounds.maxY - room.bounds.minY, scene)
            XCTAssertLessThan(pose.cameraHeight, room.ceiling, scene)
        }
    }

    func testSevenFloorRoomsKeepTheirSeparatePhysicalDoorsAndFixtures() throws {
        let residual = TourMovement(geometry: try catalog("floor07_coordinate_residue"))
        let boss = TourMovement(geometry: try catalog("floor07_coordinate_administrator"))
        XCTAssertFalse(residual.canStand(at: [7, 5]), "residual workshop station")
        XCTAssertFalse(residual.canStand(at: [1.8, 12]), "passage shoulder")
        XCTAssertTrue(residual.canStand(at: [0, 14.8]), "inside the residual corridor")
        XCTAssertFalse(residual.canStand(at: [0, 15.33]), "closed passage door")
        for point: SIMD2<Float> in [[0, 15.4], [-4.9, 16.1], [8.35, 16.2], [-7.2, 2.3], [9.7, -7.6]] {
            XCTAssertFalse(boss.canStand(at: point), "boss room fixture at \(point)")
        }
        XCTAssertTrue(boss.canStand(at: [8.35, 15.30]), "in front of the offset boss door")
        XCTAssertTrue(boss.canStand(at: [8.55, 4.8]), "beneath the raised gallery")
        XCTAssertFalse(residual.canStand(at: [8.35, 15.30]), "boss door is outside the residual room")
    }

    #if DEBUG
    func testEveryRoomCanReachItsActualInputBoardAndReturnToGround() throws {
        XCTAssertEqual(TourGeometry.catalog.count, 22)
        for (name, room) in TourGeometry.catalog {
            let target = try XCTUnwrap(room.inputPad, name)
            let pose = TourMovement.preview("platform", geometry: room, sceneID: name)
            XCTAssertTrue(target.area.contains(pose.position), name)
            XCTAssertGreaterThan(target.height, room.floor + 0.025, name)
            XCTAssertEqual(pose.cameraHeight, target.height + TourMovement.eyeHeight, accuracy: 0.002, name)
            let directions: [SIMD2<Float>] = [[0,-1], [0,1], [1,0], [-1,0], [1,1], [-1,-1], [1,-1], [-1,1]]
            let descends = directions.contains { direction in
                var walker = pose
                for _ in 0..<165 {
                    walker.advance(stick: direction, elapsed: 1.0 / 60)
                    if abs(walker.cameraHeight - room.floor - TourMovement.eyeHeight) < 0.002 {
                        return true
                    }
                }
                return false
            }
            XCTAssertTrue(descends, "Cannot descend from " + name)
        }
    }

    func testBothSevenFloorRoomsReachTheirDoorsAndTheInputPads() throws {
        for name in ["floor07_coordinate_residue", "floor07_coordinate_administrator"] {
            let room = try catalog(name)
            let pad = TourMovement.preview("platform", geometry: room, sceneID: name)
            XCTAssertGreaterThan(pad.cameraHeight, room.floor + TourMovement.eyeHeight + 0.025, name)
            XCTAssertEqual(pad.cameraHeight, pad.groundHeight + TourMovement.eyeHeight, accuracy: 0.001)
            let door = TourMovement.preview("door", geometry: room, sceneID: name)
            if name == "floor07_coordinate_administrator" {
                XCTAssertEqual(door.position.x, 8.35, accuracy: 0.20)
                XCTAssertEqual(door.position.y, 15.3, accuracy: 0.12)
            } else {
                XCTAssertEqual(door.position.x, 0, accuracy: 0.12)
                XCTAssertEqual(door.position.y, 14.85, accuracy: 0.22)
            }
        }
    }
    #endif
}
