import AppKit
import CoreAudio
import CoreWLAN
import Darwin
import EventKit
import Foundation
import IOKit.ps
import SwiftUI

// MARK: - 1. CoreAudio Hardware & Volume Manager

public struct AudioEndpointDevice: Identifiable, Equatable, Sendable {
    public let id: AudioDeviceID
    public let name: String
    public let isInput: Bool
    public let isOutput: Bool
}

@MainActor
public final class AudioDeviceManager: ObservableObject {
    public static let shared = AudioDeviceManager()

    @Published public var outputDevices: [AudioEndpointDevice] = []
    @Published public var inputDevices: [AudioEndpointDevice] = []
    @Published public var defaultOutputID: AudioDeviceID = 0
    @Published public var defaultInputID: AudioDeviceID = 0
    @Published public var outputVolume: Float = 0.5
    @Published public var isOutputMuted: Bool = false
    @Published public var isMicMuted: Bool = false

    public init() {
        refresh()
    }

    public func refresh() {
        let all = Self.enumerateDevices()
        outputDevices = all.filter(\.isOutput)
        inputDevices = all.filter(\.isInput)
        defaultOutputID = Self.getDefaultDevice(isInput: false)
        defaultInputID = Self.getDefaultDevice(isInput: true)
        if defaultOutputID != 0 {
            outputVolume = Self.getVolume(deviceID: defaultOutputID, scope: kAudioDevicePropertyScopeOutput)
            isOutputMuted = Self.getMute(deviceID: defaultOutputID, scope: kAudioDevicePropertyScopeOutput)
        }
        if defaultInputID != 0 {
            isMicMuted = Self.getMute(deviceID: defaultInputID, scope: kAudioDevicePropertyScopeInput)
        } else {
            isMicMuted = false
        }
        if !isMicMuted {
            LiveActivityCenter.shared.remove(id: "notchbox.micmute")
        }
    }

    public func selectDefaultDevice(_ id: AudioDeviceID, isInput: Bool) {
        var devID = id
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &devID)
        refresh()
    }

    public func setOutputVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        outputVolume = clamped
        guard defaultOutputID != 0 else { return }
        Self.setVolume(deviceID: defaultOutputID, scope: kAudioDevicePropertyScopeOutput, volume: clamped)
        if clamped > 0 && isOutputMuted {
            setOutputMuted(false)
        }
    }

    public func setOutputMuted(_ muted: Bool) {
        isOutputMuted = muted
        guard defaultOutputID != 0 else { return }
        Self.setMute(deviceID: defaultOutputID, scope: kAudioDevicePropertyScopeOutput, muted: muted)
    }

    public func toggleMicMute() {
        let target = !isMicMuted
        isMicMuted = target
        if defaultInputID != 0 {
            Self.setMute(deviceID: defaultInputID, scope: kAudioDevicePropertyScopeInput, muted: target)
        }
        if target {
            LiveActivityCenter.shared.upsert(
                LiveActivityItem(id: "notchbox.micmute", label: "Mic Muted", symbolName: "mic.slash.fill", accentHex: "#FF6B66", trailing: .badge("MUTE"), targetTab: .sound, priority: 85)
            )
            NoticeCenter.shared.post(NotchNotice(title: "Microphone Muted", symbolName: "mic.slash.fill", colorName: "red", source: "Sound"))
        } else {
            LiveActivityCenter.shared.remove(id: "notchbox.micmute")
            NoticeCenter.shared.post(NotchNotice(title: "Microphone Live", symbolName: "mic.fill", colorName: "green", source: "Sound"))
        }
    }

    private static func enumerateDevices() -> [AudioEndpointDevice] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return [] }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            let name = getDeviceName(id)
            let inCh = channelCount(id, scope: kAudioDevicePropertyScopeInput)
            let outCh = channelCount(id, scope: kAudioDevicePropertyScopeOutput)
            guard inCh > 0 || outCh > 0 else { return nil }
            return AudioEndpointDevice(id: id, name: name, isInput: inCh > 0, isOutput: outCh > 0)
        }
    }

    private static func getDeviceName(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: CFString = "Audio Device" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        _ = withUnsafeMutablePointer(to: &cfName) { ptr in
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, ptr)
        }
        return cfName as String
    }

    private static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func getDefaultDevice(isInput: Bool) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private static func getVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float {
        for ch: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: ch)
            if AudioObjectHasProperty(deviceID, &addr) {
                var vol: Float32 = 0.5
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
                    return vol
                }
            }
        }
        return 0.5
    }

    private static func setVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float) {
        var vol: Float32 = volume
        let size = UInt32(MemoryLayout<Float32>.size)
        for ch: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: scope, mElement: ch)
            if AudioObjectHasProperty(deviceID, &addr) {
                AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &vol)
            }
        }
    }

    private static func getMute(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var val: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &val)
        return val != 0
    }

    private static func setMute(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, muted: Bool) {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(deviceID, &addr) else { return }
        var val: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
    }
}

