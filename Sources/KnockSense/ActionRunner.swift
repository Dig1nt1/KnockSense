import AppKit
import ApplicationServices
import KnockCore

/// Executes the action attached to a rule.
enum ActionRunner {
    static func run(_ action: KnockAction) {
        let arg = action.argument.trimmingCharacters(in: .whitespacesAndNewlines)
        switch action.kind {
        case .builtin:
            if let builtin = BuiltinAction(rawValue: arg) { run(builtin) }

        case .openApp:
            if arg.contains("/") {
                let url = URL(fileURLWithPath: (arg as NSString).expandingTildeInPath)
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } else {
                launch("/usr/bin/open", ["-a", arg])
            }

        case .openURL:
            if arg.hasPrefix("/") || arg.hasPrefix("~") {
                NSWorkspace.shared.open(URL(fileURLWithPath: (arg as NSString).expandingTildeInPath))
            } else if let url = URL(string: arg), url.scheme != nil {
                NSWorkspace.shared.open(url)
            } else if let url = URL(string: "https://" + arg) {
                NSWorkspace.shared.open(url)
            }

        case .shell:
            // Login shell so the user's PATH (Homebrew etc.) is available.
            launch("/bin/zsh", ["-lc", arg])

        case .appleScript:
            launch("/usr/bin/osascript", ["-e", arg])

        case .shortcut:
            launch("/usr/bin/shortcuts", ["run", arg])
        }
    }

    static func run(_ action: BuiltinAction) {
        switch action {
        case .playPause: media(key: 16, command: "playpause")            // NX_KEYTYPE_PLAY
        case .nextTrack: media(key: 17, command: "next track")           // NX_KEYTYPE_NEXT
        case .previousTrack: media(key: 18, command: "previous track")   // NX_KEYTYPE_PREVIOUS
        case .volumeUp:
            osascript("set volume output volume ((output volume of (get volume settings)) + 10)")
        case .volumeDown:
            osascript("set volume output volume ((output volume of (get volume settings)) - 10)")
        case .toggleMute:
            osascript("set volume output muted (not (output muted of (get volume settings)))")
        case .lockScreen:
            osascript(#"tell application "System Events" to keystroke "q" using {control down, command down}"#)
        case .sleepDisplay:
            launch("/usr/bin/pmset", ["displaysleepnow"])
        case .screenshotToClipboard:
            // -c: copy to clipboard instead of saving a file; -x: no shutter sound.
            launch("/usr/sbin/screencapture", ["-c", "-x"])
        case .screenshotAreaToClipboard:
            // -i: drag to select an area (Space toggles window mode, Esc cancels).
            launch("/usr/sbin/screencapture", ["-i", "-c"])
        case .screenshot:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
            let file = desktop.appendingPathComponent("Knock Screenshot \(formatter.string(from: Date())).png")
            launch("/usr/sbin/screencapture", ["-x", file.path])
        case .missionControl:
            launch("/usr/bin/open", ["-a", "Mission Control"])
        case .notify:
            osascript(#"display notification "Knock detected!" with title "KnockSense""#)
        }
    }

    // MARK: - Helpers

    /// Pauses Spotify and Music if they're playing (doesn't start anything that's paused).
    static func pausePlayers() {
        osascript("""
        if application "Spotify" is running then
            tell application "Spotify" to if player state is playing then pause
        end if
        if application "Music" is running then
            tell application "Music" to if player state is playing then pause
        end if
        """)
    }

    /// Media key when Accessibility is allowed. Without it, macOS silently drops simulated keys, so tell
    /// Spotify or Music (whichever is running) directly instead.
    private static func media(key: Int, command: String) {
        if AXIsProcessTrusted() {
            postMediaKey(key)
        } else {
            osascript("""
            if application "Spotify" is running then
                tell application "Spotify" to \(command)
            else if application "Music" is running then
                tell application "Music" to \(command)
            end if
            """)
        }
    }

    private static func osascript(_ script: String) {
        launch("/usr/bin/osascript", ["-e", script])
    }

    @discardableResult
    private static func launch(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            NSLog("KnockSense: failed to launch \(path): \(error)")
            return false
        }
    }

    /// Simulates a hardware media key (play/pause, next…). Requires Accessibility permission.
    private static func postMediaKey(_ key: Int) {
        func post(keyDown: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: keyDown ? 0xA00 : 0xB00)
            let data1 = (key << 16) | ((keyDown ? 0xA : 0xB) << 8)
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(keyDown: true)
        post(keyDown: false)
    }
}

enum Permissions {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to Privacy & Security ▸ Accessibility.
    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum InputActivity {
    /// Seconds since the last key press or mouse/trackpad click. Needs no special permission.
    static func secondsSinceLastInput() -> Double {
        // Only real key presses and clicks. (Scroll and drag events fire when a knock jostles the
        // trackpad or a palm touches it, which made every knock look like "typing".)
        let types: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .rightMouseUp, .otherMouseDown]
        return types
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .infinity
    }
}
