import Foundation
import SwiftUI

public struct LiveActivityItem: Identifiable, Equatable, Sendable {
    public enum Trailing: Equatable, Sendable {
        case text(String)
        case progress(Double)
        case waveform
        case badge(String)
    }

    public let id: String
    public var label: String
    public var symbolName: String
    public var accentHex: String
    public var trailing: Trailing
    public var targetTab: NotchTab?
    public var priority: Int
    public var updatedAt: Date
    public var expiresAt: Date?

    public init(
        id: String,
        label: String,
        symbolName: String,
        accentHex: String = "#FFFFFF",
        trailing: Trailing,
        targetTab: NotchTab? = nil,
        priority: Int = 50,
        updatedAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.symbolName = symbolName
        self.accentHex = accentHex
        self.trailing = trailing
        self.targetTab = targetTab
        self.priority = priority
        self.updatedAt = updatedAt
        self.expiresAt = expiresAt
    }
}

@MainActor
public final class LiveActivityCenter: ObservableObject {
    public static let shared = LiveActivityCenter()

    @Published public private(set) var itemsById: [String: LiveActivityItem] = [:]
    private var expiryTimer: Timer?

    public init() {
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pruneExpired()
            }
        }
    }

    public func upsert(_ item: LiveActivityItem) {
        itemsById[item.id] = item
    }

    public func remove(id: String) {
        itemsById.removeValue(forKey: id)
    }

    public var rankedItems: [LiveActivityItem] {
        let now = Date()
        return itemsById.values
            .filter { item in
                if let exp = item.expiresAt { return exp > now }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    public func topSlots(limit: Int = 2) -> [LiveActivityItem] {
        Array(rankedItems.prefix(limit))
    }

    private func pruneExpired() {
        let now = Date()
        let expiredKeys = itemsById.compactMap { key, value -> String? in
            if let exp = value.expiresAt, exp <= now { return key }
            return nil
        }
        for key in expiredKeys {
            itemsById.removeValue(forKey: key)
        }
    }
}

public struct NotchNotice: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var subtitle: String?
    public var symbolName: String
    public var colorName: String
    public var source: String
    public var targetTab: NotchTab?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        subtitle: String? = nil,
        symbolName: String = "bell.fill",
        colorName: String = "blue",
        source: String = "NotchBox",
        targetTab: NotchTab? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.colorName = colorName
        self.source = source
        self.targetTab = targetTab
        self.createdAt = createdAt
    }

    public var tintColor: Color {
        switch colorName.lowercased() {
        case "green": return .green
        case "red": return .red
        case "orange", "amber", "yellow": return .orange
        case "purple": return .purple
        case "pink": return .pink
        default:
            if let hex = Color(hex: colorName) { return hex }
            return .blue
        }
    }
}

@MainActor
public final class NoticeCenter: ObservableObject {
    public static let shared = NoticeCenter()

    @Published public private(set) var activeNotice: NotchNotice?
    @Published public private(set) var history: [NotchNotice] = []
    @Published public var isHovered: Bool = false

    private var queue: [NotchNotice] = []
    private var dismissTask: Task<Void, Never>?
    private let historyFile = "notices-history.json"

    public init() {
        if let saved = AppPaths.loadJSON([NotchNotice].self, from: historyFile) {
            history = saved
        }
    }

    public func post(_ notice: NotchNotice) {
        history.insert(notice, at: 0)
        if history.count > 200 {
            history = Array(history.prefix(200))
        }
        AppPaths.saveJSON(history, to: historyFile)

        guard !AppSettings.shared.dndNotices else { return }

        if activeNotice == nil {
            present(notice)
        } else {
            queue.append(notice)
        }
    }

    public func dismissActive() {
        dismissTask?.cancel()
        activeNotice = nil
        if !queue.isEmpty {
            let next = queue.removeFirst()
            present(next)
        }
    }

    public func clearHistory() {
        history.removeAll()
        AppPaths.saveJSON(history, to: historyFile)
    }

    private func present(_ notice: NotchNotice) {
        activeNotice = notice
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            while !Task.isCancelled && self.isHovered {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            if !Task.isCancelled {
                self.dismissActive()
            }
        }
    }
}
