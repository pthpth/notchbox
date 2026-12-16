import SwiftUI

public struct TransfersView: View {
    @ObservedObject private var monitor = TransfersMonitor.shared
    @State private var showLimitsDetail = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            topBar

            if monitor.activeTransfers.isEmpty && monitor.recentCompleted.isEmpty {
                NBEmpty(
                    icon: "arrow.down.circle",
                    title: "No active transfers",
                    subtitle: "Browser downloads in ~/Downloads, File Tools jobs, and CLI progress appear here."
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if !monitor.activeTransfers.isEmpty {
                            NBLabel("Active", trailing: "\(monitor.activeTransfers.count)")
                            ForEach(monitor.activeTransfers) { transfer in
                                activeCard(transfer)
                            }
                        }

                        if !monitor.recentCompleted.isEmpty {
                            NBLabel("Recently completed", trailing: "\(monitor.recentCompleted.count)")
                                .padding(.top, monitor.activeTransfers.isEmpty ? 0 : 4)
                            ForEach(monitor.recentCompleted) { transfer in
                                completedRow(transfer)
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            limitsFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            monitor.start()
            monitor.refreshNow()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                NBStatusDot(monitor.activeTransfers.isEmpty ? NB.text3 : NB.green)
                Text(monitor.activeTransfers.isEmpty ? "Idle" : "\(monitor.activeTransfers.count) active")
                    .font(NB.font(11.5, .medium))
                    .foregroundStyle(monitor.activeTransfers.isEmpty ? NB.text2 : NB.text)
                    .monospacedDigit()
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(NB.surface))
            .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Text("Notch pill")
                    .font(NB.font(10.5))
                    .foregroundStyle(NB.text3)
                NBToggle(isOn: $monitor.showLiveNotchPill)
            }

            NBButton("Reveal Downloads", icon: "folder", kind: .secondary) {
                monitor.revealDownloadsFolder()
            }

            if !monitor.recentCompleted.isEmpty {
                NBButton("Clear", kind: .ghost) {
                    monitor.clearCompleted()
                }
            }

            NBIconButton(icon: "arrow.clockwise", size: 22, help: "Refresh transfers") {
                monitor.refreshNow()
            }
        }
    }

    // MARK: - Active Transfer Card

    private func activeCard(_ transfer: TrackedTransfer) -> some View {
        NBSurface(padding: 9, radius: NB.smallRadius, hoverable: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: symbol(for: transfer.source))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NB.green)

                    Text(transfer.name)
                        .font(NB.font(12, .medium))
                        .foregroundStyle(NB.text)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    sourceBadge(transfer.sourceLabel)

                    Spacer(minLength: 4)

                    trailingMetric(for: transfer)

