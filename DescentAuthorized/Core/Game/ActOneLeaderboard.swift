import Foundation

enum ActOneLeaderboard {
    static let identifier = "com.wsysangyoung.DescentAuthorized.leaderboard.act1.clearTime"
}

struct ActOneClearTimeLedger: Codable, Equatable {
    struct Submission: Equatable {
        let playerID: String
        let centiseconds: Int
    }

    private struct Record: Codable, Equatable {
        var best: Int
        var reported: Int?
    }

    private var records: [String: Record] = [:]

    @discardableResult
    mutating func record(_ centiseconds: Int, for playerID: String) -> Bool {
        guard !playerID.isEmpty, centiseconds > 0 else { return false }
        if var record = records[playerID] {
            guard centiseconds < record.best else { return false }
            record.best = centiseconds
            records[playerID] = record
        } else {
            records[playerID] = Record(best: centiseconds)
        }
        return true
    }

    func pending(for playerID: String) -> Submission? {
        guard let record = records[playerID], record.best > 0 else { return nil }
        if let reported = record.reported, reported <= record.best { return nil }
        return Submission(playerID: playerID, centiseconds: record.best)
    }

    mutating func acknowledge(_ submission: Submission) {
        guard var record = records[submission.playerID],
              submission.centiseconds >= record.best else { return }
        record.reported = min(record.reported ?? submission.centiseconds, submission.centiseconds)
        records[submission.playerID] = record
    }
}
