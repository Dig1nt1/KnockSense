import AppKit
import AVFoundation
import Combine
import KnockCore

struct LogEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let text: String
}

struct TrainingSession: Equatable {
    /// The area being trained, or nil for "Teach my knock".
    let zoneID: UUID?
    let total: Int
    var remaining: Int
}

/// Mic level lives in its own object so the 15 Hz meter updates don't re-render every view.
@MainActor
final class LevelModel: ObservableObject {
    @Published var level: Float = 0
}

enum MicStatus {
    case unknown, authorized, denied
}

/// Persists the configuration as JSON in ~/Library/Application Support/KnockSense/config.json.
struct ConfigStore {
    let url: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("KnockSense", isDirectory: true)
        .appendingPathComponent("config.json")

    func load() -> AppConfig? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let config = try? JSONDecoder().decode(AppConfig.self, from: data) { return config }
        // Unreadable: keep a copy instead of letting the defaults silently overwrite it.
        let backup = url.deletingLastPathComponent().appendingPathComponent("config-unreadable-backup.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        NSLog("KnockSense: settings could not be read; saved a copy to \(backup.path)")
        return nil
    }

    func save(_ config: AppConfig) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: url, options: .atomic)
        } catch {
            NSLog("KnockSense: could not save config: \(error)")
        }
    }
}

/// Central app model: wires microphone → detector → zone classifier → pattern grouper → actions.
@MainActor
final class AppState: ObservableObject {
    static let trainingKnocks = 6
    static let knockTrainingKnocks = 8
    static let maxRejectedSounds = 100
    /// The running app's state, for AppKit callbacks that live outside SwiftUI.
    static weak var current: AppState?
    /// `--ui-snapshots <folder>`: render the UI to images (used by CI) without touching the mic or settings.
    static let isSnapshotMode = CommandLine.arguments.contains("--ui-snapshots")

    @Published var config: AppConfig {
        didSet { configDidChange(from: oldValue) }
    }
    @Published var training: TrainingSession? {
        didSet { if (oldValue == nil) != (training == nil) { refreshDetectorParams() } }
    }
    @Published var testMode = false

    @Published private(set) var flash = false
    @Published private(set) var lastKnock = "No knocks yet"
    @Published private(set) var micStatus: MicStatus = .unknown
    @Published private(set) var listening = false
    @Published private(set) var engineError: String?
    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var lastFeatureDimension: Int?
    @Published private(set) var inputDescription = "—"
    @Published private(set) var zoneAccuracy: Double?
    let levelModel = LevelModel()
    let updater = Updater()
    let guardian = LaptopGuard()
    private var guardianLink: AnyCancellable?
    @Published private(set) var motionState: MotionSensor.State = .stopped
    @Published private(set) var helperInstalled = MotionHelperInstaller.isInstalled
    @Published private(set) var helperMessage: String?
    /// Set when the microphone is "on" but delivering nothing (usually a stale macOS permission).
    @Published private(set) var micProblem: String?
    /// Microphone capture is running (for knocks, or for the listening features in motion mode).
    @Published private(set) var micRunning = false
    // "Someone's calling you" / auto-duck
    @Published private(set) var listenProblem: String?
    @Published private(set) var someoneTalking = false
    let ducker = VolumeDucker()
    let nameListener = NameListener()
    private var activeNames: [String] = []
    private var activeLocale = ""
    // Sonar presence
    enum SonarTestPhase: Equatable {
        case idle
        case preparing
        case sitting(secondsLeft: Int)
        case leaving(secondsLeft: Int)
        case away(secondsLeft: Int)
        case finished(SonarTestResult)
    }
    @Published private(set) var sonarTest: SonarTestPhase = .idle
    @Published private(set) var sonarReading: SonarAnalyzer.Reading?
    @Published private(set) var someonePresent = true
    let sonarEmitter = SonarEmitter()
    private var presenceTracker: PresenceTracker?
    private var sonarTestTask: Task<Void, Never>?
    private var testPresentReadings: [SonarAnalyzer.Reading] = []
    private var testAwayReadings: [SonarAnalyzer.Reading] = []
    private var testLeavingReadings: [SonarAnalyzer.Reading] = []
    private var volumeBeforeTest: GuardSystem.VolumeState?
    private var enabledBeforeSonarTest: Bool?
    private var lastSonarRestart: TimeInterval = -.infinity
    private var screenLocked = false
    /// The display is off (it went to sleep, the lid closed or the Mac is going to sleep).
    private(set) var displayAsleep = false
    private var screenObservers: [NSObjectProtocol] = []

    private let store = ConfigStore()
    private let audio: AudioPipeline
    private let motion: MotionSensor
    private let grouper: PatternGrouper
    private var pollTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    /// `KNOCKSENSE_DEBUG=1`: log every sound the microphone detects and what happened to it.
    private static let debugKnocks = ProcessInfo.processInfo.environment["KNOCKSENSE_DEBUG"] != nil
    private var suppressUntil: TimeInterval = 0
    private var trainingCollector = TrainingCollector()
    private var watchdogTask: Task<Void, Never>?
    private var recoveryAttempts = 0
    private var lastRecovery: TimeInterval = 0
    /// Knocks of the pattern currently being collected (parallel to the grouper).
    private var pendingKnocks: [SoundSample] = []
    /// The sounds behind the most recent action, for "That wasn't me".
    @Published private(set) var lastFiredKnocks: [SoundSample] = []
    @Published private(set) var lastFiredAt: Date?

