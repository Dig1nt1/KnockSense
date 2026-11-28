import XCTest
@testable import KnockCore

/// End-to-end checks of the whole knock path, the way the app runs it: detect → "is it your knock?"
/// → group into a pattern → pattern check → action. Each scenario is a sound a demo room has.
final class DemoSafetyTests: XCTestCase {
    private var synth = Synth()

    /// Taught knock: 8 knocks with natural variation, like "Teach My Knock".
    private func taughtKnocks() -> [SoundSample] {
        var x = synth.signal(duration: 9)
        for i in 0..<8 {
            let jitter = 1 + Double(i % 3 - 1) * 0.04
            synth.addKnocks(&x, at: [0.5 + Double(i)], amp: 0.3 + Float(i % 4) * 0.06,
                            modes: [400 * jitter, 1500 * jitter, 3200 * jitter])
        }
        var collector = TrainingCollector()
        return detectSounds(x).flatMap { collector.add(SoundSample(features: $0.features, peak: $0.peak)) }
    }

    /// Runs the app's knock path over a recording; returns the knock counts of actions that ran.
    private func actionsRun(_ x: [Float], taught: [SoundSample], rules: [Int] = [2, 3, 4],
                            sensitivity: Double = 0.5) -> [Int] {
        let grouper = PatternGrouper(gap: 0.45, maxCount: rules.max() ?? 1)
        var pending: [SoundSample] = []
        var ran: [Int] = []
        func fire(_ pattern: KnockPattern) {
            let knocks = Array(pending.prefix(pattern.count))
            pending.removeFirst(min(pattern.count, pending.count))
            guard PatternConsistency.isConsistent(knocks), rules.contains(pattern.count) else { return }
            ran.append(pattern.count)
        }
        for event in detectSounds(x, sensitivity: sensitivity) {
            if let p = grouper.poll(now: event.time) { fire(p) }
            let sound = SoundSample(features: event.features, peak: event.peak)
            let verdict = KnockVerifier.verify(sound, knocks: taught, rejected: [],
                                               midPattern: grouper.isMidPattern(at: event.time))
            guard verdict == .accepted || verdict == .notTrained else { continue }
            if grouper.accepts(at: event.time) { pending.append(sound) }
            for p in grouper.add(at: event.time, zone: nil) { fire(p) }
        }
        if let p = grouper.poll(now: .infinity) { fire(p) }
        return ran
    }

    // MARK: Your knocks

    func testYourDoubleTripleAndQuadKnocks() {
        let taught = taughtKnocks()
        XCTAssertEqual(taught.count, 8)
        var x = synth.signal(duration: 10)
        synth.addKnocks(&x, at: [1.0, 1.25], amp: 0.35)
        synth.addKnocks(&x, at: [3.0, 3.28, 3.55], amp: 0.4)
        synth.addKnocks(&x, at: [6.0, 6.25, 6.5, 6.75], amp: 0.35)
        XCTAssertEqual(actionsRun(x, taught: taught), [2, 3, 4])
    }

    func testKnocksThatGetSofterStillCount() {
        let taught = taughtKnocks()
        var x = synth.signal(duration: 6)
        for (i, amp) in [Float(0.4), 0.3, 0.22].enumerated() { synth.addKnocks(&x, at: [1.0 + Double(i) * 0.27], amp: amp) }
        for (i, amp) in [Float(0.35), 0.28, 0.2, 0.15].enumerated() { synth.addKnocks(&x, at: [3.0 + Double(i) * 0.25], amp: amp) }
        XCTAssertEqual(actionsRun(x, taught: taught), [3, 4])
    }

    func testFiveKnocksRunTheFourKnockActionOnce() {
        let taught = taughtKnocks()
        var x = synth.signal(duration: 4)
        synth.addKnocks(&x, at: [1.0, 1.25, 1.5, 1.75, 2.0], amp: 0.35)
        XCTAssertEqual(actionsRun(x, taught: taught), [4])
    }

    // MARK: Not your knocks

