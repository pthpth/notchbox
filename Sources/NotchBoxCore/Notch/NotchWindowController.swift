import AppKit
import SwiftUI
import Combine

public final class NotchPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, NotchViewModel.shared.mode == .open {
            activateAndMakeKey()
        }
        super.sendEvent(event)
    }

    public func activateAndMakeKey() {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        if !isKeyWindow {
            makeKeyAndOrderFront(nil)
        }
    }

    public static func editAction(for event: NSEvent) -> Selector? {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        if flags == .command {
            switch chars {
            case "v": return #selector(NSText.paste(_:))
            case "c": return #selector(NSText.copy(_:))
            case "x": return #selector(NSText.cut(_:))
            case "a": return #selector(NSText.selectAll(_:))
            case "z": return Selector(("undo:"))
            default: return nil
            }
        }
        if flags == [.command, .shift], chars == "z" {
            return Selector(("redo:"))
        }
        return nil
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let action = Self.editAction(for: event) {
            if NSApp.sendAction(action, to: nil, from: self) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
public final class NotchWindowController: NSObject {
    public static let shared = NotchWindowController()

    public private(set) var panel: NotchPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var localScrollMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var shakeDetector = ShakeDetector()
    private var lastPasteboardDragCount: Int = -1
    private var pointerInside: Bool = false

    public func start<Content: View>(rootView: Content) {
        guard panel == nil else { return }

        let initialRect = NSRect(x: 500, y: 800, width: 720, height: 440)
        let notchPanel = NotchPanel(contentRect: initialRect)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = initialRect
        notchPanel.contentView = hostingView
        self.panel = notchPanel

        updateScreenAndFrame()
        notchPanel.orderFrontRegardless()

        installEventMonitors()
        bindStateObservers()
    }

    public func activateForTextInput() {
        panel?.activateAndMakeKey()
    }

    public func stop() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        if let m = localScrollMonitor { NSEvent.removeMonitor(m); localScrollMonitor = nil }
        cancellables.removeAll()
        panel?.orderOut(nil)
        panel = nil
    }

    public func updateScreenAndFrame() {
        guard let panel else { return }
        let vm = NotchViewModel.shared
        let settings = AppSettings.shared

        panel.sharingType = settings.excludeFromCapture ? .none : .readOnly

        guard let (screen, geom) = NotchScreenGeometry.resolveTargetScreen(settings: settings) else {
            panel.orderOut(nil)
            return
        }

        if settings.hideInFullscreen && NotchScreenGeometry.isActiveSpaceFullscreen(on: screen) {
            panel.orderOut(nil)
            return
        }

        if vm.geometry != geom {
            vm.geometry = geom
        }

        // Fixed canvas window flush to top-center of target screen so SwiftUI spring animations never jitter
        let canvasW = min(max(760, settings.openPanelWidth + 60), geom.screenFrame.width)
        let canvasH = min(max(480, settings.openPanelHeight + 50), geom.screenFrame.height)
        let originX = geom.notchCutoutRect.midX - canvasW / 2.0
        let originY = geom.screenFrame.maxY - canvasH
        let targetFrame = NSRect(x: originX, y: originY, width: canvasW, height: canvasH)

        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: true)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
        updateMousePassthrough()
    }

    private func activeHitRectInScreen() -> CGRect {
        let vm = NotchViewModel.shared
        let size = vm.activeSize()
        let midX = vm.geometry.notchCutoutRect.midX
        let topY = vm.geometry.screenFrame.maxY
        return CGRect(
            x: midX - size.width / 2.0,
            y: topY - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func updateMousePassthrough() {
        guard let panel else { return }
        if NSEvent.pressedMouseButtons == 0 && NotchViewModel.shared.isDragTargetingNotch {
            NotchViewModel.shared.isDragTargetingNotch = false
        }
        let mouse = NSEvent.mouseLocation
        let hitRect = activeHitRectInScreen().insetBy(dx: -8, dy: -6)
        let inside = hitRect.contains(mouse)
        panel.ignoresMouseEvents = !inside

        if inside && !pointerInside {
            pointerInside = true
            NotchViewModel.shared.pointerEnteredHotZone()
        } else if !inside && pointerInside {
            pointerInside = false
            NotchViewModel.shared.pointerExitedPanel()
        }
    }

    private func installEventMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            Task { @MainActor in
                self?.handleGlobalMouseEvent(event)
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.updateMousePassthrough()
            return event
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if self.handleKeyDown(event) {
                return nil
            }
            return event
        }

        localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { event in
            if NotchViewModel.shared.mode == .open,
               event.hasPreciseScrollingDeltas,
               abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 2.0,
               abs(event.scrollingDeltaX) > 22,
               event.phase == .began {
                NotchViewModel.shared.selectNextTab(offset: event.scrollingDeltaX < 0 ? 1 : -1)
            }
            return event
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateScreenAndFrame()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateScreenAndFrame()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.pointerInside = false
                NotchViewModel.shared.isDragTargetingNotch = false
                self?.updateScreenAndFrame()
            }
        }
    }

    private func handleGlobalMouseEvent(_ event: NSEvent) {
        updateMousePassthrough()
        let vm = NotchViewModel.shared
        let mouse = NSEvent.mouseLocation

        if event.type == .leftMouseDown && vm.mode == .open && !vm.isPinned {
            if !activeHitRectInScreen().contains(mouse) {
                vm.close(force: false)
            }
        }

        if event.type == .leftMouseDragged {
            let dragPb = NSPasteboard(name: .drag)
            let isDraggingItems = dragPb.changeCount != lastPasteboardDragCount || (dragPb.types?.isEmpty == false)
            if isDraggingItems {
                let topStrip = CGRect(
                    x: vm.geometry.notchCutoutRect.minX - 120,
                    y: vm.geometry.screenFrame.maxY - 60,
                    width: vm.geometry.notchCutoutRect.width + 240,
                    height: 60
                )
                if topStrip.contains(mouse) {
                    vm.isDragTargetingNotch = true
                    if vm.mode != .open {
                        vm.open(tab: .shelf, sticky: false)
                    }
                } else if AppSettings.shared.shakeToOpenShelf,
                          shakeDetector.addSample(point: mouse) {
                    vm.isDragTargetingNotch = true
                    vm.open(tab: .shelf, sticky: false)
                }
            }
        } else if event.type == .leftMouseUp {
            lastPasteboardDragCount = NSPasteboard(name: .drag).changeCount
            if vm.isDragTargetingNotch {
                vm.isDragTargetingNotch = false
            }
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let vm = NotchViewModel.shared
        guard vm.mode == .open else { return false }

        if event.keyCode == 53 { // Esc
            vm.close(force: true)
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers, let digit = Int(chars), (1...9).contains(digit) {
            vm.selectTabByIndex(digit)
            return true
        }
        if flags == .control && event.keyCode == 48 { // Ctrl + Tab
            vm.selectNextTab(offset: 1)
            return true
        }
        return false
    }

    private func bindStateObservers() {
        NotchViewModel.shared.$mode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateScreenAndFrame()
            }
            .store(in: &cancellables)

        LiveActivityCenter.shared.$itemsById
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMousePassthrough()
            }
            .store(in: &cancellables)

        NoticeCenter.shared.$activeNotice
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateMousePassthrough()
            }
            .store(in: &cancellables)

        // Re-fit the canvas when size/appearance settings change.
        AppSettings.shared.objectWillChange
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateScreenAndFrame()
            }
            .store(in: &cancellables)
    }
}
