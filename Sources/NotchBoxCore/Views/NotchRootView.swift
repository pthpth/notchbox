import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct NotchRootView: View {
    @ObservedObject var vm = NotchViewModel.shared
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var liveCenter = LiveActivityCenter.shared
    @ObservedObject var noticeCenter = NoticeCenter.shared
    @Namespace private var tabNamespace

    public var onOpenPalette: () -> Void
    public var onOpenSettings: () -> Void

    public init(onOpenPalette: @escaping () -> Void = {}, onOpenSettings: @escaping () -> Void = {}) {
        self.onOpenPalette = onOpenPalette
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        let size = vm.activeSize(settings: settings, liveCenter: liveCenter, noticeCenter: noticeCenter)
        let radii = vm.cornerRadii()
        let shape = NotchShape(topCornerRadius: radii.top, bottomCornerRadius: radii.bottom)
        let expanded = vm.mode != .closed

        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                Color.black

                Group {
                    switch vm.mode {
                    case .closed:
                        closedContent(size: size)
                            .transition(.nbBlurFade)
                    case .peek:
                        peekContent
                            .transition(.nbBlurFade)
                    case .open:
                        openContent
                            .transition(.nbBlurFade)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .overlay(edgeHighlight(shape: shape, visible: expanded))
            .overlay(dropTargetHighlight(shape: shape))
            .shadow(color: .black.opacity(expanded ? 0.6 : 0), radius: vm.mode == .open ? 30 : 16, x: 0, y: 12)
            .onDrop(of: [.fileURL], isTargeted: $vm.isDragTargetingNotch) { providers in
                handleDroppedFileProviders(providers)
            }
            .animation(NB.morph, value: liveCenter.topSlots(limit: 2).map(\.id))
            .animation(NB.morph, value: noticeCenter.activeNotice?.id)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Edge treatments

    private func edgeHighlight(shape: NotchShape, visible: Bool) -> some View {
        shape
            .stroke(
                LinearGradient(
                    colors: [Color.white.opacity(0.14), Color.white.opacity(0.035)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.5
            )
            // Hide the flat top edge so the panel melts into the screen bezel.
            .mask(
                VStack(spacing: 0) {
                    Color.clear.frame(height: 2)
                    Color.white
                }
            )
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func dropTargetHighlight(shape: NotchShape) -> some View {
        shape
            .stroke(Color.white.opacity(vm.isDragTargetingNotch ? 0.45 : 0), lineWidth: 1)
            .mask(
                VStack(spacing: 0) {
                    Color.clear.frame(height: 2)
                    Color.white
                }
            )
            .animation(NB.micro, value: vm.isDragTargetingNotch)
            .allowsHitTesting(false)
    }

    // MARK: - Closed

    @ViewBuilder
    private func closedContent(size: CGSize) -> some View {
        if let notice = noticeCenter.activeNotice {
            noticeBanner(notice)
        } else {
            let pills = liveCenter.topSlots(limit: 2)
            HStack(spacing: 0) {
                if pills.count == 1, let only = pills.first {
                    pillGlyph(only)
                    Spacer(minLength: vm.geometry.notchCutoutRect.width)
                    pillValue(only)
                } else if pills.count >= 2 {
                    HStack(spacing: 6) {
                        pillGlyph(pills[0])
                        pillValue(pills[0])
                    }
                    Spacer(minLength: vm.geometry.notchCutoutRect.width)
                    HStack(spacing: 6) {
                        pillGlyph(pills[1])
                        pillValue(pills[1])
                    }
                } else {
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture {
                if let first = pills.first {
                    vm.open(tab: first.targetTab ?? .home, sticky: true)
                } else {
                    vm.open(sticky: !settings.openOnHover)
                }
            }
        }
    }

    private func tint(for item: LiveActivityItem) -> Color {
        Color(hex: item.accentHex) ?? NB.text
    }

    private func pillGlyph(_ item: LiveActivityItem) -> some View {
        Image(systemName: item.symbolName)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint(for: item))
            .symbolRenderingMode(.hierarchical)
            .frame(width: 16)
    }

    @ViewBuilder
    private func pillValue(_ item: LiveActivityItem) -> some View {
        switch item.trailing {
        case .text(let t):
            Text(t)
                .font(NB.mono(11.5, .medium))
                .foregroundStyle(NB.text)
                .contentTransition(.numericText(countsDown: true))
                .animation(NB.snappy, value: t)
        case .badge(let t):
            Text(t)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(tint(for: item))
        case .progress(let p):
            HStack(spacing: 5) {
                NBRing(progress: p, lineWidth: 2, tint: tint(for: item))
                    .frame(width: 11, height: 11)
                Text("\(Int(p * 100))%")
                    .font(NB.mono(11, .medium))
                    .foregroundStyle(NB.text)
                    .contentTransition(.numericText())
                    .animation(NB.snappy, value: p)
            }
        case .waveform:
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NB.text)
                .symbolEffect(.variableColor.iterative)
        }
    }

    private func noticeBanner(_ notice: NotchNotice) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 11) {
                ZStack {
                    Circle().fill(notice.tintColor.opacity(0.16))
                    Image(systemName: notice.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(notice.tintColor)
                }
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text(notice.title)
                        .font(NB.font(12.5, .semibold))
                        .foregroundStyle(NB.text)
                        .lineLimit(1)
                    if let sub = notice.subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(NB.font(11))
                            .foregroundStyle(NB.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 11)
        }
        .contentShape(Rectangle())
        .onHover { noticeCenter.isHovered = $0 }
        .onTapGesture {
            let target = notice.targetTab
            noticeCenter.dismissActive()
            if let target {
                vm.open(tab: target, sticky: true)
            }
        }
    }

    // MARK: - Peek

    private var peekContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 22) {
                Spacer(minLength: 0)
                ForEach(liveCenter.topSlots(limit: 3)) { item in
                    HStack(spacing: 6) {
                        pillGlyph(item)
                        Text(item.label)
                            .font(NB.font(11.5, .medium))
                            .foregroundStyle(NB.text2)
                            .lineLimit(1)
                        pillValue(item)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
        }
        .contentShape(Rectangle())
        .onTapGesture { vm.open(sticky: true) }
    }

    // MARK: - Open

    private var openContent: some View {
        let openSize = vm.openPanelSize(settings: settings)
        let hasHW = vm.geometry.hasHardwareNotch

        return VStack(spacing: 0) {
            if hasHW {
                cameraStrip
                    .frame(height: vm.geometry.notchCutoutRect.height)
            }

            header
                .padding(.horizontal, 16)
                .padding(.top, hasHW ? 4 : 14)
                .padding(.bottom, 12)

            ZStack(alignment: .top) {
                tabBody(vm.selectedTab)
                    .id(vm.selectedTab)
                    .transition(.nbTabSwap)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(width: openSize.width, height: openSize.height, alignment: .top)
    }

    /// The row level with the camera housing: quiet context on both sides of the hardware notch.
    private var cameraStrip: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            HStack(spacing: 0) {
                Text(ctx.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(NB.font(11, .medium))
                    .foregroundStyle(NB.text3)
                Spacer(minLength: vm.geometry.notchCutoutRect.width + 24)
                Text(ctx.date.formatted(date: .omitted, time: .shortened))
                    .font(NB.mono(11, .medium))
                    .foregroundStyle(NB.text3)
            }
            .padding(.horizontal, 26)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(settings.enabledTabs) { tab in
                        NotchTabPill(
                            tab: tab,
                            selected: vm.selectedTab == tab,
                            namespace: tabNamespace
                        ) {
                            withAnimation(NB.snappy) { vm.selectedTab = tab }
                        }
                    }
                }
                .padding(.vertical, 1)
            }

            HStack(spacing: 2) {
                NBIconButton(icon: "magnifyingglass", help: "Command Palette  ⌃⌥K", action: onOpenPalette)
                NBIconButton(icon: vm.isPinned ? "pin.fill" : "pin", active: vm.isPinned, help: vm.isPinned ? "Unpin" : "Keep open") {
                    withAnimation(NB.snappy) { vm.isPinned.toggle() }
                }
                NBIconButton(icon: "gearshape", help: "Settings", action: onOpenSettings)
            }
        }
    }

    @ViewBuilder
    private func tabBody(_ tab: NotchTab) -> some View {
        switch tab {
        case .home: HomeTabView()
        case .mail: MailTabView()
        case .shelf: ShelfTabView()
        case .clipboard: ClipboardTabView()
        case .timer: TimerTabView()
        case .sound: SoundControlsTabView()
        case .calendar: GoogleCalendarTabView()
        case .stats: StatsTabView()
        }
    }

    // MARK: - Drops

    private func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        var collected: [URL] = []
        let lock = NSLock()
        let group = DispatchGroup()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                }
                if let url {
                    lock.lock()
                    collected.append(url)
                    lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            guard !collected.isEmpty else { return }
            ShelfStore.shared.addURLs(collected)
            vm.open(tab: .shelf, sticky: true)
        }
        return true
    }
}

// MARK: - Tab Pill

struct NotchTabPill: View {
    let tab: NotchTab
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                if selected {
                    Text(tab.title)
                        .font(NB.font(11.5, .semibold))
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                }
            }
            .foregroundStyle(selected ? Color.black : (hovering ? NB.text : NB.text2))
            .padding(.horizontal, selected ? 11 : 8)
            .frame(height: 26)
            .background {
                if selected {
                    Capsule()
                        .fill(Color.white.opacity(0.94))
                        .matchedGeometryEffect(id: "active-tab", in: namespace)
                } else if hovering {
                    Capsule().fill(NB.surfaceHover)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(NBPressStyle())
        .help(tab.title)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }
}
