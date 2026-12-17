import AppKit
import Foundation

// MARK: - Models

public enum TransferSource: String, Codable, Sendable {
    case browserDownload
    case cliProgress
    case fileTools
}

public struct TrackedTransfer: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var source: TransferSource
    public var sourceLabel: String
    public var bytesReceived: Int64?
    public var totalBytes: Int64?
    public var progress: Double?
    public var bytesPerSecond: Double?
    public var isCompleted: Bool
    public var fileURL: URL?
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        source: TransferSource,
        sourceLabel: String,
        bytesReceived: Int64? = nil,
        totalBytes: Int64? = nil,
        progress: Double? = nil,
        bytesPerSecond: Double? = nil,
        isCompleted: Bool = false,
        fileURL: URL? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.sourceLabel = sourceLabel
        self.bytesReceived = bytesReceived
        self.totalBytes = totalBytes
        self.progress = progress
        self.bytesPerSecond = bytesPerSecond
        self.isCompleted = isCompleted
        self.fileURL = fileURL
        self.updatedAt = updatedAt
    }
}

public struct TransferSample: Equatable, Sendable {
    public let bytes: Int64
    public let timestamp: Date
    public let name: String
    public let sourceLabel: String

    public init(
        bytes: Int64,
        timestamp: Date,
        name: String = "",
        sourceLabel: String = ""
    ) {
        self.bytes = bytes
        self.timestamp = timestamp
        self.name = name
        self.sourceLabel = sourceLabel
    }
}

// MARK: - Pure Testable Scanner

public enum TransfersScanner {
    private struct PartialSpec {
        let suffix: String
        let sourceLabel: String
        let isSafariBundle: Bool
        let isAria2Control: Bool
    }

    private static let supportedPartials: [PartialSpec] = [
        PartialSpec(suffix: ".crdownload", sourceLabel: "Chrome / Chromium", isSafariBundle: false, isAria2Control: false),
        PartialSpec(suffix: ".download", sourceLabel: "Safari", isSafariBundle: true, isAria2Control: false),
        PartialSpec(suffix: ".part", sourceLabel: "Firefox", isSafariBundle: false, isAria2Control: false),
        PartialSpec(suffix: ".aria2", sourceLabel: "aria2", isSafariBundle: false, isAria2Control: true)
    ]

