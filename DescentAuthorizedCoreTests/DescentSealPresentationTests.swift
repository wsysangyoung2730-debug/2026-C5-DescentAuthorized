import XCTest
@testable import DescentAuthorizedCore

final class DescentSealPresentationTests: XCTestCase {
    @MainActor
    func testPausedCallbackBoundaryWaitsForResumeAndCompletesOnce() async throws {
        var suspended = true
        var completions = 0
        let task = Task { @MainActor in
            if await waitForDescentPresentation(milliseconds: 0, isSuspended: { suspended }) {
                completions += 1
            }
        }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(completions, 0, "A completed camera must not advance UI behind Settings")
        suspended = false
        await task.value
        XCTAssertEqual(completions, 1)
        suspended = true
        suspended = false
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(completions, 1, "Repeated cover changes must not replay completion")
    }

    @MainActor
    func testTimeUnderCoverDoesNotConsumeRemainingDelay() async throws {
        var suspended = false
        var completed = false
        let task = Task { @MainActor in
            completed = await waitForDescentPresentation(milliseconds: 200, isSuspended: { suspended })
        }
        try await Task.sleep(for: .milliseconds(45))
        suspended = true
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertFalse(completed, "A retry/collapse delay must not expire under a cover")
        suspended = false
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertFalse(completed, "Resume must preserve the unconsumed part of the delay")
        await task.value
        XCTAssertTrue(completed)
    }

    @MainActor
    func testActualExitCancelsPausedCompletionAndDoesNotBlockNextOperation() async throws {
        var suspended = true
        var staleCompletions = 0
        let oldTask = Task { @MainActor in
            if await waitForDescentPresentation(milliseconds: 200, isSuspended: { suspended }) {
                staleCompletions += 1
            }
        }
        try await Task.sleep(for: .milliseconds(40))
        oldTask.cancel()
        await oldTask.value
        suspended = false
        let newResult = await waitForDescentPresentation(milliseconds: 20, isSuspended: { false })
        XCTAssertTrue(newResult)
        XCTAssertEqual(staleCompletions, 0, "Exiting while paused must not publish a late result")
    }

    @MainActor
    func testInvalidatedCameraExitsEvenWhilePresentationIsSuspended() async throws {
        var generation = 1
        let task = Task { @MainActor in
            await waitForDescentPresentation(
                milliseconds: 650,
                isSuspended: { true },
                isCurrent: { generation == 1 }
            )
        }
        try await Task.sleep(for: .milliseconds(40))
        generation = 2
        let completed = await task.value
        XCTAssertFalse(completed, "A reset camera must not retain a suspended wait")
    }
}
