import CoreAudio
import Foundation
import SwiftUI

// MARK: - Sound Profile Model

public struct SoundProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var volume: Float
    public var outputDeviceName: String?
    public var inputDeviceName: String?
    public var micMuted: Bool
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        volume: Float,
        outputDeviceName: String? = nil,
        inputDeviceName: String? = nil,
        micMuted: Bool = false,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.volume = SoundControlsStore.clampVolume(volume)
        self.outputDeviceName = outputDeviceName
        self.inputDeviceName = inputDeviceName
        self.micMuted = micMuted
        self.isBuiltIn = isBuiltIn
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, volume, outputDeviceName, inputDeviceName, micMuted, isBuiltIn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        let rawVolume = try c.decode(Float.self, forKey: .volume)
        volume = SoundControlsStore.clampVolume(rawVolume)
        outputDeviceName = try c.decodeIfPresent(String.self, forKey: .outputDeviceName)
        inputDeviceName = try c.decodeIfPresent(String.self, forKey: .inputDeviceName)
        micMuted = try c.decodeIfPresent(Bool.self, forKey: .micMuted) ?? false
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
    }
}

// MARK: - Sound Controls Store

@MainActor
public final class SoundControlsStore: ObservableObject {
    public static let shared = SoundControlsStore()

    public nonisolated static let profilesFilename = "sound-profiles.json"

    private enum DefaultsKey {
        static let showMicMutePill = "notchbox.sound.showMicMutePill"
        static let showVolumeHUDNotice = "notchbox.sound.showVolumeHUDNotice"
        static let stepSizePercent = "notchbox.sound.stepSizePercent"
    }

    public nonisolated static let quickVolumeSteps: [(label: String, value: Float)] = [
        ("Mute", 0.0),
        ("25%", 0.25),
        ("50%", 0.50),
        ("75%", 0.75),
        ("100%", 1.0)
    ]

    public nonisolated static var defaultProfiles: [SoundProfile] {
        [
            SoundProfile(
                id: UUID(uuidString: "A1000001-0000-4000-8000-000000000001") ?? UUID(),
                name: "Focus",
                volume: 0.45,
                outputDeviceName: nil,
                inputDeviceName: nil,
                micMuted: true,
                isBuiltIn: true
            ),
            SoundProfile(
                id: UUID(uuidString: "A1000001-0000-4000-8000-000000000002") ?? UUID(),
                name: "Meeting",
                volume: 0.70,
                outputDeviceName: nil,
                inputDeviceName: nil,
                micMuted: false,
                isBuiltIn: true
            ),
            SoundProfile(
                id: UUID(uuidString: "A1000001-0000-4000-8000-000000000003") ?? UUID(),
                name: "Quiet",
                volume: 0.20,
                outputDeviceName: nil,
                inputDeviceName: nil,
                micMuted: true,
                isBuiltIn: true
            )
        ]
    }

    // CoreAudio extended state (read-only on init; never mutates live system audio in init)
    @Published public var inputGain: Float = 0.5
    @Published public var inputGainSupported: Bool = false
    @Published public var outputBalance: Float = 0.5
    @Published public var balanceSupported: Bool = false
    @Published public var systemAlertDeviceID: AudioDeviceID = 0

    // Profiles
    @Published public var profiles: [SoundProfile] = []
    @Published public var activeProfileID: UUID? = nil

    // Persisted sound options (UserDefaults notchbox.sound.*)
    @Published public var showMicMutePill: Bool {
        didSet {
            defaults.set(showMicMutePill, forKey: DefaultsKey.showMicMutePill)
            syncMicMutePillIfNeeded()
        }
    }

    @Published public var showVolumeHUDNotice: Bool {
        didSet {
            defaults.set(showVolumeHUDNotice, forKey: DefaultsKey.showVolumeHUDNotice)
        }
    }