// MARK: - 2. Screen Capture & Screen OCR Engine

@MainActor
public final class CaptureManager: ObservableObject {
    public enum Mode: String, Sendable {
        case area
        case window
        case fullscreen
        case ocrText
    }

    public static let shared = CaptureManager()

    @Published public var recentCaptures: [URL] = []
    @Published public var isRecordingVideo: Bool = false
    private var recordingProcess: Process?

    public init() {
        loadRecent()
    }

    public func capture(_ mode: Mode) {
        NotchViewModel.shared.close(force: true)
        let dir = AppPaths.subfolder("Captures")
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let outURL = dir.appendingPathComponent("Capture-\(stamp).png")

        var args: [String] = []
        switch mode {
        case .area, .ocrText: args = ["-i", outURL.path]
        case .window: args = ["-i", "-w", outURL.path]
        case .fullscreen: args = ["-x", outURL.path]
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = args
            try? proc.run()
            proc.waitUntilExit()

            Task { @MainActor in
                guard FileManager.default.fileExists(atPath: outURL.path) else { return }
                if mode == .ocrText {
                    if let text = try? FileToolsEngine.recognizeTextInImageURL(outURL), !text.isEmpty {
                        ClipboardStore.shared.copyText(text)
                        NoticeCenter.shared.post(NotchNotice(title: "Copied Screen Text", subtitle: "\(text.count) characters recognized", symbolName: "doc.text.viewfinder", colorName: "green", source: "Capture"))
                    } else {
                        NoticeCenter.shared.post(NotchNotice(title: "No text detected", subtitle: "Could not read text in selection", symbolName: "exclamationmark.triangle.fill", colorName: "orange", source: "Capture"))
                    }
                    try? FileManager.default.removeItem(at: outURL)
                } else {
                    self.recentCaptures.insert(outURL, at: 0)
                    ShelfStore.shared.addURLs([outURL])
                    if let img = NSImage(contentsOf: outURL) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([img])
                    }
                }
            }
        }
    }

    public func stopVideoRecordingIfRunning() {
        if isRecordingVideo, let proc = recordingProcess {
            proc.interrupt()
            isRecordingVideo = false
            recordingProcess = nil
            LiveActivityCenter.shared.remove(id: "notchbox.recording")
        }
    }

    public func toggleVideoRecording() {
        if isRecordingVideo, let proc = recordingProcess {
            proc.interrupt()
            return
        }
        NotchViewModel.shared.close(force: true)
        let dir = AppPaths.subfolder("Captures")
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let outURL = dir.appendingPathComponent("Recording-\(stamp).mov")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-v", outURL.path]
        recordingProcess = proc
        isRecordingVideo = true

        LiveActivityCenter.shared.upsert(
            LiveActivityItem(id: "notchbox.recording", label: "Recording", symbolName: "record.circle.fill", accentHex: "#FF6B66", trailing: .badge("REC"), targetTab: nil, priority: 95)
        )

        DispatchQueue.global(qos: .userInitiated).async {
            try? proc.run()
            proc.waitUntilExit()
            Task { @MainActor in
                self.isRecordingVideo = false
                self.recordingProcess = nil
                LiveActivityCenter.shared.remove(id: "notchbox.recording")
                if FileManager.default.fileExists(atPath: outURL.path) {
                    self.recentCaptures.insert(outURL, at: 0)
                    ShelfStore.shared.addURLs([outURL])
                }
            }
        }
    }

    private func loadRecent() {
        let dir = AppPaths.subfolder("Captures")
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) {
            recentCaptures = files.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
    }
}

// MARK: - 3. Calendar & Reminders (EventKit)

public struct CalendarEventSummary: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let calendarTitle: String
}

public struct ReminderSummary: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let isCompleted: Bool
}

@MainActor
public final class CalendarManager: ObservableObject {
    public static let shared = CalendarManager()

    @Published public var upcomingEvents: [CalendarEventSummary] = []
    @Published public var reminders: [ReminderSummary] = []
    @Published public var calendarAuthorized: Bool = false
    @Published public var remindersAuthorized: Bool = false

