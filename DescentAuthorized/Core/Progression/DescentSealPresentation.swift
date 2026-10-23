import Foundation

/// The same task survives a temporary cover. Only visible, active time counts
/// toward failure/retry delays; cancellation belongs to actual navigation.
@MainActor
func waitForDescentPresentation(
    milliseconds: Int,
    isSuspended: () -> Bool,
    isCurrent: () -> Bool = { true }
) async -> Bool {
    let duration = Double(max(0, milliseconds)) / 1_000
    let clock = ContinuousClock()
    var previous = clock.now
    var elapsed: TimeInterval = 0

    while !Task.isCancelled, isCurrent() {
        let now = clock.now
        let delta = previous.duration(to: now).components
        previous = now
        if !isSuspended() {
            // Long scheduler stalls or background transitions must not skip
            // an entire presentation when the application becomes active.
            elapsed += min(0.1, Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
            if elapsed >= duration { return true }
        }
        do { try await Task.sleep(for: .milliseconds(16)) }
        catch { return false }
    }
    return false
}
