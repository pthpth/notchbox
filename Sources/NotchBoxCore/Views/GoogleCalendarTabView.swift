import AppKit
import SwiftUI

public struct GoogleCalendarTabView: View {
    @ObservedObject var store = GoogleCalendarStore.shared
    @State private var clientIDInput = ""
    @State private var clientSecretInput = ""

    public init() {}

    public var body: some View {
        Group {
            if store.isConnected {
                connectedView
            } else {
                disconnectedView
            }
        }
        .onAppear {
            if clientIDInput.isEmpty && !store.clientID.isEmpty {
                clientIDInput = store.clientID
            }
        }
    }

    // MARK: - Disconnected Setup View

    private var disconnectedView: some View {
        VStack(spacing: 10) {
            NBSurface(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    // Header
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                            Image(systemName: "calendar")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(NB.text)
                        }
                        .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Connect Google Calendar")
                                    .font(NB.font(13, .semibold))
                                    .foregroundStyle(NB.text)
                                scopeBadge("calendar.events.readonly")
                            }
                            Text("Read-only upcoming events · OAuth 2.0 PKCE, session-only in memory")
                                .font(NB.font(10.5))
                                .foregroundStyle(NB.text3)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)

                        NBButton("Cloud Console", icon: "arrow.up.right", kind: .secondary) {
                            if let url = URL(string: "https://console.cloud.google.com/apis/credentials") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }

                    // 3-step setup guide
                    HStack(spacing: 8) {
                        setupStep(number: "1", title: "Google Cloud Project", detail: "Create or select a project")
                        setupStep(number: "2", title: "Enable Calendar API", detail: "APIs & Services → Library")
                        setupStep(number: "3", title: "Desktop OAuth Client", detail: "Credentials → Desktop app")
                    }

                    // Credentials input
                    HStack(spacing: 8) {
                        NBTextField(
                            "OAuth Client ID (…apps.googleusercontent.com)",
                            text: $clientIDInput,
                            icon: "person.badge.key",
                            monospaced: true
                        ) {
                            connectNow()
                        }
                        NBSecureField(
                            "Client Secret (optional)",
                            text: $clientSecretInput,
                            icon: "key"
                        ) {
                            connectNow()
                        }
                        .frame(maxWidth: 215)
                    }

                    // Actions & status
                    HStack(spacing: 8) {
                        NBButton(
                            store.isConnecting ? "Waiting for browser…" : "Connect Google Calendar",
                            icon: store.isConnecting ? nil : "arrow.right",
                            kind: .primary
                        ) {
                            connectNow()
                        }
                        .disabled(store.isConnecting || clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if store.isConnecting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(NB.text2)
                            NBButton("Cancel", kind: .ghost) {
                                store.cancelConnect()
                            }
                        }

                        if let err = store.lastError {
                            Text(err)
                                .font(NB.font(10.5))
                                .foregroundStyle(NB.red)
                                .lineLimit(2)
                        } else if !store.isConnecting {
                            Text("Uses a local loopback callback; never modifies your calendar.")
                                .font(NB.font(10.5))
                                .foregroundStyle(NB.text3)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                }
            }