    @Published public var stepSizePercent: Int {
        didSet {
            let normalized = Self.normalizeStepSize(stepSizePercent)
            if stepSizePercent != normalized {
                stepSizePercent = normalized
                return
            }
            defaults.set(normalized, forKey: DefaultsKey.stepSizePercent)
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults.object(forKey: DefaultsKey.showMicMutePill) == nil {
            self.showMicMutePill = true
        } else {
            self.showMicMutePill = defaults.bool(forKey: DefaultsKey.showMicMutePill)
        }

        if defaults.object(forKey: DefaultsKey.showVolumeHUDNotice) == nil {
            self.showVolumeHUDNotice = false
        } else {
            self.showVolumeHUDNotice = defaults.bool(forKey: DefaultsKey.showVolumeHUDNotice)
        }

        let storedStep = defaults.integer(forKey: DefaultsKey.stepSizePercent)
        self.stepSizePercent = storedStep == 0 ? 5 : Self.normalizeStepSize(storedStep)

        self.profiles = Self.loadStoredProfiles()
        refreshHardwareStateOnly()
    }

    // MARK: - Refresh

    public func refresh() {
        AudioDeviceManager.shared.refresh()
        refreshHardwareStateOnly()
    }

    private func refreshHardwareStateOnly() {
        let audio = AudioDeviceManager.shared
        systemAlertDeviceID = Self.getSystemAlertDevice()

        if audio.defaultInputID != 0, let gain = Self.readInputGain(deviceID: audio.defaultInputID) {
            inputGainSupported = true
            inputGain = Self.clampVolume(gain)
        } else {
            inputGainSupported = false
        }

        if audio.defaultOutputID != 0, let pan = Self.readStereoBalance(deviceID: audio.defaultOutputID) {
            balanceSupported = true
            outputBalance = Self.clampBalance(pan)
        } else {
            balanceSupported = false
            outputBalance = 0.5
        }
    }

    // MARK: - Extended CoreAudio Controls

    public func setInputGain(_ value: Float) {
        let clamped = Self.clampVolume(value)
        inputGain = clamped
        let inputID = AudioDeviceManager.shared.defaultInputID
        guard inputID != 0 else { return }
        Self.writeInputGain(deviceID: inputID, gain: clamped)
    }

    public func setOutputBalance(_ value: Float) {
        let clamped = Self.clampBalance(value)
        outputBalance = clamped
        let outputID = AudioDeviceManager.shared.defaultOutputID
        guard outputID != 0 else { return }
        Self.writeStereoBalance(deviceID: outputID, balance: clamped)
    }

    public func resetOutputBalance() {
        setOutputBalance(0.5)
    }

    public func selectSystemAlertDevice(_ id: AudioDeviceID) {
        guard id != 0 else { return }
        var devID = id
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &devID
        )
        systemAlertDeviceID = Self.getSystemAlertDevice()
    }

    public func applyQuickVolume(_ value: Float) {
        let clamped = Self.clampVolume(value)
        let audio = AudioDeviceManager.shared
        if clamped <= 0.001 {
            audio.setOutputMuted(true)
            postVolumeNoticeIfEnabled(title: "Output Muted", symbol: "speaker.slash.fill")
        } else {
            audio.setOutputVolume(clamped)
            let pct = Int((clamped * 100).rounded())
            postVolumeNoticeIfEnabled(title: "Volume \(pct)%", symbol: "speaker.wave.2.fill")
        }
    }

    public func stepOutputVolume(direction: Int) {
        let audio = AudioDeviceManager.shared
        let delta = Float(stepSizePercent) / 100.0 * Float(direction)
        let base: Float = audio.isOutputMuted && direction > 0 ? 0 : audio.outputVolume
        let target = Self.clampVolume(base + delta)
        if target <= 0.001 {
            audio.setOutputVolume(0)
            audio.setOutputMuted(true)
            postVolumeNoticeIfEnabled(title: "Output Muted", symbol: "speaker.slash.fill")
        } else {
            audio.setOutputVolume(target)
            let pct = Int((target * 100).rounded())
            postVolumeNoticeIfEnabled(title: "Volume \(pct)%", symbol: "speaker.wave.2.fill")
        }
    }

    public func toggleMicMute() {
        AudioDeviceManager.shared.toggleMicMute()
        if !showMicMutePill {
            LiveActivityCenter.shared.remove(id: "notchbox.micmute")
        }
    }

    // MARK: - Sound Profiles

    public var currentOutputDeviceName: String? {
        let audio = AudioDeviceManager.shared
        return audio.outputDevices.first(where: { $0.id == audio.defaultOutputID })?.name
    }

    public var currentInputDeviceName: String? {
        let audio = AudioDeviceManager.shared
        return audio.inputDevices.first(where: { $0.id == audio.defaultInputID })?.name
    }

    public var systemAlertDeviceName: String {
        let audio = AudioDeviceManager.shared
        return audio.outputDevices.first(where: { $0.id == systemAlertDeviceID })?.name ?? "System Default"
    }