                    if transfer.fileURL != nil {
                        NBIconButton(icon: "folder", size: 20, help: "Reveal in Finder") {
                            monitor.revealInFinder(transfer)
                        }
                    }
                }

                if let progress = transfer.progress {
                    NBProgress(value: progress, tint: NB.green, height: 3)
                    HStack(spacing: 8) {
                        if let received = transfer.bytesReceived, let total = transfer.totalBytes {
                            Text("\(TransfersMonitor.formatBytes(received)) / \(TransfersMonitor.formatBytes(total))")
                                .font(NB.mono(10, .regular))
                                .foregroundStyle(NB.text2)
                        } else if transfer.source == .cliProgress {
                            Text("Reported via notchbox progress CLI")
                                .font(NB.font(10))
                                .foregroundStyle(NB.text3)
                        }
                        Spacer(minLength: 0)
                        if let bps = transfer.bytesPerSecond, bps > 0 {
                            Text(TransfersMonitor.formatSpeed(bps))
                                .font(NB.mono(10, .medium))
                                .foregroundStyle(NB.green)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        if let received = transfer.bytesReceived {
                            Text("\(TransfersMonitor.formatBytes(received)) received")
                                .font(NB.mono(10, .regular))
                                .foregroundStyle(NB.text2)
                        }
                        if let bps = transfer.bytesPerSecond, bps > 0 {
                            Text("·  \(TransfersMonitor.formatSpeed(bps))")
                                .font(NB.mono(10, .medium))
                                .foregroundStyle(NB.green)
                        }
                        Spacer(minLength: 0)
                        Text(transfer.source == .browserDownload ? "Total size unknown" : "In progress")
                            .font(NB.font(10))
                            .foregroundStyle(NB.text3)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func trailingMetric(for transfer: TrackedTransfer) -> some View {
        if let progress = transfer.progress {
            Text("\(Int((progress * 100).rounded()))%")
                .font(NB.mono(11, .semibold))
                .foregroundStyle(NB.text)
                .monospacedDigit()
        } else if let bps = transfer.bytesPerSecond, bps > 0 {
            Text(TransfersMonitor.formatSpeed(bps))
                .font(NB.mono(10.5, .medium))
                .foregroundStyle(NB.green)
                .monospacedDigit()
        } else if let received = transfer.bytesReceived {
            Text(TransfersMonitor.formatBytes(received))
                .font(NB.mono(10.5, .medium))
                .foregroundStyle(NB.text2)
                .monospacedDigit()
        } else {
            Text("ACTIVE")
                .font(NB.mono(9.5, .semibold))
                .foregroundStyle(NB.text3)
        }
    }

    // MARK: - Completed Row

    private func completedRow(_ transfer: TrackedTransfer) -> some View {
        Button {
            monitor.revealInFinder(transfer)
        } label: {
            NBRow(verticalPadding: 5) { hovering in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(NB.green.opacity(0.85))

                    Text(transfer.name)
                        .font(NB.font(11.5))
                        .foregroundStyle(NB.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    sourceBadge(transfer.sourceLabel)

                    Spacer(minLength: 4)

                    if hovering {
                        Text("Reveal in Finder")
                            .font(NB.font(10, .medium))
                            .foregroundStyle(NB.text)
                    } else {
                        if let bytes = transfer.bytesReceived {
                            Text(TransfersMonitor.formatBytes(bytes))
                                .font(NB.mono(10, .regular))
                                .foregroundStyle(NB.text3)
                        }
                        Text(NBFormat.relative(transfer.updatedAt))
                            .font(NB.font(10))
                            .foregroundStyle(NB.text3)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tracked Sources & Limitations Footer

    private var limitsFooter: some View {
        NBSurface(padding: 8, radius: NB.smallRadius) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NB.text3)
                    Text("Tracked sources & limits")
                        .font(NB.font(10.5, .semibold))
                        .foregroundStyle(NB.text2)
                    Text("·  ~/Downloads (.crdownload, .download, .part, .aria2) · File Tools · CLI")
                        .font(NB.font(10))
                        .foregroundStyle(NB.text3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(NB.snappy) { showLimitsDetail.toggle() }
                    } label: {
                        Text(showLimitsDetail ? "Hide" : "Details")
                            .font(NB.font(10, .medium))
                            .foregroundStyle(NB.text2)
                    }
                    .buttonStyle(.plain)
                }

                if showLimitsDetail {
                    Text(TransfersMonitor.trackedSourcesSummary)
                        .font(NB.font(10))
                        .foregroundStyle(NB.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(TransfersMonitor.limitationsSummary)
                        .font(NB.font(10))
                        .foregroundStyle(NB.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Helpers

    private func sourceBadge(_ label: String) -> some View {
        Text(label)
            .font(NB.font(9.5, .medium))
            .foregroundStyle(NB.text3)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
            .fixedSize()
    }

    private func symbol(for source: TransferSource) -> String {
        switch source {
        case .browserDownload: return "arrow.down.circle.fill"
        case .cliProgress: return "terminal"
        case .fileTools: return "doc.badge.gearshape"
        }
    }
}
