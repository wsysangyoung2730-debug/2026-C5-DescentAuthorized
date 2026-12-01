/// A final dialogue stays actionable until its next scene accepts the handoff.
/// A host-owned camera task may accept it before saving; that host owns recovery.
struct NarrativeCompletion {
    private(set) var hasFinished = false

    @discardableResult
    mutating func finish(using advance: () -> Bool) -> Bool {
        guard !hasFinished else { return true }
        hasFinished = advance()
        return hasFinished
    }
}
