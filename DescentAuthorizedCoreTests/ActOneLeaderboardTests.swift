import XCTest
@testable import DescentAuthorizedCore

final class ActOneLeaderboardTests: XCTestCase {
    func testOnlyFasterPositiveTimesAreQueuedForTheirPlayer() throws {
        var ledger = ActOneClearTimeLedger()
        XCTAssertFalse(ledger.record(0, for: "a"))
        XCTAssertFalse(ledger.record(-1, for: "a"))
        XCTAssertFalse(ledger.record(50, for: ""))
        XCTAssertTrue(ledger.record(1234, for: "a"))
        XCTAssertFalse(ledger.record(1234, for: "a"))
        XCTAssertFalse(ledger.record(2345, for: "a"))
        XCTAssertNil(ledger.pending(for: "b"))

        // An offline result survives relaunch. Duplicating the completion after a retry is harmless.
        ledger = try JSONDecoder().decode(ActOneClearTimeLedger.self, from: JSONEncoder().encode(ledger))
        let pending = try XCTUnwrap(ledger.pending(for: "a"))
        XCTAssertEqual(pending.centiseconds, 1234)
        ledger.acknowledge(pending)
        XCTAssertNil(ledger.pending(for: "a"))
        XCTAssertFalse(ledger.record(1234, for: "a"))
        XCTAssertTrue(ledger.record(1000, for: "a"))
        XCTAssertEqual(ledger.pending(for: "a")?.centiseconds, 1000)
    }

    func testLateAcknowledgementCannotReplaceFasterPendingScoreOrSwitchAccounts() throws {
        var ledger = ActOneClearTimeLedger()
        ledger.record(2500, for: "a")
        let older = try XCTUnwrap(ledger.pending(for: "a"))
        ledger.record(1900, for: "a")
        ledger.record(2700, for: "b")
        ledger.acknowledge(older)
        let faster = try XCTUnwrap(ledger.pending(for: "a"))
        XCTAssertEqual(faster.centiseconds, 1900)
        XCTAssertEqual(ledger.pending(for: "b")?.centiseconds, 2700)

        ledger.acknowledge(faster)
        ledger.acknowledge(older)
        ledger = try JSONDecoder().decode(ActOneClearTimeLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertNil(ledger.pending(for: "a"))
        XCTAssertEqual(ledger.pending(for: "b")?.centiseconds, 2700)
    }
}
