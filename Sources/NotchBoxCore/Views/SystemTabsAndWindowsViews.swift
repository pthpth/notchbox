import AppKit
import SwiftUI

// MARK: - 8. Sound

public struct SoundTabView: View {
    @ObservedObject var audio = AudioDeviceManager.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 10) {
            NBSurface(padding: 14) {
                HStack(spacing: 12) {
                    NBIconButton(
                        icon: audio.isOutputMuted ? "speaker.slash.fill" : volumeIcon,
                        active: audio.isOutputMuted,
                        tint: NB.red,
                        help: audio.isOutputMuted ? "Unmute" : "Mute"
                    ) {
                        audio.setOutputMuted(!audio.isOutputMuted)
                    }
                    NBSlider(
                        value: Binding(
                            get: { Double(audio.outputVolume) },
                            set: { audio.setOutputVolume(Float($0)) }
                        )
                    )
                    Text("\(Int(audio.outputVolume * 100))")
                        .font(NB.mono(12))
                        .foregroundStyle(NB.text2)
                        .frame(width: 30, alignment: .trailing)
                        .contentTransition(.numericText())
                        .animation(NB.snappy, value: Int(audio.outputVolume * 100))
                }
            }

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
        }
        .onAppear { audio.refresh() }
    }

    private var volumeIcon: String {
        switch audio.outputVolume {
        case ..<0.01: return "speaker.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private func deviceList(title: String, devices: [AudioEndpointDevice], selectedID: UInt32, icon: String, isInput: Bool) -> some View {
        NBSurface(padding: 10, fill: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    NBLabel(title)
                    if isInput {
                        Button {
                            audio.toggleMicMute()
                        } label: {
                            HStack(spacing: 4) {
                                NBStatusDot(audio.isMicMuted ? NB.red : NB.green)
                                Text(audio.isMicMuted ? "Muted" : "Live")
                                    .font(NB.font(10.5, .medium))
                                    .foregroundStyle(NB.text2)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Capsule().fill(NB.surfaceHover))
                        }
                        .buttonStyle(NBPressStyle())
                    }
                }
                .frame(height: 22)
                .padding(.horizontal, 4)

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
                                        .font(NB.font(12, dev.id == selectedID ? .medium : .regular))
                                        .foregroundStyle(dev.id == selectedID ? NB.text : NB.text2)
                                        .lineLimit(1)
                                    Spacer()
                                    if dev.id == selectedID {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(NB.text)
                                    }
                                }
                            }
                            .onTapGesture {
                                withAnimation(NB.snappy) { audio.selectDefaultDevice(dev.id, isInput: isInput) }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 9. Capture

public struct CaptureTabView: View {
    @ObservedObject var cap = CaptureManager.shared

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                NBTile(icon: "rectangle.dashed", title: "Area", subtitle: "Select a region", vertical: true) { cap.capture(.area) }
                NBTile(icon: "macwindow", title: "Window", subtitle: "One window", vertical: true) { cap.capture(.window) }
                NBTile(icon: "display", title: "Screen", subtitle: "Whole display", vertical: true) { cap.capture(.fullscreen) }
                NBTile(icon: "text.viewfinder", title: "Text", subtitle: "OCR to clipboard", vertical: true) { cap.capture(.ocrText) }
                NBTile(
                    icon: cap.isRecordingVideo ? "stop.fill" : "record.circle",
                    title: cap.isRecordingVideo ? "Stop" : "Record",
                    subtitle: cap.isRecordingVideo ? "Finish video" : "Screen video",
                    active: cap.isRecordingVideo,
                    tint: NB.red,
                    vertical: true
                ) { cap.toggleVideoRecording() }
            }

            NBLabel("Recent", trailing: cap.recentCaptures.isEmpty ? nil : "\(cap.recentCaptures.count)")

            if cap.recentCaptures.isEmpty {
                NBEmpty(icon: "photo.on.rectangle", title: "No captures yet", subtitle: "Screenshots also land on the Shelf and in your clipboard")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(cap.recentCaptures.prefix(12), id: \.path) { url in
                            CaptureThumb(url: url)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct CaptureThumb: View {
    let url: URL
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(NB.surface)
                if url.pathExtension.lowercased() == "png", let img = NSImage(contentsOf: url) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(NB.text3)
                }
            }
            .frame(width: 118, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(hovering ? NB.hairlineStrong : NB.hairline, lineWidth: 0.5))
            .scaleEffect(hovering ? 1.03 : 1)

            Text(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Capture-", with: ""))
                .font(NB.font(9.5))
                .foregroundStyle(NB.text3)
                .lineLimit(1)
                .frame(width: 118, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onHover { h in withAnimation(NB.snappy) { hovering = h } }
        .onTapGesture { NSWorkspace.shared.open(url) }
        .onDrag { NSItemProvider(object: url as NSURL) }
    }
}

// MARK: - 10. Calendar

public struct CalendarTabView: View {
    @ObservedObject var cal = CalendarManager.shared
    @State private var newReminder = ""

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f
    }()

    public init() {}

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NBSurface(padding: 12, fill: true) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        NBLabel("Upcoming")
                        if cal.calendarAuthorized {
                            NBIconButton(icon: "arrow.clockwise", size: 20, help: "Refresh") { cal.reloadEvents() }
                        }
                    }
                    if !cal.calendarAuthorized {
                        permissionPrompt(text: "See your next meetings here") {
                            Task { await cal.requestCalendarAccess() }
                        }
                    } else if cal.upcomingEvents.isEmpty {
                        NBEmpty(icon: "calendar", title: "Nothing scheduled", subtitle: "The next three days are clear")
                    } else {
                        if let next = cal.upcomingEvents.first(where: { $0.startDate > Date() && !$0.isAllDay }) {
                            nextMeetingBanner(next)
                        }
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 1) {
                                ForEach(cal.upcomingEvents) { ev in
                                    eventRow(ev)
                                }
                            }
                        }
                    }
                }
            }

            NBSurface(padding: 12, fill: true) {
                VStack(alignment: .leading, spacing: 8) {
                    NBLabel("Reminders")
                    if !cal.remindersAuthorized {
                        permissionPrompt(text: "Add and tick off reminders") {
                            Task { await cal.requestRemindersAccess() }
                        }
                    } else {
                        NBTextField("New reminder", text: $newReminder, icon: "plus") {
                            let t = newReminder
                            newReminder = ""
                            Task { await cal.addQuickReminder(t) }
                        }
                        if cal.reminders.isEmpty {
                            NBEmpty(icon: "checklist", title: "No reminders", subtitle: "You're all caught up")
                        } else {
                            ScrollView(showsIndicators: false) {
                                VStack(spacing: 1) {
                                    ForEach(cal.reminders) { rem in
                                        NBRow(verticalPadding: 6) { _ in
                                            HStack(spacing: 10) {
                                                Button {
                                                    Task { await cal.completeReminder(rem.id) }
                                                } label: {
                                                    Circle()
                                                        .strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                                                        .frame(width: 14, height: 14)
                                                }
                                                .buttonStyle(NBPressStyle())
                                                Text(rem.title).font(NB.font(12)).foregroundStyle(NB.text).lineLimit(1)
                                                Spacer()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func permissionPrompt(text: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Text(text).font(NB.font(11.5)).foregroundStyle(NB.text3)
            NBButton("Allow Access", kind: .secondary, action: action)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func nextMeetingBanner(_ ev: CalendarEventSummary) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let mins = max(0, Int(ev.startDate.timeIntervalSince(ctx.date) / 60))
            HStack(spacing: 8) {
                NBStatusDot(mins <= 10 ? NB.amber : NB.text2)
                Text(ev.title).font(NB.font(12, .medium)).foregroundStyle(NB.text).lineLimit(1)
                Spacer()
                Text(mins >= 60 ? "in \(mins / 60)h \(mins % 60)m" : "in \(mins)m")
                    .font(NB.mono(11))
                    .foregroundStyle(NB.text2)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(NB.surfaceHover))
        }
    }

    private func eventRow(_ ev: CalendarEventSummary) -> some View {
        NBRow(verticalPadding: 6) { _ in
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ev.isAllDay ? "all-day" : Self.timeFormatter.string(from: ev.startDate))
                        .font(NB.mono(10.5))
                        .foregroundStyle(NB.text2)
                    Text(ev.startDate.formatted(.dateTime.weekday(.abbreviated)))
                        .font(NB.font(9.5))
                        .foregroundStyle(NB.text3)
                }
                .frame(width: 54, alignment: .trailing)
                Capsule().fill(Color.white.opacity(0.22)).frame(width: 2, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ev.title).font(NB.font(12, .medium)).foregroundStyle(NB.text).lineLimit(1)
                    Text(ev.calendarTitle).font(NB.font(10)).foregroundStyle(NB.text3).lineLimit(1)
                }
                Spacer()
            }
        }
    }
}

// MARK: - 11. Alerts

public struct NotificationsTabView: View {
    @ObservedObject var notices = NoticeCenter.shared
    @ObservedObject var settings = AppSettings.shared

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    NBToggle(isOn: $settings.dndNotices)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Do Not Disturb").font(NB.font(12)).foregroundStyle(NB.text)
                        Text("Keep alerts in history, don't pop the notch").font(NB.font(10)).foregroundStyle(NB.text3)
                    }
                }
                Spacer()
                NBButton("Test", icon: "sparkles", kind: .ghost) {
                    notices.post(NotchNotice(title: "Hello from NotchBox", subtitle: "Alerts look like this", symbolName: "sparkles", colorName: "#FFFFFF", source: "Alerts"))
                }
                NBButton("Clear", kind: .ghost) {
                    withAnimation(NB.snappy) { notices.clearHistory() }
                }
                .disabled(notices.history.isEmpty)
            }

            if notices.history.isEmpty {
                NBEmpty(icon: "bell", title: "No alerts yet", subtitle: "Scripts can post here:  notchbox notify \"Build done\"")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(notices.history) { item in
                            NBRow(verticalPadding: 7) { _ in
                                HStack(spacing: 10) {
                                    ZStack {
                                        Circle().fill(item.tintColor.opacity(0.14))
                                        Image(systemName: item.symbolName)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(item.tintColor)
                                    }
                                    .frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title).font(NB.font(12, .medium)).foregroundStyle(NB.text).lineLimit(1)
                                        if let sub = item.subtitle, !sub.isEmpty {
                                            Text(sub).font(NB.font(10.5)).foregroundStyle(NB.text3).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(item.source).font(NB.font(10)).foregroundStyle(NB.text3)
                                    Text(NBFormat.relative(item.createdAt))
                                        .font(NB.mono(10, .regular))
                                        .foregroundStyle(NB.text3)
                                        .frame(width: 30, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
        }
        .animation(NB.snappy, value: notices.history.count)
    }
}

// MARK: - 12. Claude

public struct ClaudeTabView: View {
    @ObservedObject var monitor = ClaudeMonitor.shared

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                metric("5h window", formatTokens(monitor.last5hTokens), "tokens")
                metric("Sessions", "\(monitor.sessions.count)", "recent")
                metric("API equivalent", String(format: "$%.2f", monitor.totalEstimatedUSD), "list price")
            }

            HStack {
                NBLabel("Sessions", trailing: "read locally from ~/.claude")
                NBIconButton(icon: "arrow.clockwise", size: 22, help: "Rescan") {
                    withAnimation(NB.snappy) { monitor.rescan() }
                }
            }

            if monitor.sessions.isEmpty {
                NBEmpty(icon: "sparkle", title: "No Claude Code sessions", subtitle: "Transcripts in \(monitor.claudeRootPath) appear here. Nothing leaves this Mac.")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(monitor.sessions) { s in
                            NBRow(verticalPadding: 7) { hovering in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.title).font(NB.font(12, .medium)).foregroundStyle(NB.text).lineLimit(1)
                                        Text("\(s.project)  ·  \(s.model)")
                                            .font(NB.font(10))
                                            .foregroundStyle(NB.text3)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    if hovering {
                                        NBButton("Resume", icon: "terminal", kind: .ghost) {
                                            ClipboardStore.shared.copyText("claude --resume \(s.id)")
                                            NoticeCenter.shared.post(NotchNotice(title: "Resume command copied", subtitle: "claude --resume \(s.id)", symbolName: "terminal", colorName: "#FFFFFF", source: "Claude"))
                                        }
                                    } else {
                                        VStack(alignment: .trailing, spacing: 1) {
                                            Text(formatTokens(s.totalTokens)).font(NB.mono(11)).foregroundStyle(NB.text2)
                                            Text(String(format: "$%.2f", s.estimatedAPICostUSD)).font(NB.mono(9.5, .regular)).foregroundStyle(NB.text3)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { monitor.rescan() }
    }

    private func metric(_ label: String, _ value: String, _ caption: String) -> some View {
        NBSurface(padding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                NBLabel(label)
                Text(value)
                    .font(.system(size: 20, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(NB.text)
                    .contentTransition(.numericText())
                Text(caption).font(NB.font(10)).foregroundStyle(NB.text3)
            }
        }
    }

    private func formatTokens(_ n: Int) -> String {
        switch n {
        case 1_000_000...: return String(format: "%.1fM", Double(n) / 1_000_000)
        case 1_000...: return String(format: "%.1fk", Double(n) / 1_000)
        default: return "\(n)"
        }
    }
}

// MARK: - 13. Stats

public struct StatsTabView: View {
    @ObservedObject var stats = SystemStatsMonitor.shared
    @ObservedObject var transfers = TransfersMonitor.shared
    @State private var page = 0

    public init() {}

    public var body: some View {
        let transfersLabel = transfers.activeTransfers.isEmpty
            ? "Transfers"
            : "Transfers  \(transfers.activeTransfers.count)"
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NBSegmented(
                    [
                        (0, "Overview"),
                        (1, transfersLabel),
                        (2, "Ports  \(stats.listeningPorts.count)")
                    ],
                    selection: $page
                )
                Spacer()
                Image(systemName: "wifi").font(.system(size: 10)).foregroundStyle(NB.text3)
                Text(stats.wifiSSID).font(NB.font(11)).foregroundStyle(NB.text3).lineLimit(1)
                NBIconButton(icon: "arrow.clockwise", size: 22, help: "Refresh") {
                    stats.sampleNow()
                    stats.refreshPorts()
                    transfers.refreshNow()
                }
            }

            if page == 1 {
                TransfersView()
            } else if page == 2 {
                portsView
            } else {
                overview
            }
        }
    }

    private var overview: some View {
        let memFraction = stats.memoryTotalGB > 0 ? stats.memoryUsedGB / stats.memoryTotalGB : 0
        let diskFraction = stats.diskTotalGB > 0 ? 1 - stats.diskFreeGB / stats.diskTotalGB : 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            metric("CPU", String(format: "%.0f%%", stats.cpuPercent), String(format: "load %.2f  %.2f  %.2f", stats.loadAverages.0, stats.loadAverages.1, stats.loadAverages.2)) {
                NBSparkline(values: stats.cpuHistory).frame(height: 20)
            }
            metric("Memory", String(format: "%.1f GB", stats.memoryUsedGB), String(format: "of %.0f GB  ·  swap %.0f MB", stats.memoryTotalGB, stats.swapUsedMB)) {
                NBProgress(value: memFraction).padding(.vertical, 8)
            }
            metric("Disk", String(format: "%.0f GB free", stats.diskFreeGB), String(format: "of %.0f GB", stats.diskTotalGB)) {
                NBProgress(value: diskFraction).padding(.vertical, 8)
            }
            metric("Network", String(format: "%.0f KB/s", stats.netDownKBps), String(format: "down  ·  up %.0f KB/s", stats.netUpKBps)) {
                EmptyView()
            }
            metric("Power", stats.batteryPercent.map { "\($0)%" } ?? "AC", stats.isCharging ? "charging" : "on battery") {
                NBProgress(value: Double(stats.batteryPercent ?? 100) / 100, tint: (stats.batteryPercent ?? 100) < 20 ? NB.red : .white)
                    .padding(.vertical, 8)
            }
            metric("Ports", "\(stats.listeningPorts.count)", "listening on this Mac") {
                EmptyView()
            }
        }
    }

    private func metric<Extra: View>(_ label: String, _ value: String, _ detail: String, @ViewBuilder extra: () -> Extra) -> some View {
        NBSurface(padding: 12) {
            VStack(alignment: .leading, spacing: 5) {
                NBLabel(label)
                Text(value)
                    .font(.system(size: 19, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(NB.text)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(NB.snappy, value: value)
                extra()
                Spacer(minLength: 0)
                Text(detail).font(NB.font(10)).foregroundStyle(NB.text3).lineLimit(1)
            }
            .frame(minHeight: 84, alignment: .topLeading)
        }
    }

    private var portsView: some View {
        Group {
            if stats.listeningPorts.isEmpty {
                NBEmpty(icon: "network", title: "Nothing listening", subtitle: "Local dev servers show up here")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(stats.listeningPorts) { p in
                            NBRow(verticalPadding: 6) { hovering in
                                HStack(spacing: 12) {
                                    Text(":\(p.port)")
                                        .font(NB.mono(12, .semibold))
                                        .foregroundStyle(NB.text)
                                        .frame(width: 62, alignment: .leading)
                                    Text(p.command).font(NB.font(12)).foregroundStyle(NB.text2).lineLimit(1)
                                    Text("pid \(p.pid)").font(NB.mono(10, .regular)).foregroundStyle(NB.text3)
                                    Spacer()
                                    if hovering {
                                        NBButton("Open", kind: .ghost) {
                                            if let url = URL(string: "http://localhost:\(p.port)") { NSWorkspace.shared.open(url) }
                                        }
                                        NBButton("Stop", kind: .destructive) { stats.terminateProcess(pid: p.pid) }
                                    } else {
                                        Text(p.address).font(NB.mono(10, .regular)).foregroundStyle(NB.text3)
                                    }
                                }
                                .frame(height: 24)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Command Palette

final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PaletteModel: ObservableObject {
    @Published var selection: Int = 0
}

@MainActor
public final class CommandPaletteController {
    public static let shared = CommandPaletteController()
    private var panel: PalettePanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private let model = PaletteModel()

    public func toggle() {
        if let p = panel, p.isVisible {
            hide()
        } else {
            show()
        }
    }

    public func show() {
        let size = NSSize(width: 600, height: 400)
        if panel == nil {
            let p = PalettePanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.animationBehavior = .utilityWindow
            panel = p

            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: p,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.hide() }
            }
        }
        guard let panel else { return }

        model.selection = 0
        // Fresh view each time so the query and focus reset cleanly.
        panel.contentView = NSHostingView(rootView: CommandPaletteView(model: model, onClose: { [weak self] in self?.hide() }))

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let f = screen.visibleFrame
            panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height - f.height * 0.16, width: size.width, height: size.height), display: true)
        }
        installKeyMonitor()
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 1
        }
    }

    public func hide() {
        guard let panel, panel.isVisible else { return }
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in panel.orderOut(nil) }
        })
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            switch event.keyCode {
            case 125: // down
                withAnimation(NB.micro) { self.model.selection += 1 }
                return nil
            case 126: // up
                withAnimation(NB.micro) { self.model.selection -= 1 }
                return nil
            case 53: // esc
                self.hide()
                return nil
            default:
                return event
            }
        }
    }
}

struct CommandPaletteView: View {
    @ObservedObject var model: PaletteModel
    var onClose: () -> Void
    @State private var query: String = ""
    @FocusState private var focused: Bool

    struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let isAnswer: Bool
        let run: () -> Void
    }

    private var items: [Item] {
        let answers = PaletteEvaluator.evaluate(query).enumerated().map { idx, ans in
            Item(id: "ans-\(idx)-\(ans.title)", title: ans.title, subtitle: ans.subtitle, symbol: ans.symbolName, isAnswer: true) {
                ClipboardStore.shared.copyText(ans.copyValue)
                NoticeCenter.shared.post(NotchNotice(title: "Copied", subtitle: ans.copyValue, symbolName: "doc.on.clipboard", colorName: "#FFFFFF", source: "Palette"))
            }
        }
        let actions = Self.actions.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
        return answers + actions
    }

    private static var actions: [Item] {
        var list: [Item] = NotchTab.allCases.map { tab in
            Item(id: "tab-\(tab.rawValue)", title: tab.title, subtitle: tab.summary, symbol: tab.symbolName, isAnswer: false) {
                NotchViewModel.shared.open(tab: tab, sticky: true)
            }
        }
        list.append(contentsOf: [
            Item(id: "focus", title: "Start Focus Session", subtitle: "25-minute Pomodoro with a live notch timer", symbol: "brain.head.profile", isAnswer: false) {
                TimerStore.shared.startPomodoro()
            },
            Item(id: "awake", title: "Keep Mac Awake", subtitle: "Toggle for one hour", symbol: "cup.and.saucer", isAnswer: false) {
                TimerStore.shared.setKeepAwake(enabled: !TimerStore.shared.isKeepAwakeActive, minutes: 60)
            },
            Item(id: "mic", title: "Toggle Microphone", subtitle: "Mute or unmute the active input", symbol: "mic.slash", isAnswer: false) {
                AudioDeviceManager.shared.toggleMicMute()
            },
            Item(id: "ocr", title: "Copy Text From Screen", subtitle: "Select a region, text goes to the clipboard", symbol: "text.viewfinder", isAnswer: false) {
                CaptureManager.shared.capture(.ocrText)
            },
            Item(id: "picker", title: "Pick Color", subtitle: "Eyedropper copies the hex value", symbol: "eyedropper", isAnswer: false) {
                NSColorSampler().show { color in
                    guard let c = color?.usingColorSpace(.sRGB) else { return }
                    let hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                    Task { @MainActor in
                        ClipboardStore.shared.copyText(hex)
                        NoticeCenter.shared.post(NotchNotice(title: "Copied \(hex)", symbolName: "eyedropper", colorName: hex, source: "Palette"))
                    }
                }
            },
            Item(id: "qr", title: "QR Code From Clipboard", subtitle: "Floats a QR code on screen", symbol: "qrcode", isAnswer: false) {
                if let str = NSPasteboard.general.string(forType: .string),
                   let img = FileToolsEngine.generateQRCodeImage(from: str) {
                    ShelfStore.shared.pinFloatingImage(img, title: "QR Code")
                }
            },
            Item(id: "mirror", title: "Camera Mirror", subtitle: "Check how you look — nothing is recorded", symbol: "web.camera", isAnswer: false) {
                NowPlayingAndLyricsStore.shared.toggleCameraMirror()
            },
            Item(id: "settings", title: "Settings", subtitle: "Behavior, tabs, shortcuts and automation", symbol: "gearshape", isAnswer: false) {
                SettingsWindowController.shared.show()
            }
        ])
        return list
    }

    var body: some View {
        let list = items
        let selected = list.isEmpty ? -1 : ((model.selection % list.count) + list.count) % list.count

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(NB.text3)
                TextField("", text: $query, prompt: Text("Search, calculate, convert…").foregroundColor(NB.text3))
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(NB.text)
                    .focused($focused)
                    .onSubmit {
                        guard selected >= 0 else { return }
                        list[selected].run()
                        onClose()
                    }
                NBKbd("esc")
            }
            .padding(.horizontal, 20)
            .frame(height: 58)

            NBDivider()

            if list.isEmpty {
                NBEmpty(icon: "magnifyingglass", title: "No results", subtitle: "Try 12*7, 5 km in mi, :fire, uuid or a tab name")
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, item in
                                PaletteRow(item: item, selected: idx == selected)
                                    .id(idx)
                                    .onTapGesture {
                                        item.run()
                                        onClose()
                                    }
                                    .onHover { if $0 { model.selection = idx } }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selected) { _, new in
                        withAnimation(NB.micro) { proxy.scrollTo(new, anchor: .center) }
                    }
                }
            }

            NBDivider()
            HStack(spacing: 12) {
                HStack(spacing: 5) { NBKbd("↑"); NBKbd("↓"); Text("navigate") }
                HStack(spacing: 5) { NBKbd("↩"); Text("run") }
                Spacer()
                Text("NotchBox")
            }
            .font(NB.font(10.5))
            .foregroundStyle(NB.text3)
            .padding(.horizontal, 16)
            .frame(height: 36)
        }
        .frame(width: 600, height: 400)
        .background(
            ZStack {
                NBVisualEffect(material: .hudWindow)
                Color.black.opacity(0.82)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in model.selection = 0 }
    }
}

