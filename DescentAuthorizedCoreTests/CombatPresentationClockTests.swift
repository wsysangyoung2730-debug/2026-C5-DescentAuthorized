import XCTest
@testable import DescentAuthorizedCore

final class CombatPresentationClockTests: XCTestCase {
    func testBackgroundIntervalIsExcludedWithoutAnyFramesDuringSuspension() {
        var clock = CombatPresentationClock()
        let lastFrame = clock.time(at: 100)
        clock.setSuspended(true, at: 100.005)
        // The app process may stop here: neither actor nor projectile gets a tick.
        clock.setSuspended(false, at: 220.005)
        let nextFrame = clock.time(at: 220.016)
        XCTAssertEqual(nextFrame - lastFrame, 0.016, accuracy: 0.000_001)
    }

    func testFramesDuringSuspensionCannotAdvanceTheClock() {
        var clock = CombatPresentationClock()
        clock.setSuspended(true, at: 10.25)
        for time in [10.5, 15, 500] {
            XCTAssertEqual(clock.time(at: time), 10.25, accuracy: 0.000_001)
        }
        clock.setSuspended(false, at: 500)
        XCTAssertEqual(clock.time(at: 500.1), 10.35, accuracy: 0.000_001)
    }

    func testRepeatedSuspensionNotificationsDoNotLoseTheStartOfThePause() {
        var clock = CombatPresentationClock()
        clock.setSuspended(true, at: 10)
        clock.setSuspended(true, at: 30)
        clock.setSuspended(false, at: 60)
        clock.setSuspended(false, at: 61)
        XCTAssertEqual(clock.time(at: 62), 12, accuracy: 0.000_001)
    }

    func testMultiplePausesPreserveFullForegroundTimeWithoutClampingFrames() {
        var clock = CombatPresentationClock()
        let start = clock.time(at: 100)
        clock.setSuspended(true, at: 100.2)
        clock.setSuspended(false, at: 200.2)
        clock.setSuspended(true, at: 200.7)
        clock.setSuspended(false, at: 220.7)
        // A genuine 0.4-second foreground frame is retained, not capped to 0.1.
        XCTAssertEqual(clock.time(at: 221.1) - start, 1.1, accuracy: 0.000_001)
    }

    func testActorAndProjectileStartingWhilePausedUseTheSameActiveTimeline() {
        var clock = CombatPresentationClock()
        let actorStart = clock.time(at: 50)
        clock.setSuspended(true, at: 50.2)
        let projectileStart = clock.time(at: 70)
        clock.setSuspended(false, at: 100)
        let resumedFrame = clock.time(at: 100.1)
        XCTAssertEqual(resumedFrame - actorStart, 0.3, accuracy: 0.000_001)
        XCTAssertEqual(resumedFrame - projectileStart, 0.1, accuracy: 0.000_001)
    }
}
