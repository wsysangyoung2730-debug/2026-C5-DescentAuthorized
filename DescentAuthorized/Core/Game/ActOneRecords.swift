import Foundation

struct ActOneClear: Codable, Equatable, Sendable {
    let id: UUID
    let centiseconds: Int
    let previousBestCentiseconds: Int?
    let playerID: String?

    var isPersonalBest: Bool {
        previousBestCentiseconds.map { centiseconds < $0 } ?? false
    }
}

struct ActOneRecords: Codable, Equatable, Sendable {
    private(set) var hasCleared = false
    private(set) var lastClear: ActOneClear?
    private(set) var bestCentiseconds: Int?

    mutating func unlock() {
        hasCleared = true
    }

    mutating func finish(_ run: ActOneRun?) {
        unlock()
        guard let run, run.id != lastClear?.id, run.elapsedSeconds > 0,
              let rounded = Int(exactly: (run.elapsedSeconds * 100).rounded()) else { return }
        let time = max(1, rounded)
        let clear = ActOneClear(id: run.id, centiseconds: time,
                                previousBestCentiseconds: bestCentiseconds, playerID: run.playerID)
        bestCentiseconds = min(bestCentiseconds ?? time, time)
        lastClear = clear
    }
}

struct ActOneRun: Codable, Equatable, Sendable {
    var id = UUID()
    var elapsedSeconds: TimeInterval = 0
    var playerID: String?
}

struct ActOneProgress: Codable, Equatable, Sendable {
    var run: ActOneRun?
    var records = ActOneRecords()
}

extension GameProgress {
    var actOneRecords: ActOneRecords {
        var records = actOne.records
        if expansion?.isComplete == true || furthestCheckpoint == .towerHandoffComplete {
            records.unlock()
        }
        return records
    }

    var canManuallyTravelToCheckpoints: Bool { actOneRecords.hasCleared }

    func hasReached(_ checkpoint: CheckpointID) -> Bool {
        checkpoint.progressionIndex <= furthestCheckpoint.progressionIndex
    }

    func canManuallyTravel(to checkpoint: CheckpointID) -> Bool {
        canManuallyTravelToCheckpoints && hasReached(checkpoint)
    }

    var currentActOneClear: ActOneClear? {
        guard expansion?.isComplete == true, let clear = actOne.records.lastClear,
              clear.id == actOne.run?.id else { return nil }
        return clear
    }

    var hasResumableProgress: Bool {
        var fresh = Self.newGame
        fresh.actOne.records = actOne.records
        return self != fresh
    }
}