    @discardableResult
    public func saveCurrentProfile(named rawName: String) -> SoundProfile {
        let audio = AudioDeviceManager.shared
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Profile \(profiles.count + 1)" : trimmed

        let profile = SoundProfile(
            name: name,
            volume: audio.isOutputMuted ? 0 : audio.outputVolume,
            outputDeviceName: currentOutputDeviceName,
            inputDeviceName: currentInputDeviceName,
            micMuted: audio.isMicMuted,
            isBuiltIn: false
        )

        if let idx = profiles.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame && !$0.isBuiltIn }) {
            profiles[idx] = SoundProfile(
                id: profiles[idx].id,
                name: name,
                volume: profile.volume,
                outputDeviceName: profile.outputDeviceName,
                inputDeviceName: profile.inputDeviceName,
                micMuted: profile.micMuted,
                isBuiltIn: false
            )
            activeProfileID = profiles[idx].id
        } else {
            profiles.append(profile)
            activeProfileID = profile.id
        }

        persistProfiles()
        return profile
    }

    public func deleteProfile(id: UUID) {
        profiles.removeAll { $0.id == id }
        if activeProfileID == id {
            activeProfileID = nil
        }
        persistProfiles()
    }

    /// Explicitly applies a saved profile. Never called automatically on init.
    public func applyProfile(_ profile: SoundProfile) {
        let audio = AudioDeviceManager.shared
        audio.refresh()

        if let outID = Self.matchingDeviceID(named: profile.outputDeviceName, in: audio.outputDevices),
           outID != audio.defaultOutputID {
            audio.selectDefaultDevice(outID, isInput: false)
        }

        if let inID = Self.matchingDeviceID(named: profile.inputDeviceName, in: audio.inputDevices),
           inID != audio.defaultInputID {
            audio.selectDefaultDevice(inID, isInput: true)
        }

        let targetVol = Self.clampVolume(profile.volume)
        if targetVol <= 0.001 {
            audio.setOutputMuted(true)
        } else {
            audio.setOutputVolume(targetVol)
        }

        if audio.isMicMuted != profile.micMuted {
            toggleMicMute()
        }

        activeProfileID = profile.id
        refreshHardwareStateOnly()

        NoticeCenter.shared.post(
            NotchNotice(
                title: "Profile: \(profile.name)",
                subtitle: "\(Int((targetVol * 100).rounded()))% · \(profile.micMuted ? "Mic Muted" : "Mic Live")",
                symbolName: "slider.horizontal.3",
                colorName: "blue",
                source: "Sound",
                targetTab: .sound
            )
        )
    }

    private func persistProfiles() {
        AppPaths.saveJSON(profiles, to: Self.profilesFilename)
    }

    private static func loadStoredProfiles() -> [SoundProfile] {
        let url = AppPaths.file(profilesFilename)
        if FileManager.default.fileExists(atPath: url.path),
           let loaded = AppPaths.loadJSON([SoundProfile].self, from: profilesFilename) {
            return loaded
        }
        return defaultProfiles
    }

    private func syncMicMutePillIfNeeded() {
        let audio = AudioDeviceManager.shared
        if !showMicMutePill {
            LiveActivityCenter.shared.remove(id: "notchbox.micmute")
        } else if audio.isMicMuted {
            LiveActivityCenter.shared.upsert(
                LiveActivityItem(
                    id: "notchbox.micmute",
                    label: "Mic Muted",
                    symbolName: "mic.slash.fill",
                    accentHex: "#FF6B66",
                    trailing: .badge("MUTE"),
                    targetTab: .sound,
                    priority: 85
                )
            )
        }
    }

    private func postVolumeNoticeIfEnabled(title: String, symbol: String) {
        guard showVolumeHUDNotice else { return }
        NoticeCenter.shared.post(
            NotchNotice(
                title: title,
                symbolName: symbol,
                colorName: "blue",
                source: "Sound",
                targetTab: .sound
            )
        )
    }

    // MARK: - Pure Testable Helpers

    public nonisolated static func clampVolume(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    public nonisolated static func clampBalance(_ value: Float) -> Float {
        guard value.isFinite else { return 0.5 }
        return min(1, max(0, value))
    }

    public nonisolated static func normalizeStepSize(_ percent: Int) -> Int {
        percent >= 10 ? 10 : 5
    }

    public nonisolated static func balanceLabel(for value: Float) -> String {
        let clamped = clampBalance(value)
        let offset = Int(((clamped - 0.5) * 200).rounded())
        if abs(offset) <= 2 {
            return "Center"
        }
        return offset < 0 ? "L \(-offset)" : "R \(offset)"
    }

    public nonisolated static func matchingDeviceID(named name: String?, in devices: [AudioEndpointDevice]) -> AudioDeviceID? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let exact = devices.first(where: { $0.name == raw }) {
            return exact.id
        }
        if let insensitive = devices.first(where: { $0.name.caseInsensitiveCompare(raw) == .orderedSame }) {
            return insensitive.id
        }
        return nil
    }

    public nonisolated static func encodeProfiles(_ profiles: [SoundProfile]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(profiles)
    }

    public nonisolated static func decodeProfiles(from data: Data) throws -> [SoundProfile] {
        try JSONDecoder().decode([SoundProfile].self, from: data)
    }

    // MARK: - CoreAudio Low-Level Helpers

    private static func getSystemAlertDevice() -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else {
            return 0
        }
        return id
    }

    private static func readInputGain(deviceID: AudioDeviceID) -> Float? {
        for ch: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: ch
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue else {
                continue
            }
            var vol: Float32 = 0.5
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
                return vol
            }
        }
        return nil
    }

    private static func writeInputGain(deviceID: AudioDeviceID, gain: Float) {
        var vol: Float32 = gain
        let size = UInt32(MemoryLayout<Float32>.size)
        for ch: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: ch
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue {
                AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &vol)
            }
        }
    }

    private static func readStereoBalance(deviceID: AudioDeviceID) -> Float? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStereoPan,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue else {
            return nil
        }
        var pan: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &pan) == noErr else {
            return nil
        }
        return pan
    }

    private static func writeStereoBalance(deviceID: AudioDeviceID, balance: Float) {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStereoPan,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue else {
            return
        }
        var pan: Float32 = balance
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &pan)
    }
}
