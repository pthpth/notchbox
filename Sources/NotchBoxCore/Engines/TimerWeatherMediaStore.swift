import AppKit
@preconcurrency import AVFoundation
import Foundation
import IOKit.pwr_mgt
import SwiftUI

// MARK: - Timer, Pomodoro, Stopwatch, Keep Awake & Procedural Ambient Audio

public enum AmbientSoundKind: String, CaseIterable, Identifiable, Sendable {
    case brownNoise = "Brown Noise"
    case softRain = "Rain"
    case pinkWind = "Wind"
    case focusDrone = "40Hz Focus"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .brownNoise: return "waveform.path"
        case .softRain: return "cloud.rain.fill"
        case .pinkWind: return "wind"
        case .focusDrone: return "brain.head.profile"
        }
    }
}

@MainActor
public final class TimerStore: ObservableObject {
    public enum PomodoroPhase: String, Sendable {
        case idle = "Idle"
        case focus = "Focus"
        case shortBreak = "Short Break"
        case longBreak = "Long Break"
    }

    public static let shared = TimerStore()

    @Published public var remainingSeconds: Int = 0
    @Published public var totalCountdownSeconds: Int = 0
    @Published public var isTimerRunning: Bool = false
    @Published public var pomodoroPhase: PomodoroPhase = .idle
    @Published public var completedPomodorosToday: Int = 0
    @Published public var focusMinutesHistory: [String: Int] = [:] // YYYY-MM-DD -> minutes

    @Published public var stopwatchElapsed: TimeInterval = 0
    @Published public var isStopwatchRunning: Bool = false
    @Published public var stopwatchLaps: [TimeInterval] = []

    @Published public var isKeepAwakeActive: Bool = false
    @Published public var keepAwakeEndDate: Date?

    @Published public var activeAmbientSound: AmbientSoundKind?
    @Published public var ambientVolume: Float = 0.35

    @Published public var eyeBreakReminderEnabled: Bool = false
    @Published public var hydrationReminderEnabled: Bool = false

    private var tickTimer: Timer?
    private var stopwatchStart: Date?
    private var stopwatchAccumulated: TimeInterval = 0
    private var sleepAssertionID: IOPMAssertionID = 0
    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var eyeBreakCounterSec: Int = 0
    private var hydrationCounterSec: Int = 0
    private let statsFile = "focus-stats.json"

