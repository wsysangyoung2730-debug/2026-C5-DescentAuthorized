enum GateOpeningStage: Equatable {
    case idle, fadingInput, openingDoor, showingPreview, loading, retry, finished
}

/// The approved glyph belongs to the pending handoff until its progress saves.
/// A failed save offers an explicit retry without replaying or redrawing it.
struct GateOpeningHandoff<Submission> {
    private(set) var stage = GateOpeningStage.idle
    private(set) var pendingSubmission: Submission?

    var isOpening: Bool { stage != .idle }
    var isLoading: Bool { stage == .loading || stage == .finished }
    var canRetry: Bool { stage == .retry }

    mutating func approve(_ submission: Submission) {
        guard stage == .idle else { return }
        pendingSubmission = submission
        stage = .fadingInput
    }

    mutating func advancePresentation() {
        switch stage {
        case .fadingInput: stage = .openingDoor
        case .openingDoor: stage = .showingPreview
        case .showingPreview, .retry: stage = .loading
        case .idle, .loading, .finished: break
        }
    }

    @discardableResult
    mutating func commit(using persist: (Submission) -> Bool) -> Bool {
        guard stage == .loading, let submission = pendingSubmission else { return false }
        guard persist(submission) else {
            stage = .retry
            return false
        }
        pendingSubmission = nil
        stage = .finished
        return true
    }

    mutating func reset() {
        pendingSubmission = nil
        stage = .idle
    }
}
