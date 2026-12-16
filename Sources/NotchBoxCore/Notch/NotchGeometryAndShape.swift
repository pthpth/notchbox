import AppKit
import SwiftUI

public struct NotchScreenGeometry: Equatable {
    public let screenFrame: CGRect
    public let hasHardwareNotch: Bool
    public let notchCutoutRect: CGRect

    public init(screenFrame: CGRect, hasHardwareNotch: Bool, notchCutoutRect: CGRect) {
        self.screenFrame = screenFrame
        self.hasHardwareNotch = hasHardwareNotch
        self.notchCutoutRect = notchCutoutRect
    }

    @MainActor
    public static func resolveTargetScreen(settings: AppSettings? = nil) -> (NSScreen, NotchScreenGeometry)? {
        let settings = settings ?? AppSettings.shared
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        // Prefer screen with hardware notch, else main/mouse screen if showOnNonNotchDisplays
        let mouseLoc = NSEvent.mouseLocation
        let mouseScreen = screens.first { NSMouseInRect(mouseLoc, $0.frame, false) }
        let candidateScreens: [NSScreen] = [mouseScreen, NSScreen.main].compactMap { $0 } + screens

        for screen in candidateScreens {
            let geom = measure(screen: screen, settings: settings)
            if geom.hasHardwareNotch || settings.showOnNonNotchDisplays {
                return (screen, geom)
            }
        }
        return nil
    }

    @MainActor
    public static func measure(screen: NSScreen, settings: AppSettings? = nil) -> NotchScreenGeometry {
        let settings = settings ?? AppSettings.shared
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top
        if topInset > 0,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            let cutoutX = leftArea.maxX
            let cutoutWidth = max(140, rightArea.minX - leftArea.maxX)
            let cutoutHeight = max(28, topInset)
            let rect = CGRect(
                x: cutoutX,
                y: frame.maxY - cutoutHeight,
                width: cutoutWidth,
                height: cutoutHeight
            )
            return NotchScreenGeometry(screenFrame: frame, hasHardwareNotch: true, notchCutoutRect: rect)
        }

        let vw = max(140, settings.virtualNotchWidth)
        let vh = max(26, settings.virtualNotchHeight)
        let rect = CGRect(
            x: frame.midX - vw / 2.0,
            y: frame.maxY - vh,
            width: vw,
            height: vh
        )
        return NotchScreenGeometry(screenFrame: frame, hasHardwareNotch: false, notchCutoutRect: rect)
    }

    public static func isActiveSpaceFullscreen(on screen: NSScreen) -> Bool {
        // When an app enters native macOS fullscreen on a screen, visibleFrame height equals frame height (menu bar hidden)
        let menuBarHidden = abs(screen.visibleFrame.maxY - screen.frame.maxY) < 1.0
        let dockHiddenToo = abs(screen.visibleFrame.height - screen.frame.height) < 2.0
        return menuBarHidden && dockHiddenToo
    }
}

public struct NotchShape: Shape {
    public var topCornerRadius: CGFloat
    public var bottomCornerRadius: CGFloat

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    public init(topCornerRadius: CGFloat = 10, bottomCornerRadius: CGFloat = 20) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    public func path(in rect: CGRect) -> Path {
        let tr = max(0, min(topCornerRadius, rect.width * 0.15, rect.height * 0.45))
        let br = max(0, min(bottomCornerRadius, (rect.width - tr * 2) * 0.45, rect.height - tr))
        // Continuous-curvature (squircle-like) handle factor
        let k: CGFloat = 0.56

        var path = Path()
        // Top-left ear: flares outward so the shape melts into the top screen edge
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.minX + tr, y: rect.minY + tr),
            control1: CGPoint(x: rect.minX + tr * k, y: rect.minY),
            control2: CGPoint(x: rect.minX + tr, y: rect.minY + tr * (1 - k))
        )
        // Left edge
        path.addLine(to: CGPoint(x: rect.minX + tr, y: rect.maxY - br))
        // Bottom-left continuous corner
        path.addCurve(
            to: CGPoint(x: rect.minX + tr + br, y: rect.maxY),
            control1: CGPoint(x: rect.minX + tr, y: rect.maxY - br * (1 - k)),
            control2: CGPoint(x: rect.minX + tr + br * (1 - k), y: rect.maxY)
        )
        // Bottom edge
        path.addLine(to: CGPoint(x: rect.maxX - tr - br, y: rect.maxY))
        // Bottom-right continuous corner
        path.addCurve(
            to: CGPoint(x: rect.maxX - tr, y: rect.maxY - br),
            control1: CGPoint(x: rect.maxX - tr - br * (1 - k), y: rect.maxY),
            control2: CGPoint(x: rect.maxX - tr, y: rect.maxY - br * (1 - k))
        )
        // Right edge
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY + tr))
        // Top-right ear
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.maxX - tr, y: rect.minY + tr * (1 - k)),
            control2: CGPoint(x: rect.maxX - tr * k, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

public struct ShakeDetector {
    private var samples: [(x: CGFloat, time: TimeInterval)] = []

    public init() {}

    public mutating func addSample(point: CGPoint, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        samples.append((point.x, timestamp))
        let cutoff = timestamp - 0.55
        samples.removeAll { $0.time < cutoff }
        guard samples.count >= 6 else { return false }

        var reversals = 0
        var lastDir = 0
        var anchorX = samples[0].x

        for s in samples.dropFirst() {
            let dx = s.x - anchorX
            if abs(dx) >= 26 {
                let dir = dx > 0 ? 1 : -1
                if lastDir != 0 && dir != lastDir {
                    reversals += 1
                }
                lastDir = dir
                anchorX = s.x
            }
        }
        if reversals >= 3 {
            samples.removeAll()
            return true
        }
        return false
    }
}
