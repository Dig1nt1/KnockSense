import Foundation

/// Decides which sounds heard while teaching are really the user's knocks.
///
/// While you teach, the room isn't silent: people talk, chairs creak, someone types. A sound only
/// counts once it sounds like another sound you made: the first knock waits as a candidate, and is
/// accepted together with the next knock that matches it. Random noises rarely match each other, so
/// they never get learnt.
public struct TrainingCollector: Sendable {
    /// How alike two unconfirmed sounds must be to be learnt as your first two knocks.
    public static let pairCorrelation = 0.85
    /// …and their loudness may differ by at most this factor.
    public static let pairPeakRatio: Float = 3
    /// Once two knocks are learnt, how alike a new sound must be to one of them.
    public static let matchCorrelation = 0.8
    /// Unmatched sounds kept around waiting for a partner.
    public static let maxCandidates = 6

    /// Samples accepted so far (including ones already learnt before this session, for "Add More").
    public private(set) var accepted: [SoundSample]
    private var candidates: [SoundSample] = []
    /// Knocks accepted in this session (old samples may be from a different spot or setup).
    private var acceptedThisSession = 0

    public init(existing: [SoundSample] = []) {
        accepted = existing.filter { $0.features.count >= FeatureExtractor.bandCount }
    }

    /// Returns the samples to learn now: none (the sound is waiting for a match), one, or two
    /// (a waiting candidate plus the sound that matched it).
    public mutating func add(_ sound: SoundSample) -> [SoundSample] {
        // Motion-sensor fingerprints have no tone shape to compare.
        guard sound.features.count >= FeatureExtractor.bandCount else { return [sound] }
        let shape = Self.shape(sound)
        let matchesAccepted = accepted.contains { PatternConsistency.correlation(Self.shape($0), shape) >= Self.matchCorrelation }
        if matchesAccepted {
            accepted.append(sound)
            acceptedThisSession += 1
            return [sound]
        }
        // Once two knocks are learnt this session, new ones must sound like them; before that,
        // pair candidates up.
        if acceptedThisSession < 2,
           let index = candidates.lastIndex(where: { Self.pairs($0, sound, shape: shape) }) {
            let partner = candidates.remove(at: index)
            accepted.append(contentsOf: [partner, sound])
            acceptedThisSession += 2
            return [partner, sound]
        }
        candidates.append(sound)
        if candidates.count > Self.maxCandidates { candidates.removeFirst() }
        return []
    }

    private static func pairs(_ candidate: SoundSample, _ sound: SoundSample, shape: [Double]) -> Bool {
        let lo = min(candidate.peak, sound.peak), hi = max(candidate.peak, sound.peak)
        guard lo > 0, hi / lo <= pairPeakRatio else { return false }
        return PatternConsistency.correlation(Self.shape(candidate), shape) >= pairCorrelation
    }

    private static func shape(_ s: SoundSample) -> [Double] {
        Array(s.features.prefix(FeatureExtractor.bandCount))
    }
}