    private let store = EKEventStore()

    public init() {
        checkExistingAccess()
    }

    public func checkExistingAccess() {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        calendarAuthorized = (calStatus == .fullAccess)
        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        remindersAuthorized = (remStatus == .fullAccess)
        if calendarAuthorized { reloadEvents() }
        if remindersAuthorized { Task { await reloadReminders() } }
    }

    public func requestCalendarAccess() async {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        calendarAuthorized = granted
        if granted { reloadEvents() }
    }

    public func requestRemindersAccess() async {
        let granted = (try? await store.requestFullAccessToReminders()) ?? false
        remindersAuthorized = granted
        if granted { await reloadReminders() }
    }

    public func reloadEvents() {
        guard calendarAuthorized else { return }
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: 3, to: now) ?? now.addingTimeInterval(86400 * 3)
        let pred = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        let events = store.events(matching: pred).sorted { $0.startDate < $1.startDate }
        upcomingEvents = events.prefix(15).map {
            CalendarEventSummary(
                id: $0.eventIdentifier ?? UUID().uuidString,
                title: $0.title ?? "Untitled Event",
                startDate: $0.startDate,
                endDate: $0.endDate,
                isAllDay: $0.isAllDay,
                calendarTitle: $0.calendar.title
            )
        }
    }

    public func reloadReminders() async {
        guard remindersAuthorized else { return }
        let pred = store.predicateForReminders(in: nil)
        let fetched: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { list in
                cont.resume(returning: list ?? [])
            }
        }
        reminders = fetched.filter { !$0.isCompleted }.prefix(20).map {
            ReminderSummary(id: $0.calendarItemIdentifier, title: $0.title ?? "Reminder", isCompleted: $0.isCompleted)
        }
    }

    public func addQuickReminder(_ title: String) async {
        guard remindersAuthorized, !title.isEmpty, let cal = store.defaultCalendarForNewReminders() else { return }
        let rem = EKReminder(eventStore: store)
        rem.title = title
        rem.calendar = cal
        try? store.save(rem, commit: true)
        await reloadReminders()
    }

    public func completeReminder(_ id: String) async {
        guard let item = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        item.isCompleted = true
        try? store.save(item, commit: true)
        await reloadReminders()
    }
}

// MARK: - 4. Local Claude Code Log & Usage Monitor (~/.claude/projects)

public struct ClaudeSessionSummary: Identifiable, Sendable {
    public let id: String
    public var project: String
    public var title: String
    public var model: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var updatedAt: Date

    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }

    public var estimatedAPICostUSD: Double {
        // Approximate Sonnet/Opus blended list-price estimate per 1M tokens
        let isOpus = model.lowercased().contains("opus")
        let inRate = isOpus ? 15.0 : 3.0
        let outRate = isOpus ? 75.0 : 15.0
        let cacheReadRate = inRate * 0.1
        let cacheWriteRate = inRate * 1.25
        return (Double(inputTokens) * inRate + Double(outputTokens) * outRate + Double(cacheReadTokens) * cacheReadRate + Double(cacheWriteTokens) * cacheWriteRate) / 1_000_000.0
    }
}

@MainActor
public final class ClaudeMonitor: ObservableObject {
    public static let shared = ClaudeMonitor()

    @Published public var sessions: [ClaudeSessionSummary] = []
    @Published public var last5hTokens: Int = 0
    @Published public var totalEstimatedUSD: Double = 0
    @Published public var claudeRootPath: String = (NSHomeDirectory() as NSString).appendingPathComponent(".claude/projects")

    public init() {
        rescan()
    }

    public func rescan() {
        let rootURL = URL(fileURLWithPath: claudeRootPath)
        guard FileManager.default.fileExists(atPath: rootURL.path) else {
            sessions = []
            last5hTokens = 0
            totalEstimatedUSD = 0
            return
        }

        let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var jsonlFiles: [(url: URL, mtime: Date)] = []
        while let fileURL = enumerator?.nextObject() as? URL {
            if fileURL.pathExtension == "jsonl" {
                let mtime = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                jsonlFiles.append((fileURL, mtime))
            }
        }
        jsonlFiles.sort { $0.mtime > $1.mtime }

        var parsed: [ClaudeSessionSummary] = []
        let fiveHoursAgo = Date().addingTimeInterval(-5 * 3600)
        var windowTokens = 0

        for entry in jsonlFiles.prefix(30) {
            if let s = Self.parseSessionFile(entry.url, mtime: entry.mtime) {
                parsed.append(s)
                if s.updatedAt >= fiveHoursAgo {
                    windowTokens += s.totalTokens
                }
            }
        }
        sessions = parsed
        last5hTokens = windowTokens
        totalEstimatedUSD = parsed.reduce(0) { $0 + $1.estimatedAPICostUSD }
    }