    public init() {
        focusMinutesHistory = AppPaths.loadJSON([String: Int].self, from: statsFile) ?? [:]
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onSecondTick()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stopAmbient()
            }
        }
    }

    public func startCountdown(minutes: Int, phase: PomodoroPhase = .idle) {
        let secs = max(1, minutes * 60)
        totalCountdownSeconds = secs
        remainingSeconds = secs
        pomodoroPhase = phase
        isTimerRunning = true
        syncLiveActivity()
    }

    public func startCountdownSeconds(_ seconds: Int, phase: PomodoroPhase = .idle) {
        let secs = max(1, seconds)
        totalCountdownSeconds = secs
        remainingSeconds = secs
        pomodoroPhase = phase
        isTimerRunning = true
        syncLiveActivity()
    }

    public func startPomodoro() {
        startCountdown(minutes: AppSettings.shared.pomodoroFocusMin, phase: .focus)
    }

    public func togglePauseTimer() {
        guard remainingSeconds > 0 else { return }
        isTimerRunning.toggle()
        syncLiveActivity()
    }

    public func resetTimer() {
        isTimerRunning = false
        remainingSeconds = 0
        totalCountdownSeconds = 0
        pomodoroPhase = .idle
        LiveActivityCenter.shared.remove(id: "notchbox.timer")
    }

    // MARK: - Stopwatch

    public func toggleStopwatch() {
        if isStopwatchRunning {
            if let start = stopwatchStart {
                stopwatchAccumulated += Date().timeIntervalSince(start)
            }
            stopwatchStart = nil
            isStopwatchRunning = false
        } else {
            stopwatchStart = Date()
            isStopwatchRunning = true
        }
    }

    public func lapStopwatch() {
        guard stopwatchElapsed > 0 else { return }
        stopwatchLaps.insert(stopwatchElapsed, at: 0)
    }

    public func resetStopwatch() {
        isStopwatchRunning = false
        stopwatchStart = nil
        stopwatchAccumulated = 0
        stopwatchElapsed = 0
        stopwatchLaps.removeAll()
    }

    // MARK: - Keep Awake (IOKit Power Assertion)

    public func setKeepAwake(enabled: Bool, minutes: Int? = nil) {
        if sleepAssertionID != 0 {
            IOPMAssertionRelease(sleepAssertionID)
            sleepAssertionID = 0
        }
        guard enabled else {
            isKeepAwakeActive = false
            keepAwakeEndDate = nil
            LiveActivityCenter.shared.remove(id: "notchbox.keepawake")
            return
        }

        var aid: IOPMAssertionID = 0
        let reason = "NotchBox: Keep Mac Awake" as CFString
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &aid
        )
        if kr == kIOReturnSuccess {
            sleepAssertionID = aid
            isKeepAwakeActive = true
            if let minutes, minutes > 0 {
                keepAwakeEndDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
            } else {
                keepAwakeEndDate = nil
            }
            LiveActivityCenter.shared.upsert(
                LiveActivityItem(
                    id: "notchbox.keepawake",
                    label: "Awake",
                    symbolName: "cup.and.saucer.fill",
                    accentHex: "#FFC861",
                    trailing: .text(minutes != nil ? "\(minutes!)m" : "ON"),
                    targetTab: .home,
                    priority: 40
                )
            )
        }
    }

    // MARK: - Procedural Ambient Sound Synthesizer (Zero external files)

    public func toggleAmbient(_ kind: AmbientSoundKind) {
        if activeAmbientSound == kind {
            stopAmbient()
        } else {
            startAmbient(kind)
        }
    }

    public func startAmbient(_ kind: AmbientSoundKind) {
        stopAmbient()
        let engine = AVAudioEngine()
        let sampleRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate > 0 ? sampleRate : 44100, channels: 2) else { return }

        var brownLastL: Float = 0
        var brownLastR: Float = 0
        var pinkB0: Float = 0, pinkB1: Float = 0, pinkB2: Float = 0
        var phaseL: Double = 0
        var phaseR: Double = 0
        let sr = format.sampleRate

        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                let whiteL = Float.random(in: -1...1)
                let whiteR = Float.random(in: -1...1)
                var outL: Float = 0
                var outR: Float = 0

                switch kind {
                case .brownNoise:
                    brownLastL = (brownLastL + 0.02 * whiteL) / 1.02
                    brownLastR = (brownLastR + 0.02 * whiteR) / 1.02
                    outL = brownLastL * 2.8
                    outR = brownLastR * 2.8
                case .softRain:
                    pinkB0 = 0.99765 * pinkB0 + whiteL * 0.0990460
                    pinkB1 = 0.96300 * pinkB1 + whiteL * 0.2965164
                    pinkB2 = 0.57000 * pinkB2 + whiteL * 1.0526913
                    let drop = Float.random(in: 0...1) > 0.9985 ? Float.random(in: -0.35...0.35) : 0
                    outL = (pinkB0 + pinkB1 + pinkB2 + whiteL * 0.1848) * 0.11 + drop
                    outR = (pinkB0 + pinkB1 + pinkB2 + whiteR * 0.1848) * 0.11 + drop
                case .pinkWind:
                    pinkB0 = 0.997 * pinkB0 + whiteL * 0.08
                    pinkB1 = 0.960 * pinkB1 + whiteR * 0.22
                    let mod = Float(0.65 + 0.35 * sin(phaseL * 0.0005))
                    phaseL += 1
                    outL = (pinkB0 + pinkB1) * 0.22 * mod
                    outR = (pinkB0 + pinkB1) * 0.22 * mod
                case .focusDrone:
                    // 200 Hz Left + 240 Hz Right (40 Hz gamma binaural beat)
                    outL = Float(sin(phaseL)) * 0.18
                    outR = Float(sin(phaseR)) * 0.18
                    phaseL += 2.0 * .pi * 200.0 / sr
                    phaseR += 2.0 * .pi * 240.0 / sr
                }
                if abl.count > 0, let bufL = abl[0].mData?.assumingMemoryBound(to: Float.self) {
                    bufL[frame] = max(-0.95, min(0.95, outL))
                }
                if abl.count > 1, let bufR = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                    bufR[frame] = max(-0.95, min(0.95, outR))
                }
            }
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = ambientVolume
        do {
            try engine.start()
            self.audioEngine = engine
            self.sourceNode = node
            self.activeAmbientSound = kind
        } catch {
            self.activeAmbientSound = nil
        }
    }

    public func updateAmbientVolume(_ v: Float) {
        ambientVolume = v
        audioEngine?.mainMixerNode.outputVolume = v
    }

    public func stopAmbient() {
        audioEngine?.stop()
        audioEngine = nil
        sourceNode = nil
        activeAmbientSound = nil
    }

    // MARK: - Tick

    private func onSecondTick() {
        if isStopwatchRunning, let start = stopwatchStart {
            stopwatchElapsed = stopwatchAccumulated + Date().timeIntervalSince(start)
        }

        if isKeepAwakeActive, let end = keepAwakeEndDate, Date() >= end {
            setKeepAwake(enabled: false)
            NoticeCenter.shared.post(NotchNotice(title: "Keep Awake ended", subtitle: "Your Mac can sleep normally again", symbolName: "cup.and.saucer.fill", colorName: "orange", source: "Timer"))
        }

        if eyeBreakReminderEnabled {
            eyeBreakCounterSec += 1
            if eyeBreakCounterSec >= 1200 { // 20 minutes
                eyeBreakCounterSec = 0
                NoticeCenter.shared.post(NotchNotice(title: "20-20-20 Eye Break", subtitle: "Look 20 ft (6 m) away for 20 seconds", symbolName: "eye.fill", colorName: "green", source: "Wellbeing"))
            }
        }
        if hydrationReminderEnabled {
            hydrationCounterSec += 1
            if hydrationCounterSec >= 2700 { // 45 minutes
                hydrationCounterSec = 0
                NoticeCenter.shared.post(NotchNotice(title: "Drink Water & Stretch", subtitle: "Roll your shoulders and take a quick sip", symbolName: "drop.fill", colorName: "blue", source: "Wellbeing"))
            }
        }

        guard isTimerRunning, remainingSeconds > 0 else { return }
        remainingSeconds -= 1
        syncLiveActivity()

        if remainingSeconds == 0 {
            isTimerRunning = false
            NSSound.beep()
            handleCountdownFinished()
        }
    }

    private func handleCountdownFinished() {
        LiveActivityCenter.shared.remove(id: "notchbox.timer")
        if pomodoroPhase == .focus {
            completedPomodorosToday += 1
            let key = Self.todayKey()
            focusMinutesHistory[key, default: 0] += max(1, totalCountdownSeconds / 60)
            AppPaths.saveJSON(focusMinutesHistory, to: statsFile)
            NoticeCenter.shared.post(NotchNotice(title: "Focus session complete!", subtitle: "Completed \(completedPomodorosToday) session(s) today", symbolName: "brain.head.profile", colorName: "green", source: "Pomodoro"))

            if AppSettings.shared.pomodoroAutoCycle {
                let nextPhase: PomodoroPhase = (completedPomodorosToday % 4 == 0) ? .longBreak : .shortBreak
                let mins = nextPhase == .longBreak ? AppSettings.shared.pomodoroLongBreakMin : AppSettings.shared.pomodoroShortBreakMin
                startCountdown(minutes: mins, phase: nextPhase)
            } else {
                pomodoroPhase = .idle
            }
        } else {
            NoticeCenter.shared.post(NotchNotice(title: "Timer finished", subtitle: pomodoroPhase == .idle ? "Countdown reached 00:00" : "\(pomodoroPhase.rawValue) complete", symbolName: "bell.and.waves.left.and.right.fill", colorName: "blue", source: "Timer"))
            if pomodoroPhase != .idle && AppSettings.shared.pomodoroAutoCycle {
                startPomodoro()
            } else {
                pomodoroPhase = .idle
            }
        }
    }

    private func syncLiveActivity() {
        guard remainingSeconds > 0 else {
            LiveActivityCenter.shared.remove(id: "notchbox.timer")
            return
        }
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        let formatted = String(format: "%02d:%02d", m, s)
        LiveActivityCenter.shared.upsert(
            LiveActivityItem(
                id: "notchbox.timer",
                label: pomodoroPhase == .idle ? "Timer" : pomodoroPhase.rawValue,
                symbolName: pomodoroPhase == .focus ? "brain.head.profile" : "timer",
                accentHex: isTimerRunning ? "#FFFFFF" : "#7A7A80",
                trailing: .text(formatted),
                targetTab: .timer,
                priority: 90
            )
        )
    }

    public static func todayKey() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }
}

