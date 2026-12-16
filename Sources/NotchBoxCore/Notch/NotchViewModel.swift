import AppKit
import SwiftUI
import Combine

public enum NotchDisplayMode: String, Equatable, Sendable {
    case closed
    case peek
    case open
}

@MainActor
public final class NotchViewModel: ObservableObject {
    public static let shared = NotchViewModel()

    @Published public var mode: NotchDisplayMode = .closed
    @Published public var isPinned: Bool = false
    @Published public var selectedTab: NotchTab = .home
    @Published public var isDragTargetingNotch: Bool = false
    @Published public var geometry: NotchScreenGeometry = NotchScreenGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        hasHardwareNotch: false,
        notchCutoutRect: CGRect(x: 615, y: 868, width: 210, height: 32)
    )

    private var hoverOpenTask: Task<Void, Never>?
    private var hoverCloseTask: Task<Void, Never>?

    public init() {}

    public func open(tab: NotchTab? = nil, sticky: Bool = false) {
        hoverCloseTask?.cancel()
        hoverOpenTask?.cancel()
        if let tab {
            if !AppSettings.shared.isEnabled(tab) {
                AppSettings.shared.setEnabled(tab, true)
            }
            if mode == .open && selectedTab != tab {
                withAnimation(NB.snappy) { selectedTab = tab }
            } else {
                selectedTab = tab
            }
        } else if !AppSettings.shared.isEnabled(selectedTab) {
            selectedTab = AppSettings.shared.enabledTabs.first ?? .home
        }
        if sticky {
            isPinned = true
        }
        guard mode != .open else { return }
        withAnimation(NB.morph) {
            mode = .open
        }
    }

    public func close(force: Bool = false) {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        if isPinned && !force { return }
        if force { isPinned = false }
        guard mode != .closed || isDragTargetingNotch else { return }
        withAnimation(NB.collapse) {
            mode = .closed
            isDragTargetingNotch = false
        }
    }

    public func toggle() {
        if mode == .open {
            close(force: true)
        } else {
            open(sticky: true)
        }
    }

    public func selectNextTab(offset: Int = 1) {
        let tabs = AppSettings.shared.enabledTabs
        guard !tabs.isEmpty else { return }
        let idx = tabs.firstIndex(of: selectedTab) ?? 0
        let next = ((idx + offset) % tabs.count + tabs.count) % tabs.count
        withAnimation(NB.snappy) {
            selectedTab = tabs[next]
        }
    }

    public func selectTabByIndex(_ oneBasedIndex: Int) {
        let tabs = AppSettings.shared.enabledTabs
        let idx = oneBasedIndex - 1
        guard idx >= 0 && idx < tabs.count else { return }
        withAnimation(NB.snappy) {
            selectedTab = tabs[idx]
        }
    }

    public func pointerEnteredHotZone() {
        hoverCloseTask?.cancel()
        guard mode != .open else { return }

        let hasLive = !LiveActivityCenter.shared.rankedItems.isEmpty
        if hasLive && mode == .closed {
            withAnimation(NB.morph) {
                mode = .peek
            }
        }

        guard AppSettings.shared.openOnHover else { return }
        hoverOpenTask?.cancel()
        // When a live preview (peek) is showing, give the user a moment to read it first.
        let baseDelay = max(60, AppSettings.shared.hoverDelayMs)
        let delayMs = hasLive ? max(520, baseDelay) : baseDelay
        let delayNs = UInt64(delayMs * 1_000_000)
        hoverOpenTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delayNs)
            if !Task.isCancelled {
                self.open(sticky: false)
            }
        }
    }

    public func pointerExitedPanel() {
        hoverOpenTask?.cancel()
        guard !isPinned, !isDragTargetingNotch, mode != .closed else { return }
        hoverCloseTask?.cancel()
        hoverCloseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            if !Task.isCancelled && !self.isPinned && !self.isDragTargetingNotch {
                self.close(force: false)
            }
        }
    }

    public func openPanelSize(settings: AppSettings? = nil) -> CGSize {
        let settings = settings ?? AppSettings.shared
        let w = min(max(560, settings.openPanelWidth), geometry.screenFrame.width - 40)
        let h = min(max(330, settings.openPanelHeight), geometry.screenFrame.height - 80)
        return CGSize(width: w, height: h)
    }

    public func activeSize(
        settings: AppSettings? = nil,
        liveCenter: LiveActivityCenter? = nil,
        noticeCenter: NoticeCenter? = nil
    ) -> CGSize {
        let settings = settings ?? AppSettings.shared
        let liveCenter = liveCenter ?? LiveActivityCenter.shared
        let noticeCenter = noticeCenter ?? NoticeCenter.shared

        let baseW = geometry.notchCutoutRect.width
        let baseH = geometry.notchCutoutRect.height

        switch mode {
        case .open:
            return openPanelSize(settings: settings)
        case .peek:
            return CGSize(width: max(baseW + 200, 400), height: baseH + 44)
        case .closed:
            if noticeCenter.activeNotice != nil {
                return CGSize(width: max(baseW + 200, 380), height: baseH + 46)
            }
            let pillCount = liveCenter.topSlots(limit: 2).count
            if pillCount > 0 {
                let extra: CGFloat = pillCount == 1 ? 120 : 200
                return CGSize(width: baseW + extra, height: baseH)
            }
            return CGSize(width: baseW + 12, height: baseH)
        }
    }

    public func cornerRadii() -> (top: CGFloat, bottom: CGFloat) {
        switch mode {
        case .closed:
            return (top: 6, bottom: 12)
        case .peek:
            return (top: 9, bottom: 20)
        case .open:
            return (top: 12, bottom: 30)
        }
    }
}