    func testClappingCrowdRunsNothing() {
        let taught = taughtKnocks()
        var x = synth.signal(duration: 8)
        var t = 0.3
        while t < 7.5 {
            synth.addClap(&x, at: t, amp: 0.15 + abs(synth.noise()) * 0.2)
            t += 0.12 + Double(abs(synth.noise())) * 0.25
        }
        for sensitivity in [0.5, 0.75] {
            XCTAssertEqual(actionsRun(x, taught: taught, sensitivity: sensitivity), [], "sensitivity \(sensitivity)")
        }
    }

    func testDrumMusicRunsNothing() {
        let taught = taughtKnocks()
        for level: Float in [0.15, 0.3, 0.5] {
            var x = synth.signal(duration: 10)
            synth.addDrums(&x, bpm: 120, level: level)
            for sensitivity in [0.5, 0.75] {
                XCTAssertEqual(actionsRun(x, taught: taught, sensitivity: sensitivity), [], "drums \(level) at \(sensitivity)")
            }
        }
    }

    func testMovieAndTalkingRunNothing() {
        let taught = taughtKnocks()
        for rms: Float in [0.03, 0.08, 0.15] {
            let movie = synth.movie(duration: 15, rms: rms)
            for sensitivity in [0.5, 0.75] {
                XCTAssertEqual(actionsRun(movie, taught: taught, sensitivity: sensitivity), [], "movie \(rms) at \(sensitivity)")
            }
        }
    }

    func testDoorsRunNothing() {
        let taught = taughtKnocks()
        var x = synth.signal(duration: 8)
        for (i, amp) in [Float(0.15), 0.3, 0.5].enumerated() { synth.addDoor(&x, at: 1.0 + Double(i) * 2.2, amp: amp) }
        XCTAssertEqual(actionsRun(x, taught: taught), [])
    }

    func testKnocksStillWorkWhileMusicPlays() {
        let taught = taughtKnocks()
        var x = synth.signal(duration: 8)
        synth.addDrums(&x, bpm: 100, level: 0.15)
        synth.addKnocks(&x, at: [2.1, 2.36], amp: 0.4)
        synth.addKnocks(&x, at: [5.1, 5.37, 5.63], amp: 0.4)
        XCTAssertEqual(actionsRun(x, taught: taught), [2, 3])
    }
}

extension Synth {
    /// A hand clap: a ~10 ms burst of broadband noise.
    mutating func addClap(_ x: inout [Float], at t: Double, amp: Float) {
        let start = Int(t * sampleRate)
        var low = 0.0
        for i in 0..<Int(0.05 * sampleRate) where start + i < x.count {
            let tt = Double(i) / sampleRate
            let n = Double(noise())
            low += (n - low) * 0.5                     // tilt towards 1–3 kHz like a real clap
            x[start + i] += Float(Double(amp) * exp(-tt / 0.008) * (n - low))
        }
    }

    /// A drum loop through the speakers: kick on beats 1 and 3, snare on 2 and 4, hi-hat on eighths.
    mutating func addDrums(_ x: inout [Float], bpm: Double, level: Float) {
        let beat = 60 / bpm
        let n = x.count
        var b = 0
        while Double(b) * beat / 2 < Double(n) / sampleRate {
            let t0 = Double(b) * beat / 2
            let start = Int(t0 * sampleRate)
            let isBeat = b % 2 == 0
            let kick = isBeat && (b / 2) % 2 == 0, snare = isBeat && (b / 2) % 2 == 1
            for i in 0..<Int(0.2 * sampleRate) where start + i < n {
                let tt = Double(i) / sampleRate
                var v = 0.0
                if kick { v += sin(2 * .pi * (50 + 60 * exp(-tt / 0.03)) * tt) * exp(-tt / 0.09) }
                if snare { v += (0.6 * Double(noise()) + 0.4 * sin(2 * .pi * 190 * tt)) * exp(-tt / 0.07) }
                v += 0.25 * Double(noise()) * exp(-tt / 0.015)               // hi-hat
                x[start + i] += Float(Double(level) * v)
            }
            b += 1
        }
    }
}