    private static func parseSessionFile(_ url: URL, mtime: Date) -> ClaudeSessionSummary? {
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8) else { return nil }
        let sessionID = url.deletingPathExtension().lastPathComponent
        let project = url.deletingLastPathComponent().lastPathComponent
        var title = sessionID
        var model = "claude"
        var inTok = 0, outTok = 0, cRead = 0, cWrite = 0

        for line in content.split(separator: "\n").prefix(600) {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            if let summary = obj["summary"] as? String, !summary.isEmpty {
                title = summary
            }
            if let msg = obj["message"] as? [String: Any] {
                if let m = msg["model"] as? String { model = m }
                if let usage = msg["usage"] as? [String: Any] {
                    inTok += (usage["input_tokens"] as? Int) ?? 0
                    outTok += (usage["output_tokens"] as? Int) ?? 0
                    cRead += (usage["cache_read_input_tokens"] as? Int) ?? 0
                    cWrite += (usage["cache_creation_input_tokens"] as? Int) ?? 0
                }
                if title == sessionID,
                   (obj["type"] as? String) == "user",
                   let text = msg["content"] as? String {
                    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    // Skip system/command wrappers like <local-command-caveat>, <command-name>, etc.
                    if !cleaned.isEmpty && !cleaned.hasPrefix("<") {
                        let firstLine = cleaned.components(separatedBy: .newlines).first ?? cleaned
                        title = String(firstLine.prefix(70))
                    }
                }
            }
        }
        guard inTok + outTok + cRead + cWrite > 0 || title != sessionID else { return nil }
        return ClaudeSessionSummary(
            id: sessionID,
            project: project,
            title: title,
            model: model,
            inputTokens: inTok,
            outputTokens: outTok,
            cacheReadTokens: cRead,
            cacheWriteTokens: cWrite,
            updatedAt: mtime
        )
    }
}

// MARK: - 5. Live System Telemetry & Localhost Listening Ports

public struct ListeningPortInfo: Identifiable, Equatable, Sendable {
    public var id: String { "\(pid):\(port)" }
    public let command: String
    public let pid: Int32
    public let port: Int
    public let address: String
}

@MainActor
public final class SystemStatsMonitor: ObservableObject {
    public static let shared = SystemStatsMonitor()

    @Published public var cpuPercent: Double = 0
    @Published public var loadAverages: (Double, Double, Double) = (0, 0, 0)
    @Published public var memoryUsedGB: Double = 0
    @Published public var memoryTotalGB: Double = 16
    @Published public var swapUsedMB: Double = 0
    @Published public var diskFreeGB: Double = 0
    @Published public var diskTotalGB: Double = 0
    @Published public var batteryPercent: Int?
    @Published public var isCharging: Bool = false
    @Published public var wifiSSID: String = "Wi-Fi"
    @Published public var netDownKBps: Double = 0
    @Published public var netUpKBps: Double = 0
    @Published public var cpuHistory: [Double] = Array(repeating: 0, count: 30)
    @Published public var listeningPorts: [ListeningPortInfo] = []

    private var prevCPUTicks: (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetBytes: (ibytes: UInt64, obytes: UInt64, time: TimeInterval)?
    private var sampleTimer: Timer?
    private var tickCount: Int = 0

    public init() {
        memoryTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        sampleNow()
        refreshPorts()
        sampleTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
    }

    public func sampleNow() {
        sampleCPU()
        sampleLoadAvg()
        sampleMemory()
        sampleDisk()
        sampleBattery()
        sampleNetwork()
        tickCount += 1
        if tickCount % 5 == 0 {
            wifiSSID = CWWiFiClient.shared().interface()?.ssid() ?? "Wi-Fi / Ethernet"
        }
    }

    public func refreshPorts() {
        DispatchQueue.global(qos: .utility).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            proc.arguments = ["-iTCP", "-sTCP:LISTEN", "-P", "-n"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""

            var found: [ListeningPortInfo] = []
            var seen = Set<String>()
            for line in text.split(separator: "\n").dropFirst() {
                let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
                guard cols.count >= 9, let pid = Int32(cols[1]) else { continue }
                let nameCol = cols[cols.count - 2] // e.g. 127.0.0.1:52526
                if let colon = nameCol.lastIndex(of: ":"),
                   let port = Int(nameCol[nameCol.index(after: colon)...]) {
                    let key = "\(pid):\(port)"
                    if seen.insert(key).inserted {
                        found.append(ListeningPortInfo(command: cols[0], pid: pid, port: port, address: String(nameCol[..<colon])))
                    }
                }
            }
            found.sort { $0.port < $1.port }
            Task { @MainActor in
                self.listeningPorts = found
            }
        }
    }

    public func terminateProcess(pid: Int32) {
        guard pid > 1 && pid != ProcessInfo.processInfo.processIdentifier else { return }
        kill(pid, SIGTERM)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.refreshPorts()
        }
    }

