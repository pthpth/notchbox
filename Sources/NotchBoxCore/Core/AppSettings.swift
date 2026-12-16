import Foundation
import SwiftUI
import Combine

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    @AppStorage("notchbox.showOnNonNotchDisplays") public var showOnNonNotchDisplays: Bool = true
    @AppStorage("notchbox.virtualNotchWidth") public var virtualNotchWidth: Double = 210
    @AppStorage("notchbox.virtualNotchHeight") public var virtualNotchHeight: Double = 32
    @AppStorage("notchbox.openPanelWidth") public var openPanelWidth: Double = 660
    @AppStorage("notchbox.openPanelHeight") public var openPanelHeight: Double = 390
    @AppStorage("notchbox.hideInFullscreen") public var hideInFullscreen: Bool = false
    @AppStorage("notchbox.openOnHover") public var openOnHover: Bool = true
    @AppStorage("notchbox.hoverDelayMs") public var hoverDelayMs: Double = 160
    @AppStorage("notchbox.shakeToOpenShelf") public var shakeToOpenShelf: Bool = true
    @AppStorage("notchbox.accentHex") public var accentHex: String = "#FFFFFF"
    @AppStorage("notchbox.colorClosedNotch") public var colorClosedNotch: Bool = false
    @AppStorage("notchbox.excludeFromCapture") public var excludeFromCapture: Bool = false

    @AppStorage("notchbox.clipboardSkipConcealed") public var clipboardSkipConcealed: Bool = true
    @AppStorage("notchbox.clipboardOCRImages") public var clipboardOCRImages: Bool = false
    @AppStorage("notchbox.clipboardMaxItems") public var clipboardMaxItems: Int = 150

    @AppStorage("notchbox.weatherCity") public var weatherCity: String = "San Francisco"
    @AppStorage("notchbox.weatherLatitude") public var weatherLatitude: Double = 37.7749
    @AppStorage("notchbox.weatherLongitude") public var weatherLongitude: Double = -122.4194
    @AppStorage("notchbox.useFahrenheit") public var useFahrenheit: Bool = false
    @AppStorage("notchbox.enableSyncedLyrics") public var enableSyncedLyrics: Bool = true

    @AppStorage("notchbox.pomodoroFocusMin") public var pomodoroFocusMin: Int = 25
    @AppStorage("notchbox.pomodoroShortBreakMin") public var pomodoroShortBreakMin: Int = 5
    @AppStorage("notchbox.pomodoroLongBreakMin") public var pomodoroLongBreakMin: Int = 15
    @AppStorage("notchbox.pomodoroAutoCycle") public var pomodoroAutoCycle: Bool = false

    @AppStorage("notchbox.localAPIEnabled") public var localAPIEnabled: Bool = true
    @AppStorage("notchbox.localAPIPort") public var localAPIPort: Int = 52526
    @AppStorage("notchbox.localAPIToken") public var localAPIToken: String = ""

    @AppStorage("notchbox.allowURLActionsWithoutPrompt") public var allowURLActionsWithoutPrompt: Bool = false
    @AppStorage("notchbox.dndNotices") public var dndNotices: Bool = false

    @Published public var orderedTabs: [NotchTab] = NotchTab.allCases
    @Published public var disabledTabs: Set<NotchTab> = []

    private let orderKey = "notchbox.moduleOrder"
    private let disabledKey = "notchbox.disabledModules"

    public init() {
        if localAPIToken.isEmpty {
            localAPIToken = Self.generateToken()
        }
        loadTabConfiguration()
    }

    public static func generateToken() -> String {
        let bytes = (0..<18).map { _ in UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public func regenerateAPIToken() {
        localAPIToken = Self.generateToken()
        objectWillChange.send()
    }

    public var enabledTabs: [NotchTab] {
        let filtered = orderedTabs.filter { !disabledTabs.contains($0) }
        return filtered.isEmpty ? [.home] : filtered
    }

    public func isEnabled(_ tab: NotchTab) -> Bool {
        !disabledTabs.contains(tab)
    }

    public func setEnabled(_ tab: NotchTab, _ enabled: Bool) {
        if enabled {
            disabledTabs.remove(tab)
        } else if enabledTabs.count > 1 || !enabledTabs.contains(tab) {
            disabledTabs.insert(tab)
        }
        saveTabConfiguration()
    }

    public func moveTabs(from source: IndexSet, to destination: Int) {
        orderedTabs.move(fromOffsets: source, toOffset: destination)
        saveTabConfiguration()
    }

    private func loadTabConfiguration() {
        if let rawOrder = UserDefaults.standard.stringArray(forKey: orderKey) {
            var loaded = rawOrder.compactMap { NotchTab(rawValue: $0) }
            for (idx, tab) in NotchTab.allCases.enumerated() where !loaded.contains(tab) {
                loaded.insert(tab, at: min(idx, loaded.count))
            }
            orderedTabs = loaded
        }
        if let rawDisabled = UserDefaults.standard.stringArray(forKey: disabledKey) {
            disabledTabs = Set(rawDisabled.compactMap { NotchTab(rawValue: $0) })
        }
    }

    private func saveTabConfiguration() {
        UserDefaults.standard.set(orderedTabs.map(\.rawValue), forKey: orderKey)
        UserDefaults.standard.set(disabledTabs.map(\.rawValue), forKey: disabledKey)
    }

    public var accentColor: Color {
        Color(hex: accentHex) ?? .blue
    }
}

public extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