// MARK: - Weather (Open-Meteo) & World Clocks

public struct WeatherSnapshot: Codable, Equatable, Sendable {
    public var city: String
    public var temperatureC: Double
    public var apparentC: Double
    public var humidity: Int
    public var windKmh: Double
    public var weatherCode: Int
    public var fetchedAt: Date

    public var conditionText: String {
        switch weatherCode {
        case 0: return "Clear sky"
        case 1, 2, 3: return "Partly cloudy"
        case 45, 48: return "Foggy"
        case 51...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Rain showers"
        case 95...99: return "Thunderstorm"
        default: return "Fair"
        }
    }

    public var symbolName: String {
        switch weatherCode {
        case 0: return "sun.max.fill"
        case 1, 2, 3: return "cloud.sun.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77: return "snowflake"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

public struct WorldClockCity: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var label: String
    public var timeZoneID: String

    public init(id: UUID = UUID(), label: String, timeZoneID: String) {
        self.id = id
        self.label = label
        self.timeZoneID = timeZoneID
    }

    public func formattedTime(at date: Date = Date()) -> String {
        let df = DateFormatter()
        df.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        df.dateFormat = "HH:mm"
        return df.string(from: date)
    }
}

@MainActor
public final class WeatherAndClockStore: ObservableObject {
    public static let shared = WeatherAndClockStore()

    @Published public var weather: WeatherSnapshot?
    @Published public var worldClocks: [WorldClockCity] = []
    @Published public var isFetching: Bool = false

    private let weatherFile = "weather-cache.json"
    private let clocksFile = "world-clocks.json"

    public init() {
        weather = AppPaths.loadJSON(WeatherSnapshot.self, from: weatherFile)
        if let saved = AppPaths.loadJSON([WorldClockCity].self, from: clocksFile), !saved.isEmpty {
            worldClocks = saved
        } else {
            worldClocks = [
                WorldClockCity(label: "UTC", timeZoneID: "UTC"),
                WorldClockCity(label: "London", timeZoneID: "Europe/London"),
                WorldClockCity(label: "Tokyo", timeZoneID: "Asia/Tokyo")
            ]
        }
    }

    public func refreshWeather() async {
        isFetching = true
        defer { isFetching = false }
        let lat = AppSettings.shared.weatherLatitude
        let lon = AppSettings.shared.weatherLongitude
        let city = AppSettings.shared.weatherCity
        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m"
        guard let url = URL(string: urlStr) else { return }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let current = root["current"] as? [String: Any] {
                let snap = WeatherSnapshot(
                    city: city,
                    temperatureC: (current["temperature_2m"] as? Double) ?? 20,
                    apparentC: (current["apparent_temperature"] as? Double) ?? 20,
                    humidity: (current["relative_humidity_2m"] as? Int) ?? 50,
                    windKmh: (current["wind_speed_10m"] as? Double) ?? 8,
                    weatherCode: (current["weather_code"] as? Int) ?? 0,
                    fetchedAt: Date()
                )
                weather = snap
                AppPaths.saveJSON(snap, to: weatherFile)
            }
        } catch {
            // Keep cached weather on offline
        }
    }

    public func searchAndSetCity(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1&language=en&format=json") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let results = root["results"] as? [[String: Any]],
               let first = results.first,
               let name = first["name"] as? String,
               let lat = first["latitude"] as? Double,
               let lon = first["longitude"] as? Double {
                AppSettings.shared.weatherCity = name
                AppSettings.shared.weatherLatitude = lat
                AppSettings.shared.weatherLongitude = lon
                await refreshWeather()
            }
        } catch {}
    }