    public func snapshotJSON() -> [String: Any] {
        [
            "cpu_percent": round(cpuPercent * 10) / 10,
            "load_avg_1m": round(loadAverages.0 * 100) / 100,
            "memory_used_gb": round(memoryUsedGB * 100) / 100,
            "memory_total_gb": round(memoryTotalGB * 100) / 100,
            "swap_used_mb": round(swapUsedMB),
            "disk_free_gb": round(diskFreeGB * 10) / 10,
            "disk_total_gb": round(diskTotalGB * 10) / 10,
            "battery_percent": batteryPercent as Any,
            "is_charging": isCharging,
            "net_down_kbps": round(netDownKBps * 10) / 10,
            "net_up_kbps": round(netUpKBps * 10) / 10,
            "listening_ports_count": listeningPorts.count
        ]
    }

    private func sampleCPU() {
        var cpuInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &cpuInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let user = UInt64(cpuInfo.cpu_ticks.0)
        let sys = UInt64(cpuInfo.cpu_ticks.1)
        let idle = UInt64(cpuInfo.cpu_ticks.2)
        let nice = UInt64(cpuInfo.cpu_ticks.3)

        if let prev = prevCPUTicks {
            let dUser = user - prev.user
            let dSys = sys - prev.sys
            let dIdle = idle - prev.idle
            let dNice = nice - prev.nice
            let total = dUser + dSys + dIdle + dNice
            if total > 0 {
                let pct = Double(dUser + dSys + dNice) / Double(total) * 100.0
                cpuPercent = min(100, max(0, pct))
                cpuHistory.append(cpuPercent)
                if cpuHistory.count > 30 { cpuHistory.removeFirst() }
            }
        }
        prevCPUTicks = (user, sys, idle, nice)
    }

    private func sampleLoadAvg() {
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            loadAverages = (loads[0], loads[1], loads[2])
        }
    }

    private func sampleMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        if kr == KERN_SUCCESS {
            var pageSize: vm_size_t = 0
            host_page_size(mach_host_self(), &pageSize)
            let usedPages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
            memoryUsedGB = Double(usedPages * UInt64(pageSize)) / 1_073_741_824.0
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            swapUsedMB = Double(swap.xsu_used) / 1_048_576.0
        }
    }

    private func sampleDisk() {
        let root = URL(fileURLWithPath: "/")
        if let vals = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            diskFreeGB = Double(vals.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000.0
            diskTotalGB = Double(vals.volumeTotalCapacity ?? 0) / 1_000_000_000.0
        }
    }

    private func sampleBattery() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] else {
            batteryPercent = nil
            return
        }
        if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
           let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
            batteryPercent = Int(Double(cur) / Double(maxCap) * 100.0)
        }
        isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
    }

    private func sampleNetwork() {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return }
        defer { freeifaddrs(ifaddrPtr) }

        var inBytes: UInt64 = 0
        var outBytes: UInt64 = 0
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let addr = cur {
            let name = String(cString: addr.pointee.ifa_name)
            if !name.hasPrefix("lo"),
               let sa = addr.pointee.ifa_addr,
               sa.pointee.sa_family == UInt8(AF_LINK),
               let data = addr.pointee.ifa_data {
                let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                inBytes += UInt64(ifData.ifi_ibytes)
                outBytes += UInt64(ifData.ifi_obytes)
            }
            cur = addr.pointee.ifa_next
        }

        let now = ProcessInfo.processInfo.systemUptime
        if let prev = prevNetBytes, now > prev.time, inBytes >= prev.ibytes, outBytes >= prev.obytes {
            let dt = now - prev.time
            netDownKBps = Double(inBytes - prev.ibytes) / 1024.0 / dt
            netUpKBps = Double(outBytes - prev.obytes) / 1024.0 / dt
        }
        prevNetBytes = (inBytes, outBytes, now)
    }
}
