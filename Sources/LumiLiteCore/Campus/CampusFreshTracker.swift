import CryptoKit
import Foundation

/// Lumi `fresh`: a page is fresh while its content differs from what the user last opened.
/// Only a fingerprint is stored (UserDefaults, not a secret), so changed seats, rooms or
/// times make Exams fresh again, while a re-sync of the same schedule does not.
public struct CampusFreshTracker: @unchecked Sendable {
    public static let sibangkuSeenKey = "lumilite.campus.sibangkuSeen"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Stable across launches (SHA-256, not `Hasher`), independent of seat order and `checkedAt`.
    public static func fingerprint(_ seats: [SibangkuExamSeat]) -> String? {
        guard !seats.isEmpty else { return nil }
        let lines = seats.map { s in
            [s.title, s.course, s.classLabel, s.seat, s.room, s.building,
             String(Int(s.start.timeIntervalSince1970)), String(Int(s.end.timeIntervalSince1970))]
                .joined(separator: "\u{1F}")
        }.sorted()
        let digest = SHA256.hash(data: Data(lines.joined(separator: "\u{1E}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func isExamsFresh(_ snapshot: SibangkuSnapshot?) -> Bool {
        guard let fp = Self.fingerprint(snapshot?.seats ?? []) else { return false }
        return defaults.string(forKey: Self.sibangkuSeenKey) != fp
    }

    public func markExamsSeen(_ snapshot: SibangkuSnapshot?) {
        guard let fp = Self.fingerprint(snapshot?.seats ?? []) else { return }
        defaults.set(fp, forKey: Self.sibangkuSeenKey)
    }

    public func reset() {
        defaults.removeObject(forKey: Self.sibangkuSeenKey)
    }
}
