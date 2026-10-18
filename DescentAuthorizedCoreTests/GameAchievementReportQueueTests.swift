import XCTest
@testable import DescentAuthorizedCore

final class GameAchievementReportQueueTests: XCTestCase {
    private let first = GameAchievementUpdate(id: .firstGlyph, percentComplete: 100)

    func testFailurePreservesProgressAcrossRelaunchWithoutAnImmediateRetryLoop() throws {
        var ledger = GameAchievementLedger()
        ledger.merge([first])
        var queue = GameAchievementReportQueue()
        let batch = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        let completion = queue.finish(batch, succeeded: false, currentPlayerID: "a", ledger: &ledger)
        XCTAssertEqual(completion, .init(shouldRetry: false, shouldShowError: true))
        XCTAssertNil(queue.inFlight)
        let restored = try JSONDecoder().decode(GameAchievementLedger.self, from: JSONEncoder().encode(ledger))
        var relaunched = GameAchievementReportQueue()
        XCTAssertEqual(relaunched.begin(for: "a", ledger: restored)?.updates, [first])
    }

    func testReconnectDuringFailedReportRequestsOneRetryAndIncludesNewProgress() throws {
        var ledger = GameAchievementLedger()
        ledger.merge([first])
        var queue = GameAchievementReportQueue()
        let initial = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        ledger.merge([.init(id: .descentProcedure, percentComplete: 22)])
        XCTAssertNil(queue.begin(for: "a", ledger: ledger))
        XCTAssertNil(queue.begin(for: "a", ledger: ledger))
        XCTAssertEqual(queue.finish(initial, succeeded: false, currentPlayerID: "a", ledger: &ledger)?.shouldRetry, true)
        let retry = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        XCTAssertEqual(retry.updates.count, 2)
        XCTAssertEqual(queue.finish(retry, succeeded: false, currentPlayerID: "a", ledger: &ledger)?.shouldRetry, false)
        XCTAssertEqual(ledger.updatesToReport(for: "a").count, 2)
    }

    func testAccountSwitchFailureDoesNotSurfaceOldErrorOrBlockNewAccount() throws {
        var ledger = GameAchievementLedger()
        ledger.merge([first])
        var queue = GameAchievementReportQueue()
        let old = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        XCTAssertNil(queue.begin(for: "b", ledger: ledger))
        XCTAssertEqual(queue.finish(old, succeeded: false, currentPlayerID: "b", ledger: &ledger),
                       .init(shouldRetry: true, shouldShowError: false))
        let next = try XCTUnwrap(queue.begin(for: "b", ledger: ledger))
        XCTAssertEqual(next.playerID, "b")
        XCTAssertEqual(next.updates, [first])
        XCTAssertEqual(ledger.updatesToReport(for: "a"), [first])
    }

    func testLateSuccessAcknowledgesOnlyOriginalAccountAndDuplicateCallbackIsIgnored() throws {
        var ledger = GameAchievementLedger()
        ledger.merge([first])
        var queue = GameAchievementReportQueue()
        let old = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        XCTAssertEqual(queue.finish(old, succeeded: true, currentPlayerID: "b", ledger: &ledger)?.shouldRetry, true)
        XCTAssertTrue(ledger.updatesToReport(for: "a").isEmpty)
        XCTAssertEqual(ledger.updatesToReport(for: "b"), [first])
        let next = try XCTUnwrap(queue.begin(for: "b", ledger: ledger))
        XCTAssertNil(queue.finish(old, succeeded: false, currentPlayerID: "b", ledger: &ledger))
        XCTAssertEqual(queue.inFlight, next)
        _ = queue.finish(next, succeeded: true, currentPlayerID: "b", ledger: &ledger)
        XCTAssertTrue(ledger.updatesToReport(for: "b").isEmpty)
        XCTAssertNil(queue.begin(for: "b", ledger: ledger))
    }

    func testSignOutDuringReportKeepsOriginalAcknowledgmentWithoutStartingAnotherReport() throws {
        for succeeded in [false, true] {
            var ledger = GameAchievementLedger()
            ledger.merge([first])
            var queue = GameAchievementReportQueue()
            let batch = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
            XCTAssertEqual(queue.finish(batch, succeeded: succeeded, currentPlayerID: nil, ledger: &ledger),
                           .init(shouldRetry: false, shouldShowError: false))
            XCTAssertEqual(ledger.updatesToReport(for: "a").isEmpty, succeeded)
        }
    }

    func testProgressEarnedDuringSuccessfulReportIsNotAcknowledgedEarly() throws {
        var ledger = GameAchievementLedger()
        ledger.merge([.init(id: .descentProcedure, percentComplete: 22)])
        var queue = GameAchievementReportQueue()
        let batch = try XCTUnwrap(queue.begin(for: "a", ledger: ledger))
        ledger.merge([.init(id: .descentProcedure, percentComplete: 33)])
        _ = queue.finish(batch, succeeded: true, currentPlayerID: "a", ledger: &ledger)
        XCTAssertEqual(queue.begin(for: "a", ledger: ledger)?.updates,
                       [.init(id: .descentProcedure, percentComplete: 33)])
    }

    func testEmptyAccountAndEmptyLedgerDoNotStartReports() {
        var ledger = GameAchievementLedger()
        var queue = GameAchievementReportQueue()
        XCTAssertNil(queue.begin(for: "a", ledger: ledger))
        ledger.merge([first])
        XCTAssertNil(queue.begin(for: "", ledger: ledger))
        XCTAssertNil(queue.inFlight)
    }
}