struct PaletteRow: View {
    let item: CommandPaletteView.Item
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.white.opacity(0.92) : Color.white.opacity(0.06))
                Image(systemName: item.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(selected ? Color.black : NB.text2)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(item.isAnswer ? NB.mono(13, .semibold) : NB.font(13, .medium))
                    .foregroundStyle(NB.text)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(NB.font(11))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
            }
            Spacer()
            if selected {
                NBKbd("↩").transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.white.opacity(0.08) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Settings Window

@MainActor
public final class SettingsWindowController {
    public static let shared = SettingsWindowController()
    private var window: NSWindow?

    public func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.title = "NotchBox"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.backgroundColor = .black
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 660, height: 440)
            w.contentView = NSHostingView(rootView: SettingsRootView())
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsRootView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var api = LocalAPIServer.shared
    @ObservedObject var gmail = GmailStore.shared
    @State private var page = 0
    @State private var cliInstallStatus: String = ""
    @State private var cityDraft: String = AppSettings.shared.weatherCity

    private let pages: [(String, String)] = [
        ("General", "slider.horizontal.3"),
        ("Tabs", "square.grid.2x2"),
        ("Shortcuts", "command"),
        ("Automation", "terminal")
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(NB.hairline).frame(width: 0.5)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text(pages[page].0)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(NB.text)
                    content
                }
                .padding(.horizontal, 28)
                .padding(.top, 34)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(page)
                .transition(.opacity)
            }
        }
        .frame(minWidth: 660, minHeight: 440)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white)
                    Capsule().fill(Color.black).frame(width: 9, height: 3).offset(y: -5)
                }
                .frame(width: 20, height: 20)
                Text("NotchBox").font(NB.font(13, .semibold)).foregroundStyle(NB.text)
            }
            .padding(.leading, 8)
            .padding(.bottom, 18)

            ForEach(pages.indices, id: \.self) { idx in
                SettingsSidebarItem(title: pages[idx].0, icon: pages[idx].1, selected: page == idx) {
                    withAnimation(NB.snappy) { page = idx }
                }
            }
            Spacer()
            Text("v1.0  ·  runs locally")
                .font(NB.font(10))
                .foregroundStyle(NB.text3)
                .padding(.leading, 8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 44)
        .padding(.bottom, 16)
        .frame(width: 190)
        .background(Color.white.opacity(0.02))
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case 1: tabsPage
        case 2: shortcutsPage
        case 3: automationPage
        default: generalPage
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NBLabel(title)
            NBSurface(padding: 14) {
                VStack(alignment: .leading, spacing: 4) { content() }
            }
        }
    }

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            group("Behavior") {
                NBToggleRow("Open on hover", subtitle: "Otherwise click the notch", isOn: $settings.openOnHover)
                NBToggleRow("Virtual notch on other displays", subtitle: "For screens without a camera housing", isOn: $settings.showOnNonNotchDisplays)
                NBToggleRow("Hide in full screen", isOn: $settings.hideInFullscreen)
                NBToggleRow("Shake to open Shelf", subtitle: "Wiggle the cursor while dragging a file", isOn: $settings.shakeToOpenShelf)
                NBToggleRow("Hide from screen recordings", isOn: $settings.excludeFromCapture)
            }
            group("Size") {
                sliderRow("Width", value: $settings.openPanelWidth, range: 560...900)
                sliderRow("Height", value: $settings.openPanelHeight, range: 330...600)
            }
            group("Weather") {
                HStack(spacing: 8) {
                    NBTextField("City", text: $cityDraft, icon: "location") {
                        Task { await WeatherAndClockStore.shared.searchAndSetCity(cityDraft) }
                    }
                    NBButton("Set", kind: .secondary) {
                        Task { await WeatherAndClockStore.shared.searchAndSetCity(cityDraft) }
                    }
                }
                .padding(.vertical, 4)
                NBToggleRow("Fahrenheit", isOn: $settings.useFahrenheit)
                NBToggleRow("Synced lyrics", subtitle: "Looks up the current song on LRCLIB", isOn: $settings.enableSyncedLyrics)
            }
            group("Gmail") {
                if let account = gmail.account {
                    HStack(spacing: 8) {
                        NBStatusDot(gmail.lastError == nil ? NB.green : NB.amber)
                        Text(account).font(NB.font(12, .medium)).foregroundStyle(NB.text)
                        Spacer()
                        NBButton("Sync", kind: .ghost) { Task { await gmail.sync() } }
                        NBButton("Disconnect", kind: .ghost) { gmail.disconnect() }
                    }
                    .padding(.vertical, 4)
                    NBToggleRow("New-mail notch alerts", subtitle: "Show sender and subject when unread mail arrives", isOn: $gmail.alertsEnabled)
                } else {
                    HStack(spacing: 10) {
                        Text("Not connected").font(NB.font(12)).foregroundStyle(NB.text3)
                        Spacer()
                        NBButton("Connect in Mail tab", icon: "envelope", kind: .secondary) {
                            NotchViewModel.shared.open(tab: .mail, sticky: true)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            group("Clipboard") {
                NBToggleRow("Skip password managers", subtitle: "Ignore concealed clipboard items", isOn: $settings.clipboardSkipConcealed)
                NBToggleRow("Read text in copied images", subtitle: "On-device OCR", isOn: $settings.clipboardOCRImages)
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 14) {
            Text(title).font(NB.font(12)).foregroundStyle(NB.text).frame(width: 56, alignment: .leading)
            NBSlider(value: value, range: range)
            Text("\(Int(value.wrappedValue))").font(NB.mono(11)).foregroundStyle(NB.text2).frame(width: 36, alignment: .trailing)
        }
        .padding(.vertical, 6)
    }

    private var tabsPage: some View {
        group("Visible tabs") {
            ForEach(settings.orderedTabs) { tab in
                HStack(spacing: 12) {
                    Image(systemName: tab.symbolName)
                        .font(.system(size: 12))
                        .foregroundStyle(settings.isEnabled(tab) ? NB.text : NB.text3)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.title).font(NB.font(12, .medium)).foregroundStyle(NB.text)
                        Text(tab.summary).font(NB.font(10.5)).foregroundStyle(NB.text3).lineLimit(1)
                    }
                    Spacer(minLength: 10)
                    NBToggle(
                        isOn: Binding(
                            get: { settings.isEnabled(tab) },
                            set: { settings.setEnabled(tab, $0) }
                        )
                    )
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var shortcutsPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            group("Global") {
                ForEach(GlobalShortcutAction.allCases, id: \.rawValue) { sc in
                    HStack {
                        Text(sc.title).font(NB.font(12)).foregroundStyle(NB.text)
                        Spacer()
                        NBKbd(sc.defaultKeyDisplay)
                    }
                    .padding(.vertical, 6)
                }
            }
            group("In the notch") {
                shortcutRow("Switch tab", "⌘1 – ⌘9")
                shortcutRow("Next tab", "⌃⇥")
                shortcutRow("Swipe tabs", "two fingers")
                shortcutRow("Close", "esc")
            }
        }
    }

    private func shortcutRow(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title).font(NB.font(12)).foregroundStyle(NB.text)
            Spacer()
            NBKbd(key)
        }
        .padding(.vertical, 6)
    }

    private var automationPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            group("Local API") {
                NBToggleRow("Enable HTTP API", subtitle: "127.0.0.1 only — never exposed to the network", isOn: $settings.localAPIEnabled)
                    .onChange(of: settings.localAPIEnabled) { _, _ in api.startIfEnabled() }
                HStack(spacing: 8) {
                    NBStatusDot(api.isListening ? NB.green : NB.text3)
                    Text(api.isListening ? "Listening on 127.0.0.1:\(api.listeningPort)" : "Stopped")
                        .font(NB.mono(11.5))
                        .foregroundStyle(NB.text2)
                }
                .padding(.vertical, 6)
                HStack(spacing: 8) {
                    Text(settings.localAPIToken)
                        .font(NB.mono(11, .regular))
                        .foregroundStyle(NB.text2)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    NBButton("Copy", kind: .ghost) { ClipboardStore.shared.copyText(settings.localAPIToken) }
                    NBButton("Rotate", kind: .ghost) { settings.regenerateAPIToken() }
                }
                .padding(.vertical, 4)
            }
            group("Command line") {
                HStack(spacing: 10) {
                    NBButton("Install notchbox command", icon: "terminal", kind: .primary) {
                        switch api.installCLIScript() {
                        case .success(let path): cliInstallStatus = "Installed at \(path)"
                        case .failure(let err): cliInstallStatus = err.localizedDescription
                        }
                    }
                    if !cliInstallStatus.isEmpty {
                        Text(cliInstallStatus).font(NB.font(10.5)).foregroundStyle(NB.text3)
                    }
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(["notchbox notify \"Build done\"", "notchbox progress deploy 60", "notchbox timer 25", "notchbox run npm test"], id: \.self) { line in
                        Text(line).font(NB.mono(11, .regular)).foregroundStyle(NB.text3)
                    }
                }
                .padding(.vertical, 6)
            }
            group("Links") {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(["notchbox://open/mail", "notchbox://timer?minutes=15", "notchbox://keepawake?minutes=60"], id: \.self) { line in
                        Text(line).font(NB.mono(11, .regular)).foregroundStyle(NB.text3)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }
}

struct SettingsSidebarItem: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 11.5)).frame(width: 16)
                Text(title).font(NB.font(12.5, selected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(selected ? NB.text : NB.text2)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? NB.surfaceActive : (hovering ? NB.surface : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }
}