            HStack(spacing: 16) {
                featureHint(icon: "video", text: "1-click Meet, Zoom & Teams join")
                featureHint(icon: "clock", text: "Live notch countdown 15m before")
                featureHint(icon: "lock.shield", text: "Read-only scope")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 0)
        }
    }

    private func setupStep(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(number)
                .font(NB.mono(9.5, .semibold))
                .foregroundStyle(NB.text2)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(NB.font(10.5, .medium))
                    .foregroundStyle(NB.text)
                    .lineLimit(1)
                Text(detail)
                    .font(NB.font(9.5))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(NB.hairline, lineWidth: 0.5)
        )
    }

    private func scopeBadge(_ label: String) -> some View {
        Text(label)
            .font(NB.mono(9.5, .medium))
            .foregroundStyle(NB.text2)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
            .lineLimit(1)
    }

    private func featureHint(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(NB.text3)
            Text(text)
                .font(NB.font(10.5))
                .foregroundStyle(NB.text3)
                .lineLimit(1)
        }
    }

    private func connectNow() {
        guard !store.isConnecting else { return }
        let id = clientIDInput
        let secret = clientSecretInput
        Task {
            await store.saveCredentialsAndConnect(clientID: id, clientSecret: secret.isEmpty ? nil : secret)
            if store.isConnected {
                clientSecretInput = ""
            }
        }
    }

    // MARK: - Connected View

    private var connectedView: some View {
        VStack(alignment: .leading, spacing: 8) {
            topBar

            if let err = store.lastError, !store.events.isEmpty {
                errorBanner(err)
            }

            Group {
                if store.events.isEmpty {
                    if store.isLoading {
                        loadingBody
                    } else if let err = store.lastError {
                        errorBody(err)
                    } else {
                        NBEmpty(
                            icon: "calendar",
                            title: "No upcoming meetings",
                            subtitle: "Your primary Google Calendar has no upcoming events."
                        )
                    }
                } else {
                    eventsList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            NBStatusDot(store.lastError == nil ? NB.green : NB.amber)

            Text("Google Calendar")
                .font(NB.font(12, .medium))
                .foregroundStyle(NB.text)
                .lineLimit(1)

            scopeBadge("Read-only")

            Spacer(minLength: 6)

            if store.isLoading {
                ProgressView()
                    .controlSize(.mini)
                    .tint(NB.text2)
            } else if let synced = store.lastSync {
                Text(relativeSyncTime(synced))
                    .font(NB.font(10))
                    .foregroundStyle(NB.text3)
            }

            NBIconButton(icon: "arrow.clockwise", help: "Refresh calendar") {
                Task { await store.refresh() }
            }

            NBIconButton(
                icon: store.nextMeetingLivePill ? "bell" : "bell.slash",
                help: store.nextMeetingLivePill ? "Next-meeting notch pill on (click to mute)" : "Next-meeting notch pill muted (click to enable)"
            ) {
                store.nextMeetingLivePill.toggle()
            }

            NBButton("Calendar", icon: "arrow.up.right", kind: .ghost) {
                store.openCalendarWeb()
            }

            NBIconButton(icon: "rectangle.portrait.and.arrow.right", help: "Disconnect Google Calendar") {
                store.disconnect()
            }
        }
    }

    private var loadingBody: some View {
        VStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(NB.text2)
            Text("Loading upcoming meetings…")
                .font(NB.font(12, .medium))
                .foregroundStyle(NB.text2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBody(_ message: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(NB.amber)
            Text("Couldn't load Google Calendar")
                .font(NB.font(12.5, .medium))
                .foregroundStyle(NB.text)
            Text(message)
                .font(NB.font(11))
                .foregroundStyle(NB.text3)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 28)
            NBButton("Retry", icon: "arrow.clockwise", kind: .secondary) {
                Task { await store.refresh() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(NB.amber)
            Text(message)
                .font(NB.font(10.5))
                .foregroundStyle(NB.text2)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(NB.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NB.amber.opacity(0.3), lineWidth: 0.5))
    }

    private var eventsList: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let sections = groupedSections(store.events, now: context.date)
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            NBLabel(section.title, trailing: "\(section.events.count)")
                                .padding(.horizontal, 2)

                            ForEach(section.events) { event in
                                GoogleCalendarEventCard(
                                    event: event,
                                    now: context.date,
                                    onOpen: { store.openEvent(event) },
                                    onJoin: { store.joinMeeting(event) }
                                )
                            }
                        }
                    }
                }
                .padding(.trailing, 2)
                .padding(.bottom, 10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .mask(
                VStack(spacing: 0) {
                    Color.white
                    LinearGradient(
                        colors: [Color.white, Color.white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: store.events.count > 3 ? 14 : 0)
                }
            )
        }
    }

    private struct DaySection: Identifiable {
        let id: Date
        let title: String
        let events: [GoogleCalendarEvent]
    }

    private func groupedSections(_ events: [GoogleCalendarEvent], now: Date) -> [DaySection] {
        let cal = Calendar.current
        var grouped: [Date: [GoogleCalendarEvent]] = [:]
        var orderedDays: [Date] = []

        for event in events {
            let dayStart = cal.startOfDay(for: event.startDate)
            if grouped[dayStart] == nil {
                orderedDays.append(dayStart)
            }
            grouped[dayStart, default: []].append(event)
        }

        return orderedDays.map { day in
            let title: String
            if cal.isDate(day, inSameDayAs: now) {
                title = "Today"
            } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)),
                      cal.isDate(day, inSameDayAs: tomorrow) {
                title = "Tomorrow"
            } else {
                title = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            }
            return DaySection(id: day, title: title, events: grouped[day] ?? [])
        }
    }

    private func relativeSyncTime(_ date: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 10 { return "just now" }
        if secs < 60 { return "\(secs)s ago" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m ago" }
        return "\(mins / 60)h ago"
    }
}