    init() {
        let loaded = store.load()
        let initial = loaded ?? AppConfig.defaults
        config = initial
        audio = AudioPipeline(params: .forSensitivity(initial.sensitivity))
        audio.preferBuiltInMic = initial.useBuiltInMic
        motion = MotionSensor(params: .forSensitivity(initial.sensitivity))
        grouper = PatternGrouper(gap: initial.knockGap, maxCount: RuleMatcher.maxKnockCount(in: initial.rules))
        zoneAccuracy = ZoneClassifier.selfTestAccuracy(zones: initial.zones)

        audio.onKnock = { [weak self] event in
            // Runs on the audio queue: do the heavier feature extraction here, then hop to the main actor.
            // Time-stamp the knock here, not when the main thread gets to it, so a busy moment can't
            // stretch or squeeze the gaps between knocks.
            let time = ProcessInfo.processInfo.systemUptime
            let features = FeatureExtractor.extract(event)
            let peak = event.peak
            guard let state = self else { return }
            Task { @MainActor in
                // The microphone may also be running only for the listening features.
                guard state.config.detectionSource == .microphone else { return }
                state.handleKnock(peak: peak, features: features, at: time)
            }
        }
        audio.onSpeech = { [weak self] event in
            guard let state = self else { return }
            Task { @MainActor in state.speechEvent(event) }
        }
        let names = nameListener
        audio.onVoiceBuffer = { buffer in names.append(buffer) }
        nameListener.onName = { [weak self] name in
            guard let state = self else { return }
            Task { @MainActor in state.nameHeard(name) }
        }
        audio.onSonar = { [weak self] reading in
            guard let state = self else { return }
            Task { @MainActor in state.handleSonarReading(reading) }
        }
        let distributed = DistributedNotificationCenter.default()
        screenObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            guard let state = self else { return }
            Task { @MainActor in state.screenLocked = true }
        })
        screenObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            guard let state = self else { return }
            Task { @MainActor in state.screenUnlocked() }
        })
        // Nobody sees an action run on a dark screen, and listening keeps the processor awake, so
        // pause while the display sleeps (the microphone has no low-power mode).
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.willSleepNotification, true),
                               (NSWorkspace.screensDidWakeNotification, false)] {
            screenObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let state = self else { return }
                Task { @MainActor in state.displaySleepChanged(asleep) }
            })
        }
        // Waking the Mac doesn't always turn the screen on (Power Nap), so check the display itself.
        screenObservers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let state = self else { return }
            Task { @MainActor in
                for delay in [1, 3, 8] as [UInt64] {
                    try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                    state.checkDisplayAwake()
                }
            }
        })
        nameListener.onProblem = { [weak self] problem in
            guard let state = self else { return }
            Task { @MainActor in state.listenProblem = problem }
        }
        audio.onLevel = { [weak self] value in
            guard let state = self else { return }
            Task { @MainActor in state.levelModel.level = value }
        }
        audio.onRestart = { [weak self] error in
            guard let state = self else { return }
            Task { @MainActor in state.audioRestarted(error: error) }
        }

        motion.onTap = { [weak self] tap in
            guard let state = self else { return }
            Task { @MainActor in
                // The sensor may also be running just for Laptop Guard while the microphone is in use.
                guard state.config.detectionSource == .motion else { return }
                state.handleKnock(peak: Float(tap.peak), features: tap.features)
            }
        }
        motion.onMovement = { [weak self] description in
            guard let state = self else { return }
            Task { @MainActor in state.guardian.motionDetected(description) }
        }

        guardian.settings = { [weak self] in self?.config.guardSettings ?? GuardSettings() }
        guardian.log = { [weak self] message in self?.appendLog(message) }
        guardian.setMotionWatch = { [weak self] on in self?.setGuardMotionWatch(on) }
        // Let views watching AppState (menu bar icon, menu) update when the guard changes.
        guardianLink = guardian.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        motion.onLevel = { [weak self] value in
            guard let state = self else { return }
            Task { @MainActor in state.levelModel.level = value }
        }
        motion.onState = { [weak self] newState in
            guard let state = self else { return }
            Task { @MainActor in state.motionStateChanged(newState) }
        }

        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Check less often while paused, so the processor can rest.
                let paused = self?.pausedForSleep ?? false
                try? await Task.sleep(nanoseconds: paused ? 1_000_000_000 : 50_000_000)
                self?.poll()
            }
        }

        AppState.current = self
        refreshDetectorParams()
        pruneMistakenRejections()
        if Self.isSnapshotMode {
            // Example activity so the screenshots look like real use.
            appendLog("Sonar: welcome back")
            appendLog("Laptop Guard off (Mac unlocked)")
            appendLog("2 knocks → Play / pause")
            lastKnock = "Knock · strength 0.31"
            return
        }

        updater.log = { [weak self] line in self?.appendLog(line) }
        updater.startAutomaticChecks { [weak self] in self?.config.autoCheckUpdates ?? false }

        // Give the audio system a moment after launch (starting instantly can fail at login),
        // then keep an eye on the microphone.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, self.config.enabled else { return }
            self.startListening()
        }
        watchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.checkMicrophoneHealth()
                self?.checkSonarTone()
            }
        }
        if loaded == nil { store.save(initial) }
        AppState.current = self
        // Show the window only on the very first launch. Afterwards KnockSense starts quietly in the
        // menu bar; opening it again while it runs (Finder/Spotlight) brings the window up.
        if loaded == nil {
            Task { @MainActor in SettingsWindowController.shared.show(state: self) }
        }
    }

    // MARK: - Listening

    /// The microphone is needed for knocks (microphone mode) or for the listening features.
    var micNeeded: Bool {
        if sonarNeeded { return true }
        guard !pausedForSleep else { return false }
        return config.detectionSource == .microphone || config.listen.nameAlertEnabled || config.listen.autoDuckEnabled
    }

    /// Sonar runs during the test, and for lock-when-away once the test has passed. While the display
    /// sleeps it keeps running only to wake the screen when you come back.
    var sonarNeeded: Bool {
        if sonarTestRunning { return true }
        guard config.enabled, config.presence.lockWhenAway, config.presence.canLock else { return false }
        return !pausedForSleep || config.presence.wakeOnReturn
    }

    /// Listening pauses while the display is off, unless Laptop Guard is armed or a sonar test is running.
    var pausedForSleep: Bool {
        displayAsleep && !guardian.isActive && !sonarTestRunning
    }

    private func displaySleepChanged(_ asleep: Bool) {
        guard asleep != displayAsleep, !Self.isSnapshotMode else { return }
        displayAsleep = asleep
        guard config.enabled, !guardian.isActive else { return }
        if asleep {
            if config.detectionSource == .motion { motion.stop() }
            matchMicrophoneToNeeds()
            refreshListenFeatures()
            refreshSonar()
            // Knocks are paused even if the microphone stays on for sonar.
            listening = false
            levelModel.level = 0
            grouper.reset()
            pendingKnocks = []
            appendLog("Paused while the display is off")
        } else {
            // Starting audio right at wake can fail; the watchdog retries a few seconds later.
            recoveryAttempts = 0
            if config.detectionSource == .motion { motion.start() }
            matchMicrophoneToNeeds()
            if micRunning, config.detectionSource == .microphone {
                listening = true
                inputDescription = audio.inputDescription
            }
            refreshListenFeatures()
            refreshSonar()
            appendLog("Listening again")
        }
    }

    /// The sonar tone engine can stop by itself (sleep/wake, output changes); start it again.
    private func checkSonarTone() {
        guard sonarNeeded, sonarEmitter.isRunning, !sonarEmitter.isPlaying else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSonarRestart > 30 else { return }
        lastSonarRestart = now
        sonarEmitter.stop()
        refreshSonar()
        appendLog("Sonar tone restarted")
    }

    /// Catches a missed wake notification after the Mac wakes: resumes once the display is really on.
    private func checkDisplayAwake() {
        guard displayAsleep, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        displaySleepChanged(false)
    }

    var sonarTestRunning: Bool {
        switch sonarTest {
        case .idle, .finished: return false
        default: return true
        }
    }

    func startListening() {
        if config.detectionSource == .motion {
            engineError = nil
            inputDescription = "MacBook motion sensor"
            motion.start()
        }
        if micNeeded { startMicrophone() }
        refreshListenFeatures()
        refreshSonar()
    }

    private func startMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micStatus = .authorized
            startEngine()
        case .notDetermined:
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                self.micStatus = granted ? .authorized : .denied
                if granted && self.config.enabled { self.startEngine() }
            }
        default:
            micStatus = .denied
            if config.detectionSource == .microphone { listening = false }
        }
    }

    func stopListening() {
        audio.stop()
        motion.stop()
        micRunning = false
        listening = false
        refreshListenFeatures()
        refreshSonar()
        levelModel.level = 0
        grouper.reset()
        pendingKnocks = []
    }

    // MARK: - Microphone watchdog

    private func checkMicrophoneHealth() {
        guard config.enabled, micNeeded, micStatus == .authorized else {
            micProblem = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRecovery > 5 else { return }      // give each restart time to settle

        if !micRunning {
            // Starting failed earlier (at launch, or a device switch): keep retrying quietly with a
            // fresh engine, since a failed one can stay stuck on the old device.
            lastRecovery = now
            let hadError = engineError != nil
            restartMicrophone(log: false)
            if hadError && micRunning { appendLog("Microphone is back") }
            return
        }
        let health = audio.health()
        let noAudio = health.secondsSinceAudio > 3
        let silent = health.secondsSilent > 4
        guard noAudio || silent else {
            if health.secondsSilent == 0 { recoveryAttempts = 0; micProblem = nil }
            return
        }
        if recoveryAttempts < 2 {
            recoveryAttempts += 1
            lastRecovery = now
            appendLog(noAudio ? "Microphone stopped sending sound — restarting it" : "Microphone is silent — restarting it")
            restartMicrophone(log: false)
        } else {
            micProblem = "KnockSense isn't getting any sound from the microphone. macOS is probably blocking it for this version of the app."
        }
    }

    /// Restarts audio capture with a fresh engine.
    func restartMicrophone(log: Bool = true) {
        do {
            try audio.restart()
            micRunning = true
            if config.detectionSource == .microphone { listening = true; inputDescription = audio.inputDescription }
            engineError = nil
            if log { appendLog("Microphone restarted") }
        } catch {
            micRunning = false
            if config.detectionSource == .microphone { listening = false }
            engineError = AudioPipeline.describe(error) + " — retrying…"
        }
    }

    /// Resets KnockSense's microphone permission and asks again. Fixes a permission macOS
    /// remembered for an older build (each update is signed differently).
    func fixMicrophoneAccess() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.knocksense.app"
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Microphone", bundleID]
        try? reset.run()
        reset.waitUntilExit()
        micProblem = nil
        recoveryAttempts = 0
        Task { @MainActor in
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            self.micStatus = granted ? .authorized : .denied
            if granted {
                self.restartMicrophone(log: false)
                self.appendLog("Microphone access renewed")
            } else {
                self.appendLog("Microphone access was not allowed")
            }
        }
    }

    private func motionStateChanged(_ newState: MotionSensor.State) {
        if Self.debugKnocks { NSLog("KS-DEBUG motion state: %@", String(describing: newState)) }
        motionState = newState
        helperInstalled = MotionHelperInstaller.isInstalled
        guard config.detectionSource == .motion else { return }
        listening = newState == .streaming
        if newState == .streaming { appendLog("Motion sensor connected") }
    }

    /// Laptop Guard uses the motion sensor even when knocks come from the microphone.
    private func setGuardMotionWatch(_ on: Bool) {
        motion.setMovementWatch(on)
        guard config.detectionSource != .motion else { return }
        if on {
            if helperInstalled || MotionHelperInstaller.isInstalled { motion.start() }
        } else {
            motion.stop()
        }
    }

    // MARK: - Motion helper

    func installMotionHelper() {
        let error = MotionHelperInstaller.install()
        helperInstalled = MotionHelperInstaller.isInstalled
        helperMessage = error ?? "Helper installed. Connecting to the motion sensor…"
        if error == nil, config.enabled, config.detectionSource == .motion {
            motion.stop()
            motion.start()
        }
    }

    func uninstallMotionHelper() {
        let error = MotionHelperInstaller.uninstall()
        helperInstalled = MotionHelperInstaller.isInstalled
        helperMessage = error ?? "Helper removed."
    }

    private func startEngine() {
        do {
            try audio.start()
            micRunning = true
            if config.detectionSource == .microphone { listening = true; inputDescription = audio.inputDescription }
            engineError = nil
        } catch {
            micRunning = false
            if config.detectionSource == .microphone { listening = false }
            engineError = AudioPipeline.describe(error) + " — retrying…"
        }
    }

    private func audioRestarted(error: String?) {
        micRunning = audio.isRunning
        if config.detectionSource == .microphone { listening = audio.isRunning }
        engineError = error.map { "Microphone: \($0) — retrying…" }
        inputDescription = audio.inputDescription
        appendLog(error == nil ? "Microphone changed: \(audio.inputDescription)" : "Microphone paused: \(error!) — retrying")
    }

    // MARK: - Knock handling

    /// The Sensitivity slider decides how quiet a knock may be. While teaching, normal (not hard)
    /// knocks register too; TrainingCollector keeps stray sounds out of what's learnt.
    private func refreshDetectorParams() {
        let sensitivity = training != nil ? max(config.sensitivity, DetectorParams.teachingSensitivity) : config.sensitivity
        audio.updateParams(.forSensitivity(sensitivity))
    }

    /// The click of the Teach / Train button sounds like a knock to the microphone; don't record it.
    private func ignoreButtonClick() {
        suppressUntil = max(suppressUntil, ProcessInfo.processInfo.systemUptime + 0.4)
    }

    private func handleKnock(peak: Float, features: [Double], at time: TimeInterval? = nil) {
        let current = ProcessInfo.processInfo.systemUptime
        let now = time ?? current
        if Self.debugKnocks {
            NSLog("KS-DEBUG heard sound peak=%.3f enabled=%d suppressed=%d typingAgo=%.2f paused=%d guard=%d training=%d",
                  peak, config.enabled ? 1 : 0, now < suppressUntil ? 1 : 0, InputActivity.secondsSinceLastInput(),
                  pausedForSleep ? 1 : 0, guardian.isActive ? 1 : 0, training != nil ? 1 : 0)
        }
        guard config.enabled, now >= suppressUntil, !features.isEmpty else { return }
        guard !guardian.isActive else { return }      // no knock actions while Laptop Guard is armed
        guard !pausedForSleep else { return }          // the mic may stay on for sonar; knocks stay paused
        // A key press or trackpad click / scroll just before (or with) the sound: that's what it was.
        if config.ignoreWhileTyping && current - InputActivity.secondsSinceLastInput() > now - 0.35 {
            return
        }
        lastFeatureDimension = features.count

        if var session = training {
            let name: String
            // Only learn sounds that match another sound you made (see TrainingCollector).
            let learn = trainingCollector.add(SoundSample(features: features, peak: peak))
            if let zoneID = session.zoneID {
                guard let index = config.zones.firstIndex(where: { $0.id == zoneID }) else {
                    training = nil
                    return
                }
                name = config.zones[index].name
                guard !learn.isEmpty else {
                    lastKnock = "Training \(name): heard a sound — knock again the same way"
                    return
                }
                // Samples from a different microphone setup can't be compared; drop them.
                if config.zones[index].samples.contains(where: { $0.count != features.count }) {
                    config.zones[index].samples = []
                    config.zones[index].peaks = []
                }
                // Keep peaks aligned with samples (older configs may have samples without peaks).
                while config.zones[index].peaks.count < config.zones[index].samples.count { config.zones[index].peaks.append(0) }
                for sample in learn {
                    config.zones[index].samples.append(sample.features)
                    config.zones[index].peaks.append(Double(sample.peak))
                }
            } else {
                name = "your knock"
                guard !learn.isEmpty else {
                    lastKnock = "Training \(name): heard a sound — knock again the same way"
                    return
                }
                if config.knockSamples.contains(where: { $0.count != features.count }) {
                    config.knockSamples = []
                    config.knockPeaks = []
                }
                for sample in learn {
                    config.knockSamples.append(sample.features)
                    config.knockPeaks.append(Double(sample.peak))
                }
            }
            pulse()
            session.remaining = max(0, session.remaining - learn.count)
            lastKnock = "Training \(name): \(session.total - session.remaining)/\(session.total)"
            if session.remaining <= 0 {
                training = nil
                appendLog("Finished training “\(name)”")
                pruneMistakenRejections()
                playFeedback()
            } else {
                training = session
            }
            return
        }

        let sound = SoundSample(features: features, peak: peak)
        let midPattern = grouper.isMidPattern(at: now)
        if config.verifyKnocks {
            let verdict = KnockVerifier.verify(sound, knocks: config.trainedKnocks, rejected: config.rejectedSounds,
                                               midPattern: midPattern)
            if Self.debugKnocks { NSLog("KS-DEBUG verdict=%@ midPattern=%d", String(describing: verdict), midPattern ? 1 : 0) }
            if let reason = Self.rejectionReason(verdict) {
                lastKnock = "Ignored a sound — \(reason)"
                // A knock dropped in the middle of a pattern changes the count; say so.
                if testMode || midPattern { appendLog("Ignored a knock — \(reason)") }
                return
            }
        }

        pulse()
        let result = ZoneClassifier.classify(features, zones: config.zones)
        let zoneName = result.flatMap { r in config.zones.first { $0.id == r.zoneID }?.name }
        let strength = String(format: "%.2f", peak)
        if let zoneName, let result {
            lastKnock = "Knock on \(zoneName) (\(Int(result.confidence * 100))% sure) · strength \(strength)"
        } else {
            lastKnock = "Knock · strength \(strength)"
        }

        if testMode {
            let elsewhere = config.zones.isEmpty ? "knock (no areas trained)" : "knock (not on a trained area)"
            appendLog("Test: \(zoneName.map { "knock on \($0)" } ?? elsewhere)")
            return
        }
        if grouper.accepts(at: now) { pendingKnocks.append(sound) }
        for pattern in grouper.add(at: now, zone: result?.zoneID) { fire(pattern) }
    }

    private func poll() {
        if let pattern = grouper.poll(now: ProcessInfo.processInfo.systemUptime) { fire(pattern) }
    }

    private static func rejectionReason(_ verdict: KnockVerifier.Verdict) -> String? {
        switch verdict {
        case .accepted, .notTrained: return nil
        case .notLikeYourKnock: return "it didn't sound like your knock"
        case .markedAsNotAKnock: return "it sounded like something you marked “That wasn't me”"
        case .tooQuiet: return "it was much quieter than your knocks"
        }
    }

    private func fire(_ pattern: KnockPattern) {
        // The grouper emits patterns oldest first; take this pattern's knocks off the front.
        let count = min(pattern.count, pendingKnocks.count)
        let knocks = Array(pendingKnocks.prefix(count))
        pendingKnocks.removeFirst(count)
        if config.requireConsistentPatterns && !PatternConsistency.isConsistent(knocks) {
            appendLog("Ignored \(pattern.count) sounds — they didn't sound like one knock pattern (e.g. a door)")
            return
        }

        let zoneName = pattern.zoneID.flatMap { id in config.zones.first { $0.id == id }?.name }
        let description = "\(pattern.count) knock\(pattern.count == 1 ? "" : "s")" + (zoneName.map { " on \($0)" } ?? "")
        let rules = RuleMatcher.match(pattern, rules: config.rules)
        if Self.debugKnocks { NSLog("KS-DEBUG pattern count=%d consistent matchedRules=%d", pattern.count, rules.count) }
        guard !rules.isEmpty else {
            // A single stray sound isn't worth a log line unless single knocks are used.
            if pattern.count > 1 || config.rules.contains(where: { $0.enabled && $0.knockCount == 1 }) {
                appendLog("\(description) — no action set")
            }
            return
        }
        for rule in rules {
            ActionRunner.run(rule.action)
            appendLog("\(description) → \(rule.name)")
        }
        lastFiredKnocks = knocks
        let firedAt = Date()
        lastFiredAt = firedAt
        // The "Wasn't you?" offer disappears after a minute, so a later click can't mark a real knock.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, self.lastFiredAt == firedAt else { return }
            self.lastFiredAt = nil
            self.lastFiredKnocks = []
        }
        playFeedback()
    }

    /// Starts or stops the microphone when only optional features (listening, sonar) need it.
    private func matchMicrophoneToNeeds() {
        if micNeeded && !micRunning { startMicrophone() }
        if !micNeeded && micRunning {
            audio.stop()
            micRunning = false
        }
    }

    // MARK: - Sonar presence

    private func refreshSonar() {
        if sonarNeeded {
            matchMicrophoneToNeeds()
            if !sonarEmitter.isRunning {
                do { try sonarEmitter.start() } catch { appendLog("Sonar couldn't start: \(error.localizedDescription)") }
            }
            audio.setSonarWatch(SonarEmitter.frequency)
            if config.presence.lockWhenAway, config.presence.canLock,
               let threshold = config.presence.testResult?.threshold,
               let departure = config.presence.testResult?.departureLevel {
                if presenceTracker == nil || presenceTracker?.threshold != threshold
                    || presenceTracker?.departureLevel != departure {
                    // New, or the sonar test was run again: start over with the new calibration.
                    presenceTracker = PresenceTracker(threshold: threshold, departureLevel: departure,
                                                      awaySeconds: config.presence.awaySeconds)
                    someonePresent = true
                } else {
                    presenceTracker?.awaySeconds = config.presence.awaySeconds
                }
            } else {
                presenceTracker = nil
            }
        } else {
            if sonarEmitter.isRunning { sonarEmitter.stop() }
            audio.setSonarWatch(nil)
            presenceTracker = nil
            sonarReading = nil
            someonePresent = true
        }
    }

    private func handleSonarReading(_ reading: SonarAnalyzer.Reading) {
        sonarReading = reading
        switch sonarTest {
        case .sitting: testPresentReadings.append(reading)
        case .leaving: testLeavingReadings.append(reading)
        case .away: testAwayReadings.append(reading)
        default: break
        }
        guard !sonarTestRunning, var tracker = presenceTracker, !guardian.isActive else { return }
        // If the tone is too quiet to measure (Mac muted or volume very low), sonar can't see anyone,
        // so play safe: count it as "still here" rather than locking someone out.
        let toneTooWeak = reading.toneLevel < 0.0008
        let recentInput = toneTooWeak || GuardSystem.secondsSinceAnyInput() < 5
        let change = tracker.update(time: ProcessInfo.processInfo.systemUptime, motion: reading.motion,
                                    recentInput: recentInput, displayHeldAwake: GuardSystem.displayHeldAwake())
        presenceTracker = tracker
        someonePresent = tracker.isPresent
        switch change {
        case .warning:
            guard !screenLocked else { break }
            AlertBanner.shared.show(title: "Are you still there?",
                                    subtitle: "Locking in \(Int(tracker.warningSeconds)) seconds. Move or touch the trackpad to stay.")
            NSSound(named: "Pop")?.play()
            suppressUntil = ProcessInfo.processInfo.systemUptime + 0.5
            appendLog("Sonar: looks like you left — locking in \(Int(tracker.warningSeconds)) s unless you move")
        case .cancelled:
            appendLog("Sonar: you're still here — not locking")
        case .left:
            guard !screenLocked else { break }
            appendLog("Sonar: you walked away — locking your Mac")
            GuardSystem.lockScreen()
        case .returned:
            appendLog("Sonar: welcome back")
            if screenLocked && config.presence.wakeOnReturn { GuardSystem.wakeDisplay() }
        case nil:
            break
        }
    }

    private func screenUnlocked() {
        screenLocked = false
        // Unlocking means you're here: start the "away" clock from now (with the latest calibration).
        if presenceTracker != nil, let threshold = config.presence.testResult?.threshold,
           let departure = config.presence.testResult?.departureLevel {
            presenceTracker = PresenceTracker(threshold: threshold, departureLevel: departure,
                                              awaySeconds: config.presence.awaySeconds)
            someonePresent = true
        }
    }

    /// Guided test: sit for 8 s, walk away, stay away for 10 s. Chimes tell you when to leave and return.
    func startSonarTest() {
        guard !sonarTestRunning else { return }
        if let volume = GuardSystem.currentVolume(), volume.muted || volume.level < 40 {
            volumeBeforeTest = volume
            GuardSystem.setVolume(.init(level: 50, muted: false))
        }
        testPresentReadings = []
        testLeavingReadings = []
        testAwayReadings = []
        sonarTest = .preparing
        // The test needs KnockSense on; put it back the way it was afterwards.
        enabledBeforeSonarTest = config.enabled
        if !config.enabled { config.enabled = true }
        refreshSonar()
        sonarTestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            @MainActor func countdown(_ seconds: Int, _ phase: (Int) -> SonarTestPhase) async -> Bool {
                for left in stride(from: seconds, to: 0, by: -1) {
                    self.sonarTest = phase(left)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return false }
                }
                return true
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)          // let the sonar settle
            guard !Task.isCancelled else { return }
            self.testPresentReadings = []
            guard await countdown(8, { .sitting(secondsLeft: $0) }) else { return }
            NSSound(named: "Tink")?.play()                                // "walk away now"
            self.testLeavingReadings = []
            guard await countdown(8, { .leaving(secondsLeft: $0) }) else { return }
            self.testAwayReadings = []
            guard await countdown(10, { .away(secondsLeft: $0) }) else { return }
            NSSound(named: "Glass")?.play()                               // "come back"
            let result = SonarTestResult.evaluate(present: self.testPresentReadings, leaving: self.testLeavingReadings,
                                                  away: self.testAwayReadings)
            self.finishSonarTest(result)
        }
    }

    func cancelSonarTest() {
        sonarTestTask?.cancel()
        sonarTestTask = nil
        sonarTest = .idle
        restoreVolumeAfterTest()
        endSonarTest()
    }

    /// After the test (finished or cancelled): fresh presence tracking, KnockSense back on or off as
    /// it was, and the tone and microphone only if something still needs them.
    private func endSonarTest() {
        presenceTracker = nil
        if let wasEnabled = enabledBeforeSonarTest, !wasEnabled {
            enabledBeforeSonarTest = nil
            config.enabled = false          // stops listening, tone and microphone
            return
        }
        enabledBeforeSonarTest = nil
        refreshSonar()
        matchMicrophoneToNeeds()
    }

    private func finishSonarTest(_ result: SonarTestResult) {
        sonarTest = .finished(result)
        config.presence.testResult = result
        if !result.works { config.presence.lockWhenAway = false }
        appendLog(result.works ? "Sonar test passed (\(Int(result.separation))× difference)" : "Sonar test: didn't work on this Mac")
        restoreVolumeAfterTest()
        endSonarTest()
    }

    private func restoreVolumeAfterTest() {
        if let volume = volumeBeforeTest { GuardSystem.setVolume(volume) }
        volumeBeforeTest = nil
    }

    // MARK: - "Someone's calling you" and auto-duck

    /// Turns the name listener and the talking detector on or off to match the settings.
    func refreshListenFeatures() {
        let settings = config.listen
        let on = config.enabled && !pausedForSleep
        audio.setSpeechWatch(on && settings.autoDuckEnabled ? .forSensitivity(settings.duckSensitivity) : nil)
        if !(on && settings.autoDuckEnabled), someoneTalking {
            someoneTalking = false
            ducker.release("voice", after: 0)
        }

        let names = settings.nameList
        let wanted = on && settings.nameAlertEnabled && NameListener.authorized && !names.isEmpty
        audio.setForwardsBuffers(wanted)
        if wanted {
            if names != activeNames || settings.localeID != activeLocale {
                nameListener.start(names: names, localeID: settings.localeID)
                activeNames = names
                activeLocale = settings.localeID
            }
        } else {
            if !activeNames.isEmpty { nameListener.stop() }
            activeNames = []
            if settings.nameAlertEnabled && names.isEmpty {
                listenProblem = "Type your name (and nicknames) so KnockSense knows what to listen for."
            } else if settings.nameAlertEnabled && NameListener.denied {
                listenProblem = "Speech Recognition is turned off for KnockSense in System Settings ▸ Privacy & Security."
            } else {
                listenProblem = nil
            }
        }
    }

    /// Turning the name alert on asks for Speech Recognition permission first.
    func setNameAlert(_ on: Bool) {
        if on && !NameListener.authorized {
            Task { @MainActor in
                _ = await NameListener.requestAuthorization()
                self.config.listen.nameAlertEnabled = true
                self.refreshListenFeatures()
            }
        } else {
            config.listen.nameAlertEnabled = on
        }
    }

    private func listeningFeaturesShouldAct() -> Bool {
        guard config.enabled, !guardian.isActive else { return false }
        return !config.listen.headphonesOnly || AudioDevices.headphonesInUse()
    }

    private func speechEvent(_ event: SpeechActivityDetector.Event) {
        switch event {
        case .started:
            guard config.listen.autoDuckEnabled, listeningFeaturesShouldAct() else { return }
            if config.listen.pauseDuckingDuringCalls && AudioDevices.otherAppIsUsingMicrophone() { return }
            someoneTalking = true
            ducker.duck("voice", fraction: config.listen.duckLevel)
        case .ended:
            guard someoneTalking else { return }
            someoneTalking = false
            ducker.release("voice", after: 1.0)
        }
    }

    private func nameHeard(_ name: String) {
        guard config.listen.nameAlertEnabled, listeningFeaturesShouldAct() else { return }
        respondToName(name)
    }

    /// Shows what happens when your name is heard (ignores the headphones setting).
    func simulateNameAlert() {
        respondToName(config.listen.nameList.first ?? "your name")
    }

    private func respondToName(_ name: String) {
        let pause = config.listen.pauseMusicOnName
        AlertBanner.shared.show(title: "Someone said “\(name)”",
                                subtitle: pause ? "Music paused. They might be talking to you." : "They might be talking to you.")
        NSSound(named: "Glass")?.play()
        suppressUntil = ProcessInfo.processInfo.systemUptime + 0.5     // don't hear our own sound as a knock
        if pause {
            ActionRunner.pausePlayers()
            ducker.duck("name", fraction: 0.2)
            ducker.release("name", after: 10)
        }
        appendLog("Heard your name (“\(name)”)")
    }

    private func playFeedback() {
        guard config.playSound else { return }
        NSSound(named: "Tink")?.play()
        // Don't let our own feedback sound be heard as a knock.
        suppressUntil = ProcessInfo.processInfo.systemUptime + 0.35
    }

    private func pulse() {
        flash = true
        flashTask?.cancel()
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self?.flash = false
        }
    }

    func appendLog(_ text: String) {
        log.insert(LogEntry(text: text), at: 0)
        if log.count > 50 { log.removeLast(log.count - 50) }
    }

    // MARK: - Config changes

    private func configDidChange(from old: AppConfig) {
        if config.sensitivity != old.sensitivity {
            motion.updateParams(.forSensitivity(config.sensitivity))
        }
        if config.sensitivity != old.sensitivity || config.verifyKnocks != old.verifyKnocks
            || config.knockPeaks != old.knockPeaks || config.zones != old.zones {
            refreshDetectorParams()
        }
        grouper.gap = config.knockGap
        grouper.maxCount = RuleMatcher.maxKnockCount(in: config.rules)
        if config.zones != old.zones {
            zoneAccuracy = ZoneClassifier.selfTestAccuracy(zones: config.zones)
        }
        if config.enabled != old.enabled {
            if config.enabled { startListening() } else { stopListening() }
        } else if config.detectionSource != old.detectionSource {
            appendLog(config.detectionSource == .motion ? "Switched to the motion sensor" : "Switched to the microphone")
            if config.enabled {
                stopListening()
                startListening()
            }
        } else if config.useBuiltInMic != old.useBuiltInMic {
            audio.preferBuiltInMic = config.useBuiltInMic
            if listening {
                stopListening()
                startListening()
            }
        } else if (config.listen != old.listen || config.presence != old.presence), config.enabled {
            matchMicrophoneToNeeds()
            refreshListenFeatures()
            refreshSonar()
        }
        scheduleSave()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = config
        let store = self.store
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            store.save(snapshot)
        }
    }

    // MARK: - Rules

    func upsert(_ rule: Rule) {
        if let index = config.rules.firstIndex(where: { $0.id == rule.id }) {
            config.rules[index] = rule
        } else {
            config.rules.append(rule)
        }
    }

    func deleteRule(_ id: UUID) {
        config.rules.removeAll { $0.id == id }
    }

    // MARK: - Zones

    func addZone(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        config.zones.append(Zone(name: trimmed.isEmpty ? "Area \(config.zones.count + 1)" : trimmed))
    }

    func deleteZone(_ id: UUID) {
        if training?.zoneID == id { training = nil }
        config.zones.removeAll { $0.id == id }
        // Rules pointing at the deleted area are disabled rather than silently becoming "anywhere".
        for index in config.rules.indices where config.rules[index].zoneID == id {
            config.rules[index].zoneID = nil
            config.rules[index].enabled = false
        }
    }

    func clearSamples(_ id: UUID) {
        if let index = config.zones.firstIndex(where: { $0.id == id }) {
            config.zones[index].samples = []
            config.zones[index].peaks = []
        }
    }

    func startTraining(_ id: UUID) {
        if !config.enabled { config.enabled = true }
        testMode = false
        ignoreButtonClick()
        let existing = config.zones.first { $0.id == id }?.soundSamples ?? []
        trainingCollector = TrainingCollector(existing: existing)
        training = TrainingSession(zoneID: id, total: Self.trainingKnocks, remaining: Self.trainingKnocks)
        grouper.reset()
        pendingKnocks = []
    }

    // MARK: - False-trigger protection

    /// "Teach my knock": the next knocks are recorded as the user's knock signature.
    func startKnockTraining() {
        if !config.enabled { config.enabled = true }
        testMode = false
        ignoreButtonClick()
        // Teaching always starts fresh, so a bad earlier session can't linger.
        config.knockSamples = []
        config.knockPeaks = []
        trainingCollector = TrainingCollector()
        training = TrainingSession(zoneID: nil, total: Self.knockTrainingKnocks, remaining: Self.knockTrainingKnocks)
        grouper.reset()
        pendingKnocks = []
    }

    func clearKnockTraining() {
        config.knockSamples = []
        config.knockPeaks = []
    }

    /// Number of trained knocks the verifier can use with the current microphone.
    var trainedKnockCount: Int {
        let all = config.trainedKnocks
        guard let dim = lastFeatureDimension else { return all.count }
        return all.filter { $0.features.count == dim }.count
    }

    /// Offer "That wasn't me" for a minute after an action ran.
    var canMarkLastAsNotMe: Bool {
        guard let at = lastFiredAt, !lastFiredKnocks.isEmpty else { return false }
        return Date().timeIntervalSince(at) < 60
    }

    func markLastAsNotMe() {
        guard canMarkLastAsNotMe else { return }
        config.rejectedSounds.append(contentsOf: lastFiredKnocks.map(\.features))
        if config.rejectedSounds.count > Self.maxRejectedSounds {
            config.rejectedSounds.removeFirst(config.rejectedSounds.count - Self.maxRejectedSounds)
        }
        lastFiredKnocks = []
        lastFiredAt = nil
        if trainedKnockCount < KnockVerifier.minimumSamples {
            appendLog("Noted. Use “Teach my knock” in Settings so KnockSense can tell your knocks from sounds like that.")
        } else {
            appendLog("Got it — KnockSense will ignore sounds like that from now on.")
        }
    }

    func forgetRejectedSounds() {
        config.rejectedSounds = []
    }

    /// Drops "That wasn't me" sounds that sound just like your taught knocks (marked by mistake).
    private func pruneMistakenRejections() {
        let kept = KnockVerifier.pruneRejected(config.rejectedSounds, knocks: config.trainedKnocks)
        let removed = config.rejectedSounds.count - kept.count
        guard removed > 0 else { return }
        config.rejectedSounds = kept
        appendLog("Removed \(removed) “That wasn't me” sound\(removed == 1 ? "" : "s") that sounded just like your knock")
    }

    func zoneName(_ id: UUID?) -> String? {
        guard let id else { return nil }
        return config.zones.first { $0.id == id }?.name
    }

    /// Samples recorded with the current microphone layout (others are ignored by the classifier).
    func usableSampleCount(_ zone: Zone) -> Int {
        guard let dim = lastFeatureDimension else { return zone.samples.count }
        return zone.samples.filter { $0.count == dim }.count
    }
}
