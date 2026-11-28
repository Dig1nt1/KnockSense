import Foundation

/// One detected sound: its fingerprint and peak loudness.
public struct SoundSample: Equatable, Sendable {
    public let features: [Double]
    public let peak: Float

    public init(features: [Double], peak: Float) {
        self.features = features
        self.peak = peak
    }
}

/// A deliberate knock pattern is made of knocks that sound alike. Everyday sounds that happen to
/// produce two sharp hits close together — a door's latch click followed by the door hitting the
/// frame, footsteps, a dropped object bouncing — usually don't.
public enum PatternConsistency {
    /// Minimum correlation between the spectral shapes of the knocks in a pattern.
    public static let minimumShapeCorrelation = 0.6
    /// Maximum loudness difference between the two sounds of a double knock (12 dB). A door's latch
    /// click and its slam usually differ by more.
    public static let maximumPeakRatio: Float = 4
    /// In longer patterns, each knock must be within this factor of the pattern's typical loudness.
    /// People's knocks naturally get softer or harder over three or four knocks.
    public static let maximumPeakRatioToMedian: Float = 4

    public static func isConsistent(_ knocks: [SoundSample]) -> Bool {
        guard knocks.count >= 2 else { return true }
        let peaks = knocks.map(\.peak)
        if knocks.count == 2 {
            if let lo = peaks.min(), let hi = peaks.max(), lo > 0, hi / lo > maximumPeakRatio { return false }
        } else {
            let median = peaks.sorted()[peaks.count / 2]
            for p in peaks where p > 0 && median > 0 && max(p / median, median / p) > maximumPeakRatioToMedian {
                return false
            }
        }
        // Tone shape only exists for microphone fingerprints; motion-sensor knocks are checked on
        // loudness alone (a door can't shake the Mac anyway).
        guard knocks.allSatisfy({ $0.features.count >= FeatureExtractor.bandCount }) else { return true }
        let shapes = knocks.map { Array($0.features.prefix(FeatureExtractor.bandCount)) }
        // Every knock must sound like at least one other knock in the pattern (for a double knock the
        // two must match). In a pattern of four or more, one odd-sounding knock is forgiven.
        var unmatched = 0
        for i in 0..<shapes.count {
            let best = shapes.indices.filter { $0 != i }.map { correlation(shapes[i], shapes[$0]) }.max() ?? 1
            if best < minimumShapeCorrelation { unmatched += 1 }
        }
        return unmatched <= (shapes.count >= 4 ? 1 : 0)
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let n = min(a.count, b.count)
        guard n >= 2 else { return 1 }
        let ma = a.prefix(n).reduce(0, +) / Double(n)
        let mb = b.prefix(n).reduce(0, +) / Double(n)
        var num = 0.0, da = 0.0, db = 0.0
        for k in 0..<n {
            num += (a[k] - ma) * (b[k] - mb)
            da += (a[k] - ma) * (a[k] - ma)
            db += (b[k] - mb) * (b[k] - mb)
        }
        guard da > 0, db > 0 else { return 1 }
        return num / (da * db).squareRoot()
    }
}

/// Checks a detected sound against the user's trained knocks ("Teach my knock" and area training)
/// and against sounds the user marked as "That wasn't me".
public enum KnockVerifier {
    public enum Verdict: Equatable, Sendable {
        case accepted
        /// Not enough training yet to judge; the sound is let through.
        case notTrained
        case notLikeYourKnock
        case markedAsNotAKnock
        case tooQuiet
    }

    /// Trained knocks needed before verification switches on.
    public static let minimumSamples = 4
    /// A knock must be at least this fraction of your quieter trained knocks' loudness (about −16 dB),
    /// so a gentle tap still counts after teaching with firm knocks, but a far-away sound doesn't.
    public static let minimumRelativePeak = 0.15
    /// Bounds for the tone-shape similarity a sound needs to count as your knock.
    public static let similarityFloor = 0.5
    public static let similarityCeiling = 0.8

    /// "That wasn't me" sounds that sound just like your taught knocks (almost certainly real knocks
    /// marked by mistake) are dropped, so they stop blocking you.
    public static let mistakenRejectSimilarity = 0.9

    public static func pruneRejected(_ rejected: [[Double]], knocks: [SoundSample]) -> [[Double]] {
        let trained = knocks.filter { $0.features.count >= FeatureExtractor.bandCount }
            .map { Array($0.features.prefix(FeatureExtractor.bandCount)) }
        guard trained.count >= minimumSamples else { return rejected }
        return rejected.filter { sound in
            guard sound.count >= FeatureExtractor.bandCount else { return true }
            let shape = Array(sound.prefix(FeatureExtractor.bandCount))
            let alike = trained.filter { PatternConsistency.correlation($0, shape) >= mistakenRejectSimilarity }.count
            return alike < 2           // matches at least two of your knocks closely → a real knock
        }
    }

    /// Compares the sound's tone shape (the loudness-normalised frequency bands) with your trained
    /// knocks. Tone shape survives background noise well, so knocks during a movie still match, while a
    /// door, footsteps or a clap have a clearly different shape.
    /// `midPattern`: the sound follows a knock you just made (2nd, 3rd… knock of a pattern). It is
    /// judged more leniently, since the pattern as a whole is checked again afterwards and a door or
    /// footstep rarely lands right after a real knock.
    public static func verify(_ sound: SoundSample, knocks: [SoundSample], rejected: [[Double]],
                              midPattern: Bool = false) -> Verdict {
        let dim = sound.features.count
        let positives = knocks.filter { $0.features.count == dim }
        guard dim >= FeatureExtractor.bandCount, positives.count >= minimumSamples else { return .notTrained }

        let peaks = positives.map { Double($0.peak) }.filter { $0 > 0 }.sorted()
        let relativePeak = midPattern ? minimumRelativePeak / 2 : minimumRelativePeak
        if !peaks.isEmpty, Double(sound.peak) < peaks[peaks.count / 10] * relativePeak {
            return .tooQuiet
        }

        func shape(_ v: [Double]) -> [Double] { Array(v.prefix(FeatureExtractor.bandCount)) }
        let query = shape(sound.features)
        let trained = positives.map { shape($0.features) }

        let knockSimilarity = trained.map { PatternConsistency.correlation($0, query) }.max() ?? -1
        let rejectSimilarity = rejected
            .filter { $0.count == dim }
            .map { PatternConsistency.correlation(shape($0), query) }
            .max() ?? -1
        // Only when the sound is clearly more like a "That wasn't me" sound than like your knocks: a
        // real knock that ended up on that list by mistake mustn't block your own knocks.
        let margin = midPattern ? 0.15 : 0.05
        if rejectSimilarity > knockSimilarity + margin { return .markedAsNotAKnock }

        // How alike the user's own knocks are: each one's best match among the others.
        var bestMatches: [Double] = []
        for (i, a) in trained.enumerated() {
            var best = -1.0
            for (j, b) in trained.enumerated() where i != j { best = max(best, PatternConsistency.correlation(a, b)) }
            bestMatches.append(best)
        }
        bestMatches.sort()
        let typical = bestMatches[bestMatches.count / 10]      // 10th percentile: allow for variation
        var threshold = min(similarityCeiling, max(similarityFloor, typical - 0.15))
        if midPattern { threshold -= 0.1 }
        return knockSimilarity >= threshold ? .accepted : .notLikeYourKnock
    }
}