// MARK: - Event Card

private struct GoogleCalendarEventCard: View {
    let event: GoogleCalendarEvent
    let now: Date
    let onOpen: () -> Void
    let onJoin: () -> Void

    @State private var hovering = false

    private var isNow: Bool { event.isHappeningNow(at: now) }
    private var isImminent: Bool { event.startsWithin(15 * 60, of: now) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // Vertical accent indicator
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentColor)
                .frame(width: 3, height: 32)

            // Time column
            VStack(alignment: .leading, spacing: 2) {
                if event.isAllDay {
                    Text("All day")
                        .font(NB.mono(10.5, .medium))
                        .foregroundStyle(NB.text2)
                } else {
                    Text(event.startDate.formatted(date: .omitted, time: .shortened))
                        .font(NB.mono(11, .medium))
                        .foregroundStyle(NB.text)
                    Text(event.endDate.formatted(date: .omitted, time: .shortened))
                        .font(NB.mono(9.5, .regular))
                        .foregroundStyle(NB.text3)
                }
            }
            .frame(width: 62, alignment: .leading)

            // Event details
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(NB.font(12, .medium))
                    .foregroundStyle(NB.text)
                    .lineLimit(1)

                if let meta = metadataLine {
                    Text(meta)
                        .font(NB.font(10.5))
                        .foregroundStyle(NB.text3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // Live countdown pill
            if let countdown = event.countdownLabel(from: now) {
                countdownPill(countdown)
            }

            // 1-click Join button
            if event.joinURL != nil {
                NBButton(event.meetingProviderName, icon: "video.fill", kind: isNow || isImminent ? .primary : .secondary) {
                    onJoin()
                }
            } else if hovering {
                NBIconButton(icon: "arrow.up.right", size: 24, help: "Open in Google Calendar") {
                    onOpen()
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(hovering ? NB.surfaceHover : NB.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }

    private var accentColor: Color {
        if isNow { return NB.green }
        if isImminent { return NB.amber }
        return Color.white.opacity(0.20)
    }

    private var borderColor: Color {
        if isNow { return NB.green.opacity(0.32) }
        if isImminent { return NB.amber.opacity(0.28) }
        return hovering ? Color.white.opacity(0.14) : NB.hairline
    }

    private var metadataLine: String? {
        var parts: [String] = []
        if let loc = event.location, !loc.isEmpty {
            // Avoid cluttering the subtitle with raw meeting URLs when a Join button is already shown
            let lower = loc.lowercased()
            if !(event.joinURL != nil && (lower.hasPrefix("http://") || lower.hasPrefix("https://"))) {
                parts.append(loc)
            }
        }
        if let org = event.organizerName, !org.isEmpty {
            parts.append(org)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func countdownPill(_ text: String) -> some View {
        let fg: Color = isNow ? NB.green : (isImminent ? NB.amber : NB.text2)
        let bg: Color = isNow ? NB.green.opacity(0.14) : (isImminent ? NB.amber.opacity(0.14) : Color.white.opacity(0.06))
        let stroke: Color = isNow ? NB.green.opacity(0.35) : (isImminent ? NB.amber.opacity(0.32) : NB.hairline)

        return Text(text)
            .font(NB.mono(10, .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(bg))
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.5))
            .fixedSize()
    }
}