    public static func scanDirectory(
        _ url: URL,
        previousSamples: [String: TransferSample] = [:],
        now: Date = Date(),
        maxStaleAge: TimeInterval = 300
    ) -> (active: [TrackedTransfer], samples: [String: TransferSample]) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], [:])
        }

        var active: [TrackedTransfer] = []
        var nextSamples: [String: TransferSample] = [:]

        for entryURL in entries {
            let fileName = entryURL.lastPathComponent
            let lowered = fileName.lowercased()

            guard let spec = supportedPartials.first(where: { lowered.hasSuffix($0.suffix) }) else {
                continue
            }

            // Skip abandoned/orphaned partial files that haven't been modified recently.
            // For Safari `.download` directory bundles, inspect inner files too since macOS updates
            // the payload file's mtime while the outer bundle directory mtime can remain unchanged.
            if maxStaleAge > 0,
               let modDate = latestModificationDate(at: entryURL, isBundle: spec.isSafariBundle, fileManager: fm),
               now.timeIntervalSince(modDate) > maxStaleAge {
                continue
            }

            let cleanName = stripSuffix(fileName, suffix: spec.suffix)
            guard !cleanName.isEmpty else { continue }

            let standardizedPath = entryURL.standardizedFileURL.path
            let transferID = "download:\(standardizedPath)"

            let bytesReceived: Int64
            var totalBytes: Int64?
            var progress: Double?

            if spec.isSafariBundle {
                let safariInfo = inspectSafariBundle(at: entryURL, fileManager: fm)
                bytesReceived = safariInfo.bytesReceived
                totalBytes = safariInfo.totalBytes
                progress = safariInfo.progress
            } else if spec.isAria2Control {
                // aria2c writes the growing payload to the sibling file without `.aria2`.
                // Fall back to the `.aria2` file itself if no sibling exists.
                let siblingURL = url.appendingPathComponent(cleanName)
                if fm.fileExists(atPath: siblingURL.path), let siblingSize = regularFileSize(at: siblingURL) {
                    bytesReceived = siblingSize
                } else {
                    bytesReceived = regularFileSize(at: entryURL) ?? 0
                }
            } else {
                let isDir = (try? entryURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    bytesReceived = sumDirectoryBytes(at: entryURL, excludingFileName: nil, fileManager: fm)
                } else {
                    bytesReceived = regularFileSize(at: entryURL) ?? 0
                }
            }

            var bytesPerSecond: Double?
            if let prev = previousSamples[transferID] {
                let dt = now.timeIntervalSince(prev.timestamp)
                let delta = bytesReceived - prev.bytes
                if dt > 0.05 && delta > 0 {
                    bytesPerSecond = Double(delta) / dt
                }
            }

            nextSamples[transferID] = TransferSample(
                bytes: bytesReceived,
                timestamp: now,
                name: cleanName,
                sourceLabel: spec.sourceLabel
            )

            active.append(
                TrackedTransfer(
                    id: transferID,
                    name: cleanName,
                    source: .browserDownload,
                    sourceLabel: spec.sourceLabel,
                    bytesReceived: bytesReceived,
                    totalBytes: totalBytes,
                    progress: progress,
                    bytesPerSecond: bytesPerSecond,
                    isCompleted: false,
                    fileURL: entryURL,
                    updatedAt: now
                )
            )
        }

        active.sort { lhs, rhs in
            lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return (active, nextSamples)
    }

    private static func latestModificationDate(at url: URL, isBundle: Bool, fileManager: FileManager) -> Date? {
        var latest = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if isBundle,
           let enumerator = fileManager.enumerator(
               at: url,
               includingPropertiesForKeys: [.contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let childURL as URL in enumerator {
                if let childDate = (try? childURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
                    if let cur = latest {
                        if childDate > cur { latest = childDate }
                    } else {
                        latest = childDate
                    }
                }
            }
        }
        return latest
    }

    private static func stripSuffix(_ name: String, suffix: String) -> String {
        guard name.count > suffix.count else { return name }
        let idx = name.index(name.endIndex, offsetBy: -suffix.count)
        return String(name[..<idx])
    }

    private static func regularFileSize(at url: URL) -> Int64? {
        if let vals = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = vals.fileSize {
            return Int64(max(0, size))
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let num = attrs[.size] as? NSNumber {
            return max(0, num.int64Value)
        }
        return nil
    }

    private static func sumDirectoryBytes(at url: URL, excludingFileName: String?, fileManager: FileManager) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let childURL as URL in enumerator {
            if let excludingFileName, childURL.lastPathComponent == excludingFileName {
                continue
            }
            guard let vals = try? childURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let size = vals.fileSize else {
                continue
            }
            total += Int64(max(0, size))
        }
        return total
    }

    private static func inspectSafariBundle(
        at bundleURL: URL,
        fileManager: FileManager
    ) -> (bytesReceived: Int64, totalBytes: Int64?, progress: Double?) {
        let isDir = (try? bundleURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        guard isDir else {
            return (regularFileSize(at: bundleURL) ?? 0, nil, nil)
        }

        let payloadBytes = sumDirectoryBytes(at: bundleURL, excludingFileName: "Info.plist", fileManager: fileManager)
        let infoPlistURL = bundleURL.appendingPathComponent("Info.plist")

        var plistBytesSoFar: Int64?
        var plistTotalToLoad: Int64?

        if let data = try? Data(contentsOf: infoPlistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            if let num = plist["DownloadEntryProgressBytesSoFar"] as? NSNumber {
                plistBytesSoFar = max(0, num.int64Value)
            }
            if let num = plist["DownloadEntryProgressTotalToLoad"] as? NSNumber {
                let total = num.int64Value
                if total > 0 {
                    plistTotalToLoad = total
                }
            }
        }

        let effectiveBytes: Int64
        if let soFar = plistBytesSoFar {
            effectiveBytes = max(soFar, payloadBytes)
        } else {
            effectiveBytes = payloadBytes
        }

        if let total = plistTotalToLoad, total > 0 {
            let fraction = min(1.0, max(0.0, Double(effectiveBytes) / Double(total)))
            return (effectiveBytes, total, fraction)
        }

        return (effectiveBytes, nil, nil)
    }
}

// MARK: - Live Monitor

@MainActor
public final class TransfersMonitor: ObservableObject {
    public static let shared = TransfersMonitor()

    nonisolated public static let liveActivityID = "notchbox.transfer"
    private static let livePillDefaultsKey = "notchbox.transfers.livePill"
    private static let maxRecentCompleted = 8

    nonisolated public static let trackedSourcesSummary =
        "Tracks partial downloads in ~/Downloads (.crdownload for Chrome/Arc/Brave/Edge, .download Safari bundles, .part for Firefox, .aria2 for aria2c), active NotchBox File Tools jobs, and CLI progress reported via notchbox progress <id> <0-100> [label]."

    nonisolated public static let limitationsSummary =
        "Total % is shown only when Safari .download Info.plist metadata or the notchbox progress CLI reports a total. Other browsers only expose partial file size on disk, so NotchBox shows bytes received and live speed without guessing percentages. Private browser internals and arbitrary app sockets are not inspected."

    @Published public var activeTransfers: [TrackedTransfer] = []
    @Published public var recentCompleted: [TrackedTransfer] = []
    @Published public var showLiveNotchPill: Bool {
        didSet {
            UserDefaults.standard.set(showLiveNotchPill, forKey: Self.livePillDefaultsKey)
            syncLiveActivity()
        }
    }

    public let downloadsURL: URL

    private var previousSamples: [String: TransferSample] = [:]
    private var pollTask: Task<Void, Never>?

    public init(downloadsURL: URL? = nil) {
        if UserDefaults.standard.object(forKey: Self.livePillDefaultsKey) == nil {
            self.showLiveNotchPill = true
        } else {
            self.showLiveNotchPill = UserDefaults.standard.bool(forKey: Self.livePillDefaultsKey)
        }

        self.downloadsURL = downloadsURL
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
    }

    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                self.refreshNow()
                let intervalNs: UInt64 = self.activeTransfers.isEmpty ? 3_000_000_000 : 1_500_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refreshNow() {
        let now = Date()
        let result = TransfersScanner.scanDirectory(downloadsURL, previousSamples: previousSamples, now: now)

        detectCompletedDownloads(previous: previousSamples, current: result.samples, now: now)
        previousSamples = result.samples

        var combined = result.active
        combined.append(contentsOf: reflectedCLIProgressTransfers())
        combined.append(contentsOf: reflectedFileToolsTransfers())

        activeTransfers = combined
        syncLiveActivity()
    }

    public func revealInFinder(_ transfer: TrackedTransfer) {
        if let url = transfer.fileURL, FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            revealDownloadsFolder()
        }
    }

    public func revealDownloadsFolder() {
        NSWorkspace.shared.open(downloadsURL)
    }

    public func clearCompleted() {
        recentCompleted.removeAll()
    }

    // MARK: - Formatting Helpers

    nonisolated public static func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(Int64(0), bytes)
        let kb: Double = 1024
        let mb: Double = kb * 1024
        let gb: Double = mb * 1024

        let value = Double(clamped)
        if value < kb {
            return "\(clamped) B"
        } else if value < mb {
            return String(format: "%.1f KB", value / kb)
        } else if value < gb {
            return String(format: "%.1f MB", value / mb)
        } else {
            return String(format: "%.2f GB", value / gb)
        }
    }

    nonisolated public static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let clamped = max(0, bytesPerSecond)
        return "\(formatBytes(Int64(clamped.rounded())))/s"
    }

    // MARK: - Internal Reflection & Completion Detection

    private func detectCompletedDownloads(
        previous: [String: TransferSample],
        current: [String: TransferSample],
        now: Date
    ) {
        let fm = FileManager.default
        for (id, prevSample) in previous where current[id] == nil {
            guard !prevSample.name.isEmpty else { continue }
            let finalURL = downloadsURL.appendingPathComponent(prevSample.name)
            guard fm.fileExists(atPath: finalURL.path) else { continue }

            let finalSize: Int64?
            if let vals = try? finalURL.resourceValues(forKeys: [.fileSizeKey]), let size = vals.fileSize {
                finalSize = Int64(max(0, size))
            } else {
                finalSize = prevSample.bytes
            }

            let completed = TrackedTransfer(
                id: "completed:\(finalURL.standardizedFileURL.path)",
                name: prevSample.name,
                source: .browserDownload,
                sourceLabel: prevSample.sourceLabel.isEmpty ? "Download" : prevSample.sourceLabel,
                bytesReceived: finalSize,
                totalBytes: finalSize,
                progress: 1.0,
                bytesPerSecond: nil,
                isCompleted: true,
                fileURL: finalURL,
                updatedAt: now
            )

            recentCompleted.removeAll { $0.fileURL == finalURL || $0.id == completed.id }
            recentCompleted.insert(completed, at: 0)
            if recentCompleted.count > Self.maxRecentCompleted {
                recentCompleted = Array(recentCompleted.prefix(Self.maxRecentCompleted))
            }
        }
    }

    private func reflectedCLIProgressTransfers() -> [TrackedTransfer] {
        LiveActivityCenter.shared.rankedItems.compactMap { item in
            guard item.id.hasPrefix("api.") else { return nil }
            let progressValue: Double?
            if case let .progress(p) = item.trailing {
                progressValue = min(1.0, max(0.0, p))
            } else {
                progressValue = nil
            }
            return TrackedTransfer(
                id: item.id,
                name: item.label,
                source: .cliProgress,
                sourceLabel: "CLI / API",
                bytesReceived: nil,
                totalBytes: nil,
                progress: progressValue,
                bytesPerSecond: nil,
                isCompleted: false,
                fileURL: nil,
                updatedAt: item.updatedAt
            )
        }
    }

    private func reflectedFileToolsTransfers() -> [TrackedTransfer] {
        let activityJobs = LiveActivityCenter.shared.rankedItems.compactMap { item -> TrackedTransfer? in
            guard item.id.hasPrefix("filejob.") else { return nil }
            // FileToolsStore does not report exact byte percentages, so keep progress nil honestly.
            return TrackedTransfer(
                id: item.id,
                name: item.label,
                source: .fileTools,
                sourceLabel: "File Tools",
                bytesReceived: nil,
                totalBytes: nil,
                progress: nil,
                bytesPerSecond: nil,
                isCompleted: false,
                fileURL: nil,
                updatedAt: item.updatedAt
            )
        }

        if !activityJobs.isEmpty {
            return activityJobs
        }

        if FileToolsStore.shared.isRunning {
            return [
                TrackedTransfer(
                    id: "filetools.active",
                    name: "File Tools job",
                    source: .fileTools,
                    sourceLabel: "File Tools",
                    bytesReceived: nil,
                    totalBytes: nil,
                    progress: nil,
                    bytesPerSecond: nil,
                    isCompleted: false,
                    fileURL: nil,
                    updatedAt: Date()
                )
            ]
        }

        return []
    }

    private func syncLiveActivity() {
        guard showLiveNotchPill else {
            LiveActivityCenter.shared.remove(id: Self.liveActivityID)
            return
        }

        let browserDownloads = activeTransfers.filter { $0.source == .browserDownload }
        guard let primary = browserDownloads.first else {
            LiveActivityCenter.shared.remove(id: Self.liveActivityID)
            return
        }

        let label = browserDownloads.count == 1 ? primary.name : "\(browserDownloads.count) downloads"
        let trailing: LiveActivityItem.Trailing
        if let p = primary.progress {
            trailing = .progress(p)
        } else if let bps = primary.bytesPerSecond, bps > 0 {
            trailing = .text(Self.formatSpeed(bps))
        } else if let bytes = primary.bytesReceived {
            trailing = .text(Self.formatBytes(bytes))
        } else {
            trailing = .badge("DL")
        }

        LiveActivityCenter.shared.upsert(
            LiveActivityItem(
                id: Self.liveActivityID,
                label: label,
                symbolName: "arrow.down.circle.fill",
                trailing: trailing,
                targetTab: .stats,
                priority: 72,
                updatedAt: primary.updatedAt
            )
        )
    }
}
