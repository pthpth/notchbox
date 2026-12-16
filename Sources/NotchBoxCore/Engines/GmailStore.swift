import AppKit
import Foundation
import SwiftUI

@MainActor
public final class GmailStore: ObservableObject {
    public static let shared = GmailStore()

    @Published public var account: String?
    @Published public var messages: [MailMessage] = []
    @Published public var unreadCount: Int = 0
    @Published public var isSyncing = false
    @Published public var isConnecting = false
    @Published public var lastSync: Date?
    @Published public var lastError: String?
    @Published public var alertsEnabled: Bool = true {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: Keys.alerts) }
    }

    // Search state
    @Published public var searchQuery: String = ""
    @Published public var searchScope: MailSearchScope = .allMail
    @Published public var searchResults: [MailMessage] = []
    @Published public var searchTotalMatches: Int = 0
    @Published public var isSearching: Bool = false
    @Published public var searchError: String?
    @Published public var hasSearched: Bool = false
    @Published public var activeSearchQuery: String = ""

    public let pollInterval: TimeInterval = 60

    public typealias SearchRunner = @Sendable (String, String, String, MailSearchScope, [UInt32: String], Int) async throws -> GmailSearchResult
    var searchRunner: SearchRunner = { email, password, query, scope, cache, limit in
        try await GmailIMAP.search(email: email, password: password, query: query, scope: scope, cachedSnippets: cache, limit: limit)
    }
    var passwordOverride: String?

    private enum Keys {
        static let account = "notchbox.gmail.account"
        static let maxUID = "notchbox.gmail.lastMaxUID"
        static let validity = "notchbox.gmail.uidValidity"
        static let alerts = "notchbox.gmail.alerts"
    }

    private var passwordCache: String?
    private var snippetCache: [UInt32: String] = [:]
    private var pendingUIDs: Set<UInt32> = []
    private var timer: Timer?
    private var searchTask: Task<Void, Never>?
    private var searchGeneration: Int = 0

    public var isSearchActive: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching || hasSearched || searchError != nil
    }

    public init() {
        account = UserDefaults.standard.string(forKey: Keys.account)
        if let stored = UserDefaults.standard.object(forKey: Keys.alerts) as? Bool {
            alertsEnabled = stored
        }
    }

    public var isConnected: Bool { account != nil }

    /// Only true when we have a verified, error-free sync with zero unread messages.
    public var canShowInboxZero: Bool {
        isConnected && lastSync != nil && lastError == nil && messages.isEmpty
    }

    // MARK: Lifecycle

    public func start() {
        guard isConnected, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sync() }
        }
        Task { await sync() }
    }

    public func connect(email: String, appPassword: String) async {
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pw = appPassword.components(separatedBy: .whitespacesAndNewlines).joined()
        guard mail.contains("@"), mail.contains(".") else {
            lastError = "Enter your full Gmail address."
            return
        }
        guard pw.count >= 8 else {
            lastError = "Paste the 16-letter app password from Google (spaces are fine)."
            return
        }

        isConnecting = true
        lastError = nil
        defer { isConnecting = false }

        do {
            let result = try await GmailIMAP.fetchUnread(email: mail, password: pw, cachedSnippets: [:])
            guard KeychainStore.save(account: mail, secret: pw) else {
                lastError = "Connected, but couldn't retain the session password in memory."
                return
            }
            passwordCache = pw
            let defaults = UserDefaults.standard
            defaults.set(mail, forKey: Keys.account)
            // Baseline: mail that's already unread doesn't trigger alerts.
            defaults.set(Int(result.uidValidity), forKey: Keys.validity)
            defaults.set(Int(result.maxUID), forKey: Keys.maxUID)

            withAnimation(NB.snappy) {
                account = mail
                apply(result)
            }
            NoticeCenter.shared.post(
                NotchNotice(title: "Gmail connected", subtitle: mail, symbolName: "envelope.fill", colorName: "green", source: "Gmail", targetTab: .mail)
            )
            start()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func disconnect() {
        if let account { KeychainStore.delete(account: account) }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.account)
        defaults.removeObject(forKey: Keys.maxUID)
        defaults.removeObject(forKey: Keys.validity)
        timer?.invalidate()
        timer = nil
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        passwordCache = nil
        snippetCache = [:]
        pendingUIDs = []
        withAnimation(NB.snappy) {
            account = nil
            messages = []
            unreadCount = 0
            lastSync = nil
            lastError = nil
            searchQuery = ""
            searchResults = []
            searchTotalMatches = 0
            isSearching = false
            searchError = nil
            hasSearched = false
            activeSearchQuery = ""
        }
    }

    // MARK: Sync

    public func sync() async {
        guard let account, !isSyncing else { return }
        guard let pw = await loadPassword() else {
            lastError = "Session credentials aren't loaded (secrets are kept in memory only). Reconnect to verify your inbox."
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let result = try await GmailIMAP.fetchUnread(email: account, password: pw, cachedSnippets: snippetCache)
            guard self.account == account else { return }

            let defaults = UserDefaults.standard
            let storedValidity = UInt32(truncatingIfNeeded: defaults.integer(forKey: Keys.validity))
            let lastMax = UInt32(truncatingIfNeeded: defaults.integer(forKey: Keys.maxUID))
            let sameMailbox = storedValidity == result.uidValidity

            if sameMailbox && alertsEnabled {
                announce(result.messages.filter { $0.uid > lastMax })
            }
            defaults.set(Int(result.uidValidity), forKey: Keys.validity)
            defaults.set(Int(max(result.maxUID, sameMailbox ? lastMax : 0)), forKey: Keys.maxUID)

            withAnimation(NB.snappy) { apply(result) }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            if case IMAPError.authFailed = error { passwordCache = nil }
        }
    }

    private func apply(_ result: GmailSyncResult) {
        messages = result.messages.filter { !pendingUIDs.contains($0.uid) }
        unreadCount = max(0, result.totalUnread - pendingUIDs.count)
        for m in result.messages { snippetCache[m.uid] = m.snippet }
        lastSync = Date()
    }

    private func announce(_ fresh: [MailMessage]) {
        guard !fresh.isEmpty else { return }
        let newestFirst = fresh.sorted { $0.uid > $1.uid }
        if newestFirst.count > 3 {
            NoticeCenter.shared.post(
                NotchNotice(
                    title: "\(newestFirst.count) new emails",
                    subtitle: "Latest from \(newestFirst[0].fromName)",
                    symbolName: "envelope.badge.fill",
                    colorName: "#FFFFFF",
                    source: "Gmail",
                    targetTab: .mail
                )
            )
        } else {
            for m in newestFirst.reversed() {
                NoticeCenter.shared.post(
                    NotchNotice(
                        title: m.fromName,
                        subtitle: m.subject.isEmpty ? "(no subject)" : m.subject,
                        symbolName: "envelope.fill",
                        colorName: "#FFFFFF",
                        source: "Gmail",
                        targetTab: .mail
                    )
                )
            }
        }
    }

    private func loadPassword() async -> String? {
        if let passwordOverride { return passwordOverride }
        if let passwordCache { return passwordCache }
        guard let account else { return nil }
        let pw = await Task.detached(priority: .userInitiated) {
            KeychainStore.read(account: account)
        }.value
        if let pw { passwordCache = pw }
        return pw
    }

    // MARK: Search

    public func clearSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        withAnimation(NB.snappy) {
            searchQuery = ""
            searchResults = []
            searchTotalMatches = 0
            isSearching = false
            searchError = nil
            hasSearched = false
            activeSearchQuery = ""
        }
    }

    public func setSearchScope(_ scope: MailSearchScope) {
        guard searchScope != scope else { return }
        searchScope = scope
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            submitSearch()
        }
    }

    public func scheduleSearch(debounceMs: UInt64 = 380) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        searchTask = nil
        guard !trimmed.isEmpty else {
            searchGeneration += 1
            withAnimation(NB.snappy) {
                searchResults = []
                searchTotalMatches = 0
                isSearching = false
                searchError = nil
                hasSearched = false
                activeSearchQuery = ""
            }
            return
        }
        searchGeneration += 1
        let gen = searchGeneration
        let scope = searchScope
        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
            guard !Task.isCancelled, self.searchGeneration == gen else { return }
            await self.runSearch(query: trimmed, scope: scope, generation: gen)
        }
    }

    public func submitSearch() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        searchTask = nil
        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }
        searchGeneration += 1
        let gen = searchGeneration
        let scope = searchScope
        searchTask = Task { @MainActor in
            await self.runSearch(query: trimmed, scope: scope, generation: gen)
        }
    }

    func runSearch(query: String, scope: MailSearchScope, generation: Int? = nil) async {
        let gen: Int
        if let generation {
            gen = generation
        } else {
            searchGeneration += 1
            gen = searchGeneration
        }
        guard let account else {
            searchError = "Connect Gmail before searching."
            isSearching = false
            hasSearched = true
            return
        }
        guard let pw = await loadPassword() else {
            searchError = "Session credentials aren't loaded (secrets are kept in memory only). Reconnect to search."
            isSearching = false
            hasSearched = true
            return
        }

        isSearching = true
        searchError = nil
        activeSearchQuery = query
        let cacheSnapshot = snippetCache
        let runner = searchRunner

        do {
            let result = try await runner(account, pw, query, scope, cacheSnapshot, 25)
            guard !Task.isCancelled, self.searchGeneration == gen, self.account == account else { return }
            for m in result.messages where !m.snippet.isEmpty {
                snippetCache[m.uid] = m.snippet
            }
            withAnimation(NB.snappy) {
                searchResults = result.messages
                searchTotalMatches = result.totalMatches
                isSearching = false
                searchError = nil
                hasSearched = true
            }
        } catch {
            guard !Task.isCancelled, self.searchGeneration == gen else { return }
            withAnimation(NB.snappy) {
                searchResults = []
                searchTotalMatches = 0
                isSearching = false
                searchError = error.localizedDescription
                hasSearched = true
            }
            if case IMAPError.authFailed = error { passwordCache = nil }
        }
    }

    // MARK: Actions

    public func markRead(_ message: MailMessage) {
        perform(message, archive: false)
    }

    public func archive(_ message: MailMessage) {
        perform(message, archive: true)
    }

    private func perform(_ message: MailMessage, archive: Bool) {
        guard let account else { return }
        pendingUIDs.insert(message.uid)
        let wasInInbox = messages.contains(where: { $0.uid == message.uid })
        let searchIdx = searchResults.firstIndex(where: { $0.uid == message.uid })
        withAnimation(NB.snappy) {
            if wasInInbox {
                messages.removeAll { $0.uid == message.uid }
                unreadCount = max(0, unreadCount - 1)
            }
            if let idx = searchIdx {
                if archive && searchScope == .inbox {
                    searchResults.remove(at: idx)
                    searchTotalMatches = max(0, searchTotalMatches - 1)
                } else {
                    searchResults[idx].isUnread = false
                }
            }
        }
        Task { @MainActor in
            do {
                guard let pw = await loadPassword() else {
                    throw IMAPError.authFailed("Session credentials aren't loaded. Reconnect in the Mail tab.")
                }
                try await GmailIMAP.update(email: account, password: pw, uid: message.uid, archive: archive)
            } catch {
                withAnimation(NB.snappy) {
                    if wasInInbox && !messages.contains(where: { $0.uid == message.uid }) {
                        messages.append(message)
                        messages.sort { $0.uid > $1.uid }
                        unreadCount += 1
                    }
                    if let idx = searchIdx {
                        if archive && searchScope == .inbox {
                            if !searchResults.contains(where: { $0.uid == message.uid }) {
                                searchResults.insert(message, at: min(idx, searchResults.count))
                                searchTotalMatches += 1
                            }
                        } else if let cur = searchResults.firstIndex(where: { $0.uid == message.uid }) {
                            searchResults[cur].isUnread = message.isUnread
                        }
                    }
                }
                NoticeCenter.shared.post(
                    NotchNotice(
                        title: archive ? "Couldn't archive" : "Couldn't mark as read",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        colorName: "red",
                        source: "Gmail"
                    )
                )
            }
            pendingUIDs.remove(message.uid)
        }
    }

    public func open(_ message: MailMessage) {
        let fragment = message.threadID.isEmpty ? "inbox" : "all/\(message.threadID)"
        openGmail(fragment: fragment)
    }

    public func openInbox() {
        openGmail(fragment: "inbox")
    }

    private func openGmail(fragment: String) {
        var comps = URLComponents(string: "https://mail.google.com/mail/")
        if let account { comps?.queryItems = [URLQueryItem(name: "authuser", value: account)] }
        comps?.fragment = fragment
        if let url = comps?.url { NSWorkspace.shared.open(url) }
    }
}
