import AppKit
import SwiftUI

public struct MailTabView: View {
    @ObservedObject var store = GmailStore.shared
    @State private var email = ""
    @State private var appPassword = ""

    public init() {}

    public var body: some View {
        if store.isConnected {
            inboxView
        } else {
            connectView
        }
    }

    // MARK: - Connect

    private var connectView: some View {
        VStack(spacing: 12) {
            NBSurface(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                            Image(systemName: "envelope")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(NB.text)
                        }
                        .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Connect Gmail")
                                .font(NB.font(13.5, .semibold))
                                .foregroundStyle(NB.text)
                            Text("IMAP with a Google App Password · session-only in memory (never written to disk)")
                                .font(NB.font(11))
                                .foregroundStyle(NB.text3)
                        }
                        Spacer()
                        NBButton("Get App Password", icon: "arrow.up.right", kind: .secondary) {
                            if let url = URL(string: "https://myaccount.google.com/apppasswords") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        NBTextField("you@gmail.com", text: $email, icon: "at") {
                            connectNow()
                        }
                        NBSecureField("16-letter app password", text: $appPassword, icon: "key") {
                            connectNow()
                        }
                    }

                    HStack(spacing: 10) {
                        NBButton(
                            store.isConnecting ? "Connecting…" : "Connect",
                            icon: store.isConnecting ? nil : "arrow.right",
                            kind: .primary
                        ) {
                            connectNow()
                        }
                        .disabled(store.isConnecting || email.trimmingCharacters(in: .whitespaces).isEmpty || appPassword.trimmingCharacters(in: .whitespaces).isEmpty)

                        if store.isConnecting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(NB.text2)
                        }

                        if let err = store.lastError {
                            Text(err)
                                .font(NB.font(11))
                                .foregroundStyle(NB.red)
                                .lineLimit(2)
                        } else {
                            Text("Needs 2-Step Verification enabled on your Google account.")
                                .font(NB.font(10.5))
                                .foregroundStyle(NB.text3)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }

            HStack(spacing: 16) {
                featureHint(icon: "bell", text: "Notch alerts on new mail")
                featureHint(icon: "magnifyingglass", text: "Search Inbox & All Mail")
                featureHint(icon: "envelope.open", text: "Mark read & archive")
                Spacer()
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 0)
        }
    }

    private func featureHint(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(NB.text3)
            Text(text)
                .font(NB.font(10.5))
                .foregroundStyle(NB.text3)
        }
    }

    private func connectNow() {
        guard !store.isConnecting else { return }
        let e = email
        let p = appPassword
        Task {
            await store.connect(email: e, appPassword: p)
            if store.isConnected {
                appPassword = ""
            }
        }
    }

    // MARK: - Inbox & Search

    private var inboxView: some View {
        VStack(alignment: .leading, spacing: 8) {
            topBar
            searchBar

            if let err = store.lastError, !store.isSearchActive, !store.messages.isEmpty {
                errorBanner(err)
            }

            Group {
                if store.isSearchActive {
                    searchBody
                } else {
                    unreadBody
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            NBStatusDot(store.lastError == nil ? NB.green : NB.amber)
            Text(store.account ?? "Gmail")
                .font(NB.font(12, .medium))
                .foregroundStyle(NB.text)
                .lineLimit(1)
                .truncationMode(.middle)

            statusBadge

            Spacer(minLength: 6)

            if store.isSyncing {
                ProgressView()
                    .controlSize(.mini)
                    .tint(NB.text2)
            } else if let synced = store.lastSync {
                Text(relativeTime(synced))
                    .font(NB.font(10))
                    .foregroundStyle(NB.text3)
            }

            NBIconButton(icon: "arrow.clockwise", help: "Sync now") {
                Task { await store.sync() }
            }
            NBIconButton(
                icon: store.alertsEnabled ? "bell" : "bell.slash",
                help: store.alertsEnabled ? "New-mail alerts on (click to mute)" : "New-mail alerts muted (click to enable)"
            ) {
                store.alertsEnabled.toggle()
            }
            NBButton("Gmail", icon: "arrow.up.right", kind: .ghost) {
                store.openInbox()
            }
            NBIconButton(icon: "rectangle.portrait.and.arrow.right", help: "Disconnect Gmail") {
                store.disconnect()
            }
        }
    }

    private var statusBadge: some View {
        let label: String = {
            if store.isSearchActive {
                if store.isSearching { return "Searching \(store.searchScope.title)…" }
                if store.searchError != nil { return "Search error · \(store.searchScope.title)" }
                if store.hasSearched {
                    if store.searchTotalMatches == 0 { return "0 matches · \(store.searchScope.title)" }
                    if store.searchTotalMatches > store.searchResults.count {
                        return "\(store.searchResults.count) of \(store.searchTotalMatches) · \(store.searchScope.title)"
                    }
                    return "\(store.searchTotalMatches) \(store.searchTotalMatches == 1 ? "match" : "matches") · \(store.searchScope.title)"
                }
                return "Scope: \(store.searchScope.title)"
            }
            if store.lastSync == nil && store.lastError != nil {
                return "Not verified · Inbox"
            }
            if store.lastSync == nil && store.isSyncing {
                return "Syncing · Inbox"
            }
            return "\(store.unreadCount) unread · Inbox"
        }()

        return Text(label)
            .font(NB.mono(10, .medium))
            .foregroundStyle(NB.text2)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(NB.surface))
            .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
            .contentTransition(.numericText())
            .lineLimit(1)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            NBTextField(store.searchScope.placeholder, text: $store.searchQuery, icon: "magnifyingglass") {
                store.submitSearch()
            }
            .onChange(of: store.searchQuery) { _, _ in
                store.scheduleSearch()
            }

            NBSegmented(
                MailSearchScope.allCases.map { ($0, $0.title) },
                selection: Binding(
                    get: { store.searchScope },
                    set: { store.setSearchScope($0) }
                )
            )
            .frame(width: 132)
        }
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
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(NB.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NB.amber.opacity(0.3), lineWidth: 0.5))
    }

    // MARK: - Bodies

    @ViewBuilder
    private var unreadBody: some View {
        if store.messages.isEmpty {
            if store.isSyncing {
                loadingState(title: "Checking Inbox…", subtitle: nil, showCancel: false)
            } else if let err = store.lastError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(NB.amber)
                    Text("Unable to load Inbox")
                        .font(NB.font(12.5, .medium))
                        .foregroundStyle(NB.text)
                    Text(err)
                        .font(NB.font(11))
                        .foregroundStyle(NB.text3)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 24)
                    HStack(spacing: 8) {
                        NBButton("Retry", icon: "arrow.clockwise", kind: .secondary) {
                            Task { await store.sync() }
                        }
                        NBButton("Reconnect", icon: "key", kind: .primary) {
                            email = store.account ?? ""
                            store.disconnect()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.canShowInboxZero {
                NBEmpty(icon: "tray", title: "Inbox zero", subtitle: "No unread messages in Inbox.")
            } else {
                VStack(spacing: 8) {
                    NBEmpty(icon: "envelope", title: "Inbox not synced yet", subtitle: "Sync to check for unread messages.")
                    NBButton("Sync now", icon: "arrow.clockwise", kind: .secondary) {
                        Task { await store.sync() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            messageList(store.messages)
        }
    }

    @ViewBuilder
    private var searchBody: some View {
        if store.isSearching {
            loadingState(
                title: "Searching \(store.searchScope.title)…",
                subtitle: "Looking for \"\(store.activeSearchQuery.isEmpty ? store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) : store.activeSearchQuery)\"",
                showCancel: true
            )
        } else if let err = store.searchError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(NB.amber)
                Text("Search failed in \(store.searchScope.title)")
                    .font(NB.font(12.5, .medium))
                    .foregroundStyle(NB.text)
                Text(err)
                    .font(NB.font(11))
                    .foregroundStyle(NB.text3)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 24)
                HStack(spacing: 8) {
                    NBButton("Retry", icon: "arrow.clockwise", kind: .secondary) {
                        store.submitSearch()
                    }
                    NBButton("Clear", kind: .ghost) {
                        store.clearSearch()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.hasSearched && store.searchResults.isEmpty {
            let otherScope: MailSearchScope = store.searchScope == .allMail ? .inbox : .allMail
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(NB.text3)
                Text("No matches in \(store.searchScope.title)")
                    .font(NB.font(12.5, .medium))
                    .foregroundStyle(NB.text2)
                Text("Nothing matched \"\(store.activeSearchQuery)\".")
                    .font(NB.font(11))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    NBButton("Search \(otherScope.title)", kind: .secondary) {
                        store.setSearchScope(otherScope)
                    }
                    NBButton("Back to Inbox", kind: .ghost) {
                        store.clearSearch()
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !store.searchResults.isEmpty {
            messageList(store.searchResults)
        } else {
            loadingState(
                title: "Press Return to search \(store.searchScope.title)",
                subtitle: "Supports Gmail search like from:, subject:, has:attachment",
                showCancel: false,
                showSpinner: false
            )
        }
    }

    private func loadingState(title: String, subtitle: String?, showCancel: Bool, showSpinner: Bool = true) -> some View {
        VStack(spacing: 7) {
            if showSpinner {
                ProgressView()
                    .controlSize(.small)
                    .tint(NB.text2)
            }
            Text(title)
                .font(NB.font(12, .medium))
                .foregroundStyle(NB.text2)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(NB.font(11))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
            }
            if showCancel {
                NBButton("Cancel", kind: .ghost) {
                    store.clearSearch()
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageList(_ items: [MailMessage]) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(spacing: 6) {
                ForEach(items) { msg in
                    MailMessageCard(
                        message: msg,
                        onOpen: { store.open(msg) },
                        onMarkRead: { store.markRead(msg) },
                        onArchive: { store.archive(msg) }
                    )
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
                .frame(height: items.count > 2 ? 14 : 0)
            }
        )
    }

    private func relativeTime(_ date: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 10 { return "just now" }
        if secs < 60 { return "\(secs)s ago" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m ago" }
        return "\(mins / 60)h ago"
    }
}

private struct MailMessageCard: View {
    let message: MailMessage
    let onOpen: () -> Void
    let onMarkRead: () -> Void
    let onArchive: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(message.isUnread ? Color.white.opacity(0.92) : Color.white.opacity(0.16))
                .frame(width: 5, height: 5)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(message.fromName)
                        .font(NB.font(12, message.isUnread ? .semibold : .medium))
                        .foregroundStyle(message.isUnread ? NB.text : NB.text2)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if hovering {
                        HStack(spacing: 4) {
                            if message.isUnread {
                                rowAction(icon: "envelope.open", help: "Mark as read", action: onMarkRead)
                            }
                            rowAction(icon: "archivebox", help: "Archive", action: onArchive)
                            rowAction(icon: "arrow.up.right", help: "Open in Gmail", action: onOpen)
                        }
                        .transition(.opacity)
                    } else {
                        Text(shortDate(message.date))
                            .font(NB.mono(10.5))
                            .foregroundStyle(NB.text3)
                            .fixedSize()
                    }
                }

                Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                    .font(NB.font(11.5, .medium))
                    .foregroundStyle(NB.text.opacity(message.isUnread ? 0.94 : 0.76))
                    .lineLimit(1)

                if !message.snippet.isEmpty {
                    Text(message.snippet)
                        .font(NB.font(11))
                        .foregroundStyle(NB.text2.opacity(0.86))
                        .lineSpacing(1.5)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(hovering ? NB.surfaceHover : NB.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(hovering ? Color.white.opacity(0.14) : NB.hairline, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }

    private func rowAction(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(NB.text)
                .frame(width: 22, height: 19)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.10)))
        }
        .buttonStyle(NBPressStyle())
        .help(help)
    }

    private func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