    public func addClock(label: String, tzID: String) {
        guard TimeZone(identifier: tzID) != nil else { return }
        worldClocks.append(WorldClockCity(label: label, timeZoneID: tzID))
        AppPaths.saveJSON(worldClocks, to: clocksFile)
    }

    public func removeClock(_ id: UUID) {
        worldClocks.removeAll { $0.id == id }
        AppPaths.saveJSON(worldClocks, to: clocksFile)
    }
}

// MARK: - Media Now Playing (Music / Spotify), Synced Lyrics & Camera Mirror

public struct NowPlayingTrack: Equatable, Sendable {
    public var appName: String
    public var title: String
    public var artist: String
    public var album: String
    public var isPlaying: Bool
    public var positionSec: Double
    public var durationSec: Double
}

@MainActor
public final class NowPlayingAndLyricsStore: ObservableObject {
    public static let shared = NowPlayingAndLyricsStore()

    @Published public var track: NowPlayingTrack?
    @Published public var lyricsLines: [String] = []
    @Published public var automationDeniedApp: String?
    private var lastLyricsKey: String = ""
    private var pollTimer: Timer?
    private var tickTimer: Timer?
    private var isPolling = false
    private var mirrorPanel: NSPanel?
    private var mirrorDelegate: MirrorWindowDelegate?
    private var captureSession: AVCaptureSession?
    private var distributedObservers: [NSObjectProtocol] = []
    private var sleepObserver: NSObjectProtocol?

