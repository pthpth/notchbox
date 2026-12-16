import CoreAudio
import SwiftUI

public struct SoundControlsTabView: View {
    public enum SubTab: String, Hashable {
        case controls
        case devices
        case profiles
    }

    @ObservedObject var audio = AudioDeviceManager.shared
    @ObservedObject var store = SoundControlsStore.shared

    @State private var subTab: SubTab = .controls
    @State private var showingSaveProfile = false
    @State private var newProfileName = ""

    public init() {}

    public var body: some View {
        VStack(spacing: 10) {
            topBar

            Group {
                switch subTab {
                case .controls:
                    controlsView
                case .devices:
                    devicesView
                case .profiles:
                    profilesView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            store.refresh()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            NBSegmented(
                [
                    (SubTab.controls, "Controls"),
                    (SubTab.devices, "Devices"),
                    (SubTab.profiles, "Profiles")
                ],
                selection: $subTab
            )

            Spacer(minLength: 8)

            Button {
                store.toggleMicMute()
            } label: {
                HStack(spacing: 5) {
                    NBStatusDot(audio.isMicMuted ? NB.red : NB.green)
                    Text(audio.isMicMuted ? "Muted" : "Live")
                        .font(NB.font(10.5, .medium))
                        .foregroundStyle(audio.isMicMuted ? NB.red : NB.text2)
                }
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    Capsule().fill(audio.isMicMuted ? NB.red.opacity(0.12) : NB.surfaceHover)
                )
                .overlay(
                    Capsule().strokeBorder(
                        audio.isMicMuted ? NB.red.opacity(0.28) : NB.hairline,
                        lineWidth: 0.5
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(NBPressStyle())
            .help(audio.isMicMuted ? "Unmute microphone" : "Mute microphone")

            NBIconButton(
                icon: "arrow.clockwise",
                size: 24,
                help: "Refresh audio devices"
            ) {
                store.refresh()
            }
        }
        .frame(height: 26)
    }

    // MARK: - Controls View

    private var controlsView: some View {
        VStack(spacing: 10) {
            // Output Volume & Balance Card
            NBSurface(padding: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    NBLabel("Output", trailing: store.currentOutputDeviceName ?? "No output")

                    HStack(spacing: 8) {
                        NBIconButton(
                            icon: audio.isOutputMuted ? "speaker.slash.fill" : volumeIcon,
                            active: audio.isOutputMuted,
                            size: 26,
                            tint: NB.red,
                            help: audio.isOutputMuted ? "Unmute output" : "Mute output"
                        ) {
                            audio.setOutputMuted(!audio.isOutputMuted)
                        }

                        NBIconButton(
                            icon: "minus",
                            size: 22,
                            help: "Decrease volume by \(store.stepSizePercent)%"
                        ) {
                            store.stepOutputVolume(direction: -1)
                        }

                        NBSlider(
                            value: Binding(
                                get: { Double(audio.isOutputMuted ? 0 : audio.outputVolume) },
                                set: { audio.setOutputVolume(Float($0)) }
                            )
                        )

                        NBIconButton(
                            icon: "plus",
                            size: 22,
                            help: "Increase volume by \(store.stepSizePercent)%"
                        ) {
                            store.stepOutputVolume(direction: 1)
                        }

                        Text("\(displayedVolumePercent)%")
                            .font(NB.mono(12))
                            .foregroundStyle(audio.isOutputMuted ? NB.red : NB.text2)
                            .frame(width: 38, alignment: .trailing)
                            .contentTransition(.numericText())
                            .animation(NB.snappy, value: displayedVolumePercent)
                    }

                    // Quick volume presets
                    HStack(spacing: 6) {
                        quickVolumeChip(label: "0%", value: 0.0)
                        quickVolumeChip(label: "25%", value: 0.25)
                        quickVolumeChip(label: "50%", value: 0.50)
                        quickVolumeChip(label: "75%", value: 0.75)
                        quickVolumeChip(label: "100%", value: 1.0)
                    }

                    if store.balanceSupported {
                        NBDivider()

                        HStack(spacing: 8) {
                            Text("Balance")
                                .font(NB.font(11, .medium))
                                .foregroundStyle(NB.text2)
                                .frame(width: 48, alignment: .leading)

                            Text("L")
                                .font(NB.mono(10))
                                .foregroundStyle(NB.text3)

                            NBSlider(
                                value: Binding(
                                    get: { Double(store.outputBalance) },
                                    set: { store.setOutputBalance(Float($0)) }
                                )
                            )

                            Text("R")
                                .font(NB.mono(10))
                                .foregroundStyle(NB.text3)

                            Text(SoundControlsStore.balanceLabel(for: store.outputBalance))
                                .font(NB.mono(10.5))
                                .foregroundStyle(NB.text2)
                                .frame(width: 46, alignment: .trailing)

                            Button {
                                store.resetOutputBalance()
                            } label: {
                                Text("Center")
                                    .font(NB.font(10, .medium))
                                    .foregroundStyle(isCenteredBalance ? NB.text3 : NB.text)
                                    .padding(.horizontal, 8)
                                    .frame(height: 20)
                                    .background(Capsule().fill(NB.surfaceHover))
                                    .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
                            }
                            .buttonStyle(NBPressStyle())
                            .disabled(isCenteredBalance)
                            .opacity(isCenteredBalance ? 0.5 : 1)
                        }
                    }
                }
            }

            // Input (Mic) Card
            NBSurface(padding: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    NBLabel("Input", trailing: store.currentInputDeviceName ?? "No input")

                    HStack(spacing: 10) {
                        NBIconButton(
                            icon: audio.isMicMuted ? "mic.slash.fill" : "mic.fill",
                            active: audio.isMicMuted,
                            size: 26,
                            tint: NB.red,
                            help: audio.isMicMuted ? "Unmute microphone" : "Mute microphone"
                        ) {
                            store.toggleMicMute()
                        }

                        if store.inputGainSupported {
                            Text("Gain")
                                .font(NB.font(11, .medium))
                                .foregroundStyle(NB.text2)

                            NBSlider(
                                value: Binding(
                                    get: { Double(store.inputGain) },
                                    set: { store.setInputGain(Float($0)) }
                                )
                            )

                            Text("\(Int((store.inputGain * 100).rounded()))%")
                                .font(NB.mono(12))
                                .foregroundStyle(NB.text2)
                                .frame(width: 38, alignment: .trailing)
                                .contentTransition(.numericText())
                                .animation(NB.snappy, value: Int((store.inputGain * 100).rounded()))
                        } else {
                            Text("Gain managed by device")
                                .font(NB.font(11.5))
                                .foregroundStyle(NB.text3)
                            Spacer(minLength: 0)
                        }
                    }

                    // Active output / input summary chips
                    HStack(spacing: 8) {
                        deviceSummaryChip(
                            icon: "hifispeaker",
                            title: store.currentOutputDeviceName ?? "No Output"
                        )
                        deviceSummaryChip(
                            icon: "mic",
                            title: store.currentInputDeviceName ?? "No Input"
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func quickVolumeChip(label: String, value: Float) -> some View {
        let isActive: Bool = {
            if value <= 0.001 {
                return audio.isOutputMuted || audio.outputVolume < 0.01
            }
            return !audio.isOutputMuted && abs(audio.outputVolume - value) < 0.03
        }()
        return NBChip(label, active: isActive, expand: true) {
            store.applyQuickVolume(value)
        }
    }

    private func deviceSummaryChip(icon: String, title: String) -> some View {
        Button {
            withAnimation(NB.snappy) { subTab = .devices }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(NB.text3)
                Text(title)
                    .font(NB.font(10.5, .medium))
                    .foregroundStyle(NB.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(NB.text3)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(Capsule().fill(NB.surfaceHover))
            .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(NBPressStyle())
    }

    // MARK: - Devices View

    private var devicesView: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                deviceList(
                    title: "Output",
                    devices: audio.outputDevices,
                    selectedID: audio.defaultOutputID,
                    icon: "hifispeaker",
                    isInput: false
                )
                deviceList(
                    title: "Input",
                    devices: audio.inputDevices,
                    selectedID: audio.defaultInputID,
                    icon: "mic",
                    isInput: true
                )
            }
            .frame(maxHeight: .infinity)

            // Compact Alert Sounds output selector row
            NBSurface(padding: 8, radius: NB.smallRadius) {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NB.text2)
                        .frame(width: 16)

                    Text("Alert Sounds")
                        .font(NB.font(11.5, .medium))
                        .foregroundStyle(NB.text)

                    Text("macOS effects output")
                        .font(NB.font(10.5))
                        .foregroundStyle(NB.text3)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Menu {
                        if audio.defaultOutputID != 0 {
                            Button {
                                store.selectSystemAlertDevice(audio.defaultOutputID)
                            } label: {
                                HStack {
                                    Text("Follow Default Output")
                                    if store.systemAlertDeviceID == audio.defaultOutputID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            Divider()
                        }
                        ForEach(audio.outputDevices) { dev in
                            Button {
                                store.selectSystemAlertDevice(dev.id)
                            } label: {
                                HStack {
                                    Text(dev.name)
                                    if dev.id == store.systemAlertDeviceID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(store.systemAlertDeviceName)
                                .font(NB.font(11, .medium))
                                .foregroundStyle(NB.text)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: 200, alignment: .trailing)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(NB.text3)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Capsule().fill(NB.surfaceHover))
                        .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
    }

    private func deviceList(
        title: String,
        devices: [AudioEndpointDevice],
        selectedID: AudioDeviceID,
        icon: String,
        isInput: Bool
    ) -> some View {
        NBSurface(padding: 10, fill: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    NBLabel(title, trailing: "\(devices.count)")
                }
                .frame(height: 18)
                .padding(.horizontal, 4)

                if devices.isEmpty {
                    NBEmpty(
                        icon: icon,
                        title: "No \(title.lowercased()) devices",
                        subtitle: "Connect an audio device and refresh."
                    )
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 1) {
                            ForEach(devices) { dev in
                                NBRow(verticalPadding: 6) { _ in
                                    HStack(spacing: 9) {
                                        Image(systemName: icon)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(dev.id == selectedID ? NB.text : NB.text3)
                                            .frame(width: 14)
                                        Text(dev.name)
                                            .font(NB.font(11.5, dev.id == selectedID ? .medium : .regular))
                                            .foregroundStyle(dev.id == selectedID ? NB.text : NB.text2)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 4)
                                        if dev.id == selectedID {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(NB.text)
                                        }
                                    }
                                }
                                .onTapGesture {
                                    withAnimation(NB.snappy) {
                                        audio.selectDefaultDevice(dev.id, isInput: isInput)
                                        store.refresh()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Profiles View

    private var profilesView: some View {
        HStack(alignment: .top, spacing: 10) {
            // Saved Profiles List
            NBSurface(padding: 10, fill: true) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        NBLabel("Sound Profiles", trailing: "\(store.profiles.count)")

                        NBButton(
                            showingSaveProfile ? "Cancel" : "Save Current",
                            icon: showingSaveProfile ? "xmark" : "plus",
                            kind: showingSaveProfile ? .ghost : .secondary
                        ) {
                            withAnimation(NB.snappy) {
                                showingSaveProfile.toggle()
                                if showingSaveProfile {
                                    newProfileName = ""
                                }
                            }
                        }
                    }

                    if showingSaveProfile {
                        HStack(spacing: 6) {
                            NBTextField(
                                "Profile name (e.g. Studio)",
                                text: $newProfileName,
                                icon: "slider.horizontal.3"
                            ) {
                                commitSaveProfile()
                            }

                            NBButton("Save", kind: .primary) {
                                commitSaveProfile()
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(store.profiles) { profile in
                                profileRow(profile)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Sound Options Card
            NBSurface(padding: 10, fill: true) {
                VStack(alignment: .leading, spacing: 8) {
                    NBLabel("Options")

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Volume step")
                                .font(NB.font(11.5))
                                .foregroundStyle(NB.text)
                            Text("+/- increment")
                                .font(NB.font(10))
                                .foregroundStyle(NB.text3)
                        }
                        Spacer(minLength: 4)
                        NBSegmented(
                            [(5, "5%"), (10, "10%")],
                            selection: Binding(
                                get: { store.stepSizePercent },
                                set: { store.stepSizePercent = $0 }
                            )
                        )
                    }
                    .padding(.vertical, 3)

                    NBDivider()

                    NBToggleRow(
                        "Mic mute pill",
                        subtitle: "Show status in notch",
                        isOn: $store.showMicMutePill
                    )

                    NBDivider()

                    NBToggleRow(
                        "Volume notice",
                        subtitle: "Toast on quick steps",
                        isOn: $store.showVolumeHUDNotice
                    )

                    Spacer(minLength: 0)
                }
            }
            .frame(width: 220)
            .frame(maxHeight: .infinity)
        }
    }

    private func profileRow(_ profile: SoundProfile) -> some View {
        let isActive = store.activeProfileID == profile.id
        return NBRow(verticalPadding: 6) { hovering in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isActive {
                            NBStatusDot(NB.green)
                        }
                        Text(profile.name)
                            .font(NB.font(12, isActive ? .semibold : .medium))
                            .foregroundStyle(NB.text)
                            .lineLimit(1)
                    }
                    Text(profileSubtitle(profile))
                        .font(NB.font(10))
                        .foregroundStyle(NB.text3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 6)

                NBChip("Apply", active: isActive) {
                    store.applyProfile(profile)
                }

                if !profile.isBuiltIn {
                    NBIconButton(
                        icon: "trash",
                        size: 22,
                        tint: NB.red,
                        help: "Delete profile"
                    ) {
                        withAnimation(NB.snappy) {
                            store.deleteProfile(id: profile.id)
                        }
                    }
                    .opacity(hovering ? 1 : 0.65)
                }
            }
        }
    }

    private func profileSubtitle(_ profile: SoundProfile) -> String {
        let vol = "\(Int((profile.volume * 100).rounded()))%"
        let mic = profile.micMuted ? "Mic muted" : "Mic live"
        if let out = profile.outputDeviceName, !out.isEmpty {
            return "\(vol) · \(mic) · \(out)"
        }
        return "\(vol) · \(mic)"
    }

    private func commitSaveProfile() {
        store.saveCurrentProfile(named: newProfileName)
        withAnimation(NB.snappy) {
            newProfileName = ""
            showingSaveProfile = false
        }
    }

    // MARK: - Helpers

    private var displayedVolumePercent: Int {
        audio.isOutputMuted ? 0 : Int((audio.outputVolume * 100).rounded())
    }

    private var isCenteredBalance: Bool {
        abs(store.outputBalance - 0.5) <= 0.01
    }

    private var volumeIcon: String {
        switch audio.outputVolume {
        case ..<0.01: return "speaker.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}
