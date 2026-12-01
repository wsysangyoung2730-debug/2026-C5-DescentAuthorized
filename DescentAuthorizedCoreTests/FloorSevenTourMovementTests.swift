import XCTest
@testable import DescentAuthorizedCore

final class FloorSevenTourMovementTests: XCTestCase {
    func testCameraRelativeWalkingAndDiagonalSpeed() {
        var straight = FloorSevenTourMovement()
        var diagonal = straight
        var turned = straight
        let start = straight.position
        straight.advance(stick: [0, 1], elapsed: 0.05)
        diagonal.advance(stick: [1, 1], elapsed: 0.05)
        turned.look(horizontal: .pi / 2, vertical: 0)
        turned.advance(stick: [0, 1], elapsed: 0.05)
        XCTAssertGreaterThan(straight.position.y, start.y)
        XCTAssertEqual(turned.position.y, start.y, accuracy: 0.001)
        XCTAssertGreaterThan(turned.position.x, start.x)
        XCTAssertEqual(hypot(diagonal.position.x - start.x, diagonal.position.y - start.y),
                       straight.position.y - start.y, accuracy: 0.001)
    }

    func testCannotPassPlatformDuringLongFrameOrCrossWallsDiagonally() {
        var pose = FloorSevenTourMovement()
        for _ in 0..<60 { pose.advance(stick: [0, 1], elapsed: 50) }
        XCTAssertLessThanOrEqual(pose.position.y, -3.25)
        XCTAssertGreaterThan(pose.position.y, -3.32)
        for _ in 0..<500 {
            pose.advance(stick: [1, -1], elapsed: 0.10)
            XCTAssertTrue(FloorSevenTourMovement.canStand(at: pose.position))
        }
        XCTAssertLessThanOrEqual(pose.position.x, 10.05)
        XCTAssertGreaterThanOrEqual(pose.position.y, -8.5)
        XCTAssertGreaterThan(pose.position.x, 9.9)
    }

    func testCorridorClearanceAndClosedDoor() {
        XCTAssertTrue(FloorSevenTourMovement.canStand(at: [0, 14.85]))
        XCTAssertFalse(FloorSevenTourMovement.canStand(at: [0, 14.87]))
        XCTAssertFalse(FloorSevenTourMovement.canStand(at: [1.8, 12]))
        XCTAssertFalse(FloorSevenTourMovement.canStand(at: [1.8, 11.55]))
        XCTAssertTrue(FloorSevenTourMovement.canStand(at: [1.55, 12]))
        XCTAssertFalse(FloorSevenTourMovement.canStand(at: [7, 5]))
    }

    func testPitchLimitAndFullTurn() {
        var pose = FloorSevenTourMovement()
        pose.look(horizontal: 2 * .pi, vertical: 12)
        XCTAssertEqual(pose.yaw, 0, accuracy: 0.0001)
        XCTAssertEqual(pose.pitch, FloorSevenTourMovement.maximumPitch)
        pose.look(horizontal: 0.5, vertical: -20)
        XCTAssertEqual(pose.pitch, -FloorSevenTourMovement.maximumPitch)
    }

    #if DEBUG
    func testRoutesReachTheirActualBoundaries() {
        let door = FloorSevenTourMovement.preview("door").position
        XCTAssertGreaterThan(door.y, 14.78)
        XCTAssertLessThanOrEqual(door.y, 14.86)
        XCTAssertEqual(door.x, 0, accuracy: 0.1)
        let left = FloorSevenTourMovement.preview("left").position
        let right = FloorSevenTourMovement.preview("right").position
        XCTAssertLessThan(left.x, -9.9)
        XCTAssertGreaterThan(right.x, 9.9)
    }
    #endif
}