    private final class MirrorWindowDelegate: NSObject, NSWindowDelegate {
        let onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }
        func windowWillClose(_ notification: Notification) { onClose() }
    }

    public init() {
        installDistributedObservers()
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stopCameraMirror()
            }
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollActivePlayers()
            }
        }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, var current = self.track, current.isPlaying else { return }
                if current.durationSec > 0 {
                    current.positionSec = min(current.durationSec, current.positionSec + 1.0)
                } else {
                    current.positionSec += 1.0
                }
                self.track = current
            }
        }
        pollActivePlayers()
    }

    private func installDistributedObservers() {
        let dnc = DistributedNotificationCenter.default()
        let spotifyObs = dnc.addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let parsed = Self.parseDistributedNotification(appName: "Spotify", userInfo: note.userInfo)
            Task { @MainActor in
                self?.applyDistributedUpdate(parsed)
            }
        }
        let musicObs = dnc.addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let parsed = Self.parseDistributedNotification(appName: "Music", userInfo: note.userInfo)
            Task { @MainActor in
                self?.applyDistributedUpdate(parsed)
            }
        }
        distributedObservers = [spotifyObs, musicObs]
    }

    private func applyDistributedUpdate(_ result: DistributedPlaybackUpdate) {
        switch result {
        case .stopped:
            track = nil
        case .track(let t):
            updateTrack(t)
        case .ignored:
            break
        }
    }

    public enum DistributedPlaybackUpdate: Equatable, Sendable {
        case track(NowPlayingTrack)
        case stopped
        case ignored
    }

    nonisolated public static func parseDistributedNotification(appName: String, userInfo: [AnyHashable: Any]?) -> DistributedPlaybackUpdate {
        guard let info = userInfo else { return .ignored }
        let stateRaw = (info["Player State"] as? String)?.lowercased() ?? ""
        if stateRaw == "stopped" {
            return .stopped
        }
        let title = (info["Name"] as? String) ?? ""
        let artist = (info["Artist"] as? String) ?? ""
        let album = (info["Album"] as? String) ?? ""
        guard !title.isEmpty || !artist.isEmpty else { return .ignored }

        let rawDuration = (info["Duration"] as? NSNumber)?.doubleValue
            ?? (info["Total Time"] as? NSNumber)?.doubleValue
            ?? 0
        // Both Spotify ("Duration") and Apple Music ("Total Time") report milliseconds in distributed notifications.
        let durationSec = rawDuration > 1000 ? rawDuration / 1000.0 : rawDuration
        let positionSec = (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0

        return .track(
            NowPlayingTrack(
                appName: appName,
                title: title,
                artist: artist,
                album: album,
                isPlaying: stateRaw == "playing",
                positionSec: max(0, positionSec),
                durationSec: max(0, durationSec)
            )
        )
    }

    public func pollActivePlayers() {
        guard !isPolling else { return }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let spotifyRunning = running.contains("com.spotify.client")
        let musicRunning = running.contains("com.apple.Music")

        if !spotifyRunning && !musicRunning {
            track = nil
            automationDeniedApp = nil
            return
        }

        // If the currently displayed app quit, clear it.
        if let current = track {
            if current.appName == "Spotify" && !spotifyRunning { track = nil }
            if current.appName == "Music" && !musicRunning { track = nil }
        }

        isPolling = true
        Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .utility) { () -> (NowPlayingTrack?, String?, Bool) in
                var sawExplicitStopped = false
                if spotifyRunning {
                    switch Self.queryPlayerNonisolated(appName: "Spotify", isSpotify: true) {
                    case .success(let t): return (t, nil, false)
                    case .denied: return (nil, "Spotify", false)
                    case .stopped: sawExplicitStopped = true
                    case .failed: break
                    }
                }
                if musicRunning {
                    switch Self.queryPlayerNonisolated(appName: "Music", isSpotify: false) {
                    case .success(let t): return (t, nil, false)
                    case .denied: return (nil, "Music", false)
                    case .stopped: sawExplicitStopped = true
                    case .failed: break
                    }
                }
                return (nil, nil, sawExplicitStopped)
            }.value

            guard let self else { return }
            self.isPolling = false
            self.automationDeniedApp = outcome.1
            if let t = outcome.0 {
                self.updateTrack(t)
            } else if outcome.2 && outcome.1 == nil {
                // Only clear if AppleScript succeeded and explicitly confirmed stopped.
                self.track = nil
            }
        }
    }

    public func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    public func playPause() {
        guard let app = track?.appName else { return }
        sendControlCommand(app: app, command: "playpause", delay: 0.3)
    }

    public func nextTrack() {
        guard let app = track?.appName else { return }
        sendControlCommand(app: app, command: "next track", delay: 0.4)
    }

    public func previousTrack() {
        guard let app = track?.appName else { return }
        sendControlCommand(app: app, command: "previous track", delay: 0.4)
    }

    private func sendControlCommand(app: String, command: String, delay: TimeInterval) {
        Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) {
                Self.runAppleScriptNonisolated("tell application \"\(app)\" to \(command)")
            }.value
            if res.errorNumber == -1743 {
                self?.automationDeniedApp = app
                NoticeCenter.shared.post(
                    NotchNotice(
                        title: "Automation permission needed",
                        subtitle: "Allow NotchBox to control \(app) in System Settings → Privacy & Security → Automation",
                        symbolName: "lock.shield",
                        colorName: "orange",
                        source: "Media"
                    )
                )
            } else {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.pollActivePlayers()
            }
        }
    }

    public func stopCameraMirror() {
        let session = captureSession
        captureSession = nil
        if let session {
            DispatchQueue.global(qos: .userInitiated).async {
                session.stopRunning()
            }
        }
        if let panel = mirrorPanel {
            panel.delegate = nil
            mirrorPanel = nil
            mirrorDelegate = nil
            if panel.isVisible {
                panel.close()
            }
        } else {
            mirrorDelegate = nil
        }
    }

    public func toggleCameraMirror() {
        if mirrorPanel != nil || captureSession != nil {
            stopCameraMirror()
            return
        }
        let session = AVCaptureSession()
        session.sessionPreset = .medium
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            NoticeCenter.shared.post(NotchNotice(title: "Camera unavailable", subtitle: "Grant Camera access or check webcam connection", symbolName: "video.slash.fill", colorName: "red", source: "Mirror"))
            return
        }
        session.addInput(input)

        let previewView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 220))
        previewView.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = previewView.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        if let conn = layer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
        previewView.layer?.addSublayer(layer)

        let panel = NSPanel(
            contentRect: NSRect(x: 520, y: 560, width: 320, height: 220),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Mirror"
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.contentView = previewView
        let delegate = MirrorWindowDelegate { [weak self] in
            Task { @MainActor in
                self?.stopCameraMirror()
            }
        }
        panel.delegate = delegate
        self.mirrorDelegate = delegate
        self.mirrorPanel = panel
        self.captureSession = session
        panel.orderFrontRegardless()
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    private func updateTrack(_ newTrack: NowPlayingTrack) {
        track = newTrack
        let key = "\(newTrack.title)|\(newTrack.artist)"
        if AppSettings.shared.enableSyncedLyrics, key != lastLyricsKey, !newTrack.title.isEmpty {
            lastLyricsKey = key
            Task { await fetchLyrics(title: newTrack.title, artist: newTrack.artist) }
        }
    }

    private func fetchLyrics(title: String, artist: String) async {
        guard var comps = URLComponents(string: "https://lrclib.net/api/get") else { return }
        comps.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        guard let url = comps.url else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let raw = (obj["plainLyrics"] as? String) ?? (obj["syncedLyrics"] as? String) ?? ""
                lyricsLines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            }
        } catch {
            lyricsLines = []
        }
    }

    private enum PlayerQueryResult: Sendable {
        case success(NowPlayingTrack)
        case stopped
        case denied
        case failed
    }

    nonisolated private static func queryPlayerNonisolated(appName: String, isSpotify: Bool) -> PlayerQueryResult {
        let durExpr = isSpotify ? "(duration of current track) / 1000" : "duration of current track"
        let scriptSrc = """
        tell application "\(appName)"
            set playerStateStr to (player state as string)
            if playerStateStr is "stopped" then return "STOPPED"
            set trackTitle to name of current track
            set trackArtist to artist of current track
            set trackAlbum to album of current track
            set trackPos to player position
            set trackDur to \(durExpr)
            return playerStateStr & "||" & trackTitle & "||" & trackArtist & "||" & trackAlbum & "||" & (trackPos as string) & "||" & (trackDur as string)
        end tell
        """
        let res = runAppleScriptNonisolated(scriptSrc)
        if res.errorNumber == -1743 {
            return .denied
        }
        if res.errorNumber != nil {
            return .failed
        }
        guard let out = res.output, !out.isEmpty else { return .failed }
        if out == "STOPPED" { return .stopped }
        let parts = out.components(separatedBy: "||")
        guard parts.count >= 6 else { return .failed }
        return .success(
            NowPlayingTrack(
                appName: appName,
                title: parts[1],
                artist: parts[2],
                album: parts[3],
                isPlaying: parts[0].lowercased().contains("playing"),
                positionSec: Double(parts[4]) ?? 0,
                durationSec: Double(parts[5]) ?? 0
            )
        )
    }

    nonisolated private static func runAppleScriptNonisolated(_ src: String) -> (output: String?, errorNumber: Int?) {
        let script = NSAppleScript(source: src)
        var err: NSDictionary?
        let desc = script?.executeAndReturnError(&err)
        if let err {
            let code = (err[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            return (nil, code)
        }
        return (desc?.stringValue, nil)
    }
}
