import AppKit
import CryptoKit
import Foundation
import Network
import SwiftUI

// MARK: - Models

public struct GoogleCalendarEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let location: String?
    public let joinURL: URL?
    public let htmlLink: URL?
    public let organizerName: String?
    public let status: String

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        location: String? = nil,
        joinURL: URL? = nil,
        htmlLink: URL? = nil,
        organizerName: String? = nil,
        status: String = "confirmed"
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.location = location
        self.joinURL = joinURL
        self.htmlLink = htmlLink
        self.organizerName = organizerName
        self.status = status
    }

    public func isHappeningNow(at now: Date = Date()) -> Bool {
        !isAllDay && startDate <= now && endDate > now
    }

    public func startsWithin(_ interval: TimeInterval, of now: Date = Date()) -> Bool {
        guard !isAllDay else { return false }
        let delta = startDate.timeIntervalSince(now)
        return delta > 0 && delta <= interval
    }

    public func countdownLabel(from now: Date = Date()) -> String? {
        guard !isAllDay else { return nil }
        if startDate <= now && endDate > now {
            return "Now"
        }
        let delta = startDate.timeIntervalSince(now)
        guard delta > 0 else { return nil }
        let mins = Int(ceil(delta / 60))
        if mins < 60 {
            return "in \(mins)m"
        }
        let hours = mins / 60
        let remMins = mins % 60
        if hours < 24 {
            return remMins == 0 ? "in \(hours)h" : "in \(hours)h \(remMins)m"
        }
        return nil
    }

    public var meetingProviderName: String {
        guard let host = joinURL?.host?.lowercased() else { return "Join" }
        if host.contains("meet.google.com") { return "Meet" }
        if host.contains("zoom.us") || host.contains("zoom.gov") { return "Zoom" }
        if host.contains("teams.microsoft.com") || host.contains("teams.live.com") { return "Teams" }
        if host.contains("webex.com") { return "Webex" }
        return "Join"
    }
}

public struct GoogleCalendarTokenSet: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isExpired(at now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        expiresAt.timeIntervalSince(now) <= leeway
    }
}

public enum GoogleCalendarError: LocalizedError, Equatable {
    case missingClientID
    case invalidAuthURL
    case loopbackStartFailed(String)
    case callbackCancelled
    case callbackTimeout
    case stateMismatch
    case oauthDenied(String)
    case tokenExchangeFailed(String)
    case unauthorized
    case apiError(Int, String)
    case invalidResponse
    case keychainFailure

    public var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Enter your Google OAuth Desktop Client ID."
        case .invalidAuthURL:
            return "Could not construct Google authorization URL."
        case .loopbackStartFailed(let msg):
            return "Could not start local OAuth callback listener (\(msg))."
        case .callbackCancelled:
            return "Sign-in was cancelled."
        case .callbackTimeout:
            return "Sign-in timed out waiting for Google authorization."
        case .stateMismatch:
            return "OAuth state mismatch. Please try connecting again."
        case .oauthDenied(let reason):
            return "Google authorization failed: \(reason)"
        case .tokenExchangeFailed(let reason):
            return "Could not exchange authorization code: \(reason)"
        case .unauthorized:
            return "Google Calendar session expired. Please reconnect."
        case .apiError(let code, let msg):
            return msg.isEmpty ? "Google Calendar returned HTTP \(code)." : "Google Calendar error (\(code)): \(msg)"
        case .invalidResponse:
            return "Received an unexpected response from Google Calendar."
        case .keychainFailure:
            return "Could not store Google Calendar session credentials in memory."
        }
    }
}

// MARK: - Keychain (isolated from Gmail: com.notchbox.gcal)

enum GoogleCalendarKeychain {
    static let service = "com.notchbox.gcal"

    enum Account {
        static let clientID = "oauth.client_id"
        static let clientSecret = "oauth.client_secret"
        static let tokenSet = "oauth.tokens"
    }

    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        return saveData(data, account: account)
    }

    static func readString(account: String) -> String? {
        guard let data = readData(account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func saveData(_ data: Data, account: String) -> Bool {
        SessionSecretStore.save(namespace: service, key: account, secret: data.base64EncodedString())
    }

    static func readData(account: String) -> Data? {
        guard let b64 = SessionSecretStore.read(namespace: service, key: account) else { return nil }
        return Data(base64Encoded: b64)
    }

    static func delete(account: String) {
        SessionSecretStore.delete(namespace: service, key: account)
    }

    static func deleteAll() {
        SessionSecretStore.clearAll(namespace: service)
    }

    @discardableResult
    static func saveTokens(_ tokens: GoogleCalendarTokenSet) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(tokens) else { return false }
        return saveData(data, account: Account.tokenSet)
    }

    static func readTokens() -> GoogleCalendarTokenSet? {
        guard let data = readData(account: Account.tokenSet) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GoogleCalendarTokenSet.self, from: data)
    }
}

// MARK: - OAuth 2.0 + PKCE (S256)

public enum GoogleCalendarOAuth {
    /// Least-privilege scope: read-only access to calendar events only.
    public static let requiredScope = "https://www.googleapis.com/auth/calendar.events.readonly"

    private static let authEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    private static let tokenEndpoint = "https://oauth2.googleapis.com/token"

    public struct PKCEPair: Equatable, Sendable {
        public let codeVerifier: String
        public let codeChallenge: String
        public let method: String

        public init(codeVerifier: String, codeChallenge: String, method: String = "S256") {
            self.codeVerifier = codeVerifier
            self.codeChallenge = codeChallenge
            self.method = method
        }
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func generatePKCE() -> PKCEPair {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URLEncode(Data(bytes))
        let challenge = codeChallenge(for: verifier)
        return PKCEPair(codeVerifier: verifier, codeChallenge: challenge, method: "S256")
    }

    public static func generateState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    public static func buildAuthURL(
        clientID: String,
        redirectURI: String,
        codeChallenge: String,
        state: String
    ) -> URL? {
        var comps = URLComponents(string: authEndpoint)
        comps?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: requiredScope),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state)
        ]
        return comps?.url
    }

    public static func exchangeCode(
        code: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GoogleCalendarTokenSet {
        var params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("code_verifier", codeVerifier)
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params.append(("client_secret", secret))
        }
        return try await postTokenRequest(params: params, fallbackRefreshToken: nil)
    }

    public static func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String?
    ) async throws -> GoogleCalendarTokenSet {
        var params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID)
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params.append(("client_secret", secret))
        }
        return try await postTokenRequest(params: params, fallbackRefreshToken: refreshToken)
    }

    private struct TokenResponse: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Int?
        let error: String?
        let error_description: String?
    }

    private static func postTokenRequest(
        params: [(String, String)],
        fallbackRefreshToken: String?
    ) async throws -> GoogleCalendarTokenSet {
        guard let url = URL(string: tokenEndpoint) else {
            throw GoogleCalendarError.invalidAuthURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(params).data(using: .utf8)
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleCalendarError.invalidResponse
        }

        let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data)
        if !(200...299).contains(http.statusCode) {
            let reason = decoded?.error_description ?? decoded?.error ?? "HTTP \(http.statusCode)"
            if http.statusCode == 400 || http.statusCode == 401, decoded?.error == "invalid_grant" {
                throw GoogleCalendarError.unauthorized
            }
            throw GoogleCalendarError.tokenExchangeFailed(reason)
        }

        guard let accessToken = decoded?.access_token, !accessToken.isEmpty else {
            throw GoogleCalendarError.invalidResponse
        }
        let expiresIn = TimeInterval(decoded?.expires_in ?? 3600)
        return GoogleCalendarTokenSet(
            accessToken: accessToken,
            refreshToken: decoded?.refresh_token ?? fallbackRefreshToken,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    private static let formAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func formEncode(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}

// MARK: - Loopback OAuth Listener (127.0.0.1 ephemeral port)

final class GoogleCalendarLoopbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.notchbox.gcal.loopback")
    private let lock = NSLock()
    private var listener: NWListener?
    private var expectedState: String = ""
    private var callbackContinuation: CheckedContinuation<String, Error>?
    private var finished = false

    func start(expectedState: String) async throws -> UInt16 {
        self.expectedState = expectedState
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: .any
        )

        let nwListener: NWListener
        do {
            nwListener = try NWListener(using: params)
        } catch {
            throw GoogleCalendarError.loopbackStartFailed(error.localizedDescription)
        }

        lock.withLock {
            self.listener = nwListener
        }

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            let readyGate = ResumeOnce()

            nwListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard readyGate.claim() else { return }
                    if let port = nwListener.port?.rawValue, port != 0 {
                        cont.resume(returning: port)
                    } else {
                        self?.stop()
                        cont.resume(throwing: GoogleCalendarError.loopbackStartFailed("no ephemeral port"))
                    }
                case .failed(let err):
                    if readyGate.claim() {
                        cont.resume(throwing: GoogleCalendarError.loopbackStartFailed(err.localizedDescription))
                    } else {
                        self?.finish(with: .failure(GoogleCalendarError.loopbackStartFailed(err.localizedDescription)))
                    }
                case .cancelled:
                    if readyGate.claim() {
                        cont.resume(throwing: GoogleCalendarError.callbackCancelled)
                    } else {
                        self?.finish(with: .failure(GoogleCalendarError.callbackCancelled))
                    }
                default:
                    break
                }
            }

            nwListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            nwListener.start(queue: queue)
        }
    }

    func waitForCode(timeoutSeconds: TimeInterval = 180) async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            lock.lock()
            if finished {
                lock.unlock()
                cont.resume(throwing: GoogleCalendarError.callbackCancelled)
                return
            }
            self.callbackContinuation = cont
            lock.unlock()

            queue.asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finish(with: .failure(GoogleCalendarError.callbackTimeout))
            }
        }
    }

    func cancel() {
        finish(with: .failure(GoogleCalendarError.callbackCancelled))
    }

    func stop() {
        lock.lock()
        let activeListener = listener
        listener = nil
        lock.unlock()
        activeListener?.cancel()
    }

    private func finish(with result: Result<String, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let cont = callbackContinuation
        callbackContinuation = nil
        let activeListener = listener
        listener = nil
        lock.unlock()

        activeListener?.cancel()
        if let cont {
            switch result {
            case .success(let code): cont.resume(returning: code)
            case .failure(let err): cont.resume(throwing: err)
            }
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let requestText = String(data: data, encoding: .utf8) else {
                self.sendHTTPResponse(connection: connection, status: "400 Bad Request", title: "Invalid Request", message: "Could not read OAuth callback.")
                return
            }

            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendHTTPResponse(connection: connection, status: "400 Bad Request", title: "Invalid Request", message: "Malformed HTTP request.")
                return
            }

            let target = String(parts[1])
            guard let comps = URLComponents(string: "http://127.0.0.1\(target)"),
                  comps.path == "/callback" else {
                self.sendHTTPResponse(connection: connection, status: "404 Not Found", title: "Not Found", message: "Waiting for /callback.")
                return
            }

            let items = comps.queryItems ?? []
            let queryDict = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name, value)
            })

            if let oauthError = queryDict["error"] {
                let desc = queryDict["error_description"] ?? oauthError
                self.sendHTTPResponse(
                    connection: connection,
                    status: "200 OK",
                    title: "Authorization Cancelled",
                    message: "You can close this tab and return to NotchBox."
                )
                self.finish(with: .failure(GoogleCalendarError.oauthDenied(desc)))
                return
            }

            guard queryDict["state"] == self.expectedState else {
                self.sendHTTPResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    title: "State Mismatch",
                    message: "Please close this tab and try connecting again from NotchBox."
                )
                self.finish(with: .failure(GoogleCalendarError.stateMismatch))
                return
            }

            guard let code = queryDict["code"], !code.isEmpty else {
                self.sendHTTPResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    title: "Missing Code",
                    message: "Google did not return an authorization code."
                )
                self.finish(with: .failure(GoogleCalendarError.oauthDenied("missing_code")))
                return
            }

            self.sendHTTPResponse(
                connection: connection,
                status: "200 OK",
                title: "Google Calendar Connected",
                message: "You can close this tab and return to NotchBox."
            )
            self.finish(with: .success(code))
        }
    }

    private func sendHTTPResponse(connection: NWConnection, status: String, title: String, message: String) {
        let html = """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(title)</title>
        <style>
        body{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;background:#000;color:#ededed;font-family:-apple-system,BlinkMacSystemFont,sans-serif;}
        .card{background:rgba(255,255,255,0.05);border:1px solid rgba(255,255,255,0.12);border-radius:16px;padding:28px 32px;max-width:380px;text-align:center;}
        h1{margin:0 0 8px;font-size:17px;font-weight:600;}
        p{margin:0;font-size:13px;color:rgba(255,255,255,0.62);line-height:1.45;}
        </style>
        </head>
        <body><div class="card"><h1>\(title)</h1><p>\(message)</p></div></body>
        </html>
        """
        let bodyData = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(bodyData)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

// MARK: - Google Calendar v3 API & Pure Parsers

public enum GoogleCalendarAPI {
    private static let eventsEndpoint = "https://www.googleapis.com/calendar/v3/calendars/primary/events"

    public static func fetchUpcomingEvents(
        accessToken: String,
        now: Date = Date(),
        maxResults: Int = 25
    ) async throws -> [GoogleCalendarEvent] {
        var comps = URLComponents(string: eventsEndpoint)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        comps?.queryItems = [
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "timeMin", value: formatter.string(from: now)),
            URLQueryItem(name: "maxResults", value: String(maxResults))
        ]
        guard let url = comps?.url else {
            throw GoogleCalendarError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleCalendarError.invalidResponse
        }

        if http.statusCode == 401 {
            throw GoogleCalendarError.unauthorized
        }

        if !(200...299).contains(http.statusCode) {
            let apiErr = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
            throw GoogleCalendarError.apiError(http.statusCode, apiErr?.error?.message ?? "")
        }

        return try parseEvents(from: data)
    }

    private struct APIErrorEnvelope: Decodable {
        struct Inner: Decodable { let message: String? }
        let error: Inner?
    }

    private struct EventsListResponse: Decodable {
        let items: [RawEvent]?
    }

    private struct RawEvent: Decodable {
        struct EventDate: Decodable {
            let dateTime: String?
            let date: String?
        }
        struct Organizer: Decodable {
            let displayName: String?
            let email: String?
        }
        struct ConferenceData: Decodable {
            struct EntryPoint: Decodable {
                let entryPointType: String?
                let uri: String?
            }
            let entryPoints: [EntryPoint]?
        }

        let id: String?
        let status: String?
        let summary: String?
        let description: String?
        let location: String?
        let htmlLink: String?
        let hangoutLink: String?
        let start: EventDate?
        let end: EventDate?
        let organizer: Organizer?
        let conferenceData: ConferenceData?
    }

    /// Pure JSON parser for Google Calendar v3 `/events` responses.
    public static func parseEvents(from data: Data, calendar: Calendar = .current) throws -> [GoogleCalendarEvent] {
        let decoded = try JSONDecoder().decode(EventsListResponse.self, from: data)
        let items = decoded.items ?? []

        var parsed: [GoogleCalendarEvent] = []
        parsed.reserveCapacity(items.count)

        for item in items {
            let status = (item.status ?? "confirmed").lowercased()
            if status == "cancelled" { continue }

            guard let start = item.start,
                  let (startDate, isAllDay) = parseEventDate(start, calendar: calendar) else {
                continue
            }

            let endDate: Date
            if let end = item.end, let (parsedEnd, _) = parseEventDate(end, calendar: calendar) {
                endDate = parsedEnd
            } else {
                endDate = isAllDay
                    ? (calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86400))
                    : startDate.addingTimeInterval(3600)
            }

            let entryPoints: [(type: String?, uri: String?)] = (item.conferenceData?.entryPoints ?? []).map {
                (type: $0.entryPointType, uri: $0.uri)
            }
            let joinURL = extractJoinURL(
                hangoutLink: item.hangoutLink,
                conferenceEntryPoints: entryPoints,
                location: item.location,
                description: item.description
            )

            let htmlLink = item.htmlLink.flatMap { normalizedHTTPURL($0) }
            let organizer = item.organizer?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmpty ?? item.organizer?.email?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            let cleanTitle = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "(No title)"
            let cleanLocation = item.location?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

            parsed.append(
                GoogleCalendarEvent(
                    id: item.id ?? UUID().uuidString,
                    title: cleanTitle,
                    startDate: startDate,
                    endDate: endDate,
                    isAllDay: isAllDay,
                    location: cleanLocation,
                    joinURL: joinURL,
                    htmlLink: htmlLink,
                    organizerName: organizer,
                    status: status
                )
            )
        }

        return parsed.sorted { lhs, rhs in
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// Extracts the best video-meeting join URL from `hangoutLink`, `conferenceData.entryPoints`,
    /// or Zoom / Google Meet / Microsoft Teams / Webex links inside `location` or `description`.
    public static func extractJoinURL(
        hangoutLink: String?,
        conferenceEntryPoints: [(type: String?, uri: String?)] = [],
        location: String? = nil,
        description: String? = nil
    ) -> URL? {
        if let hangoutLink, let url = normalizedHTTPURL(hangoutLink) {
            return url
        }

        for entry in conferenceEntryPoints {
            if entry.type?.lowercased() == "video", let uri = entry.uri, let url = normalizedHTTPURL(uri) {
                return url
            }
        }

        if let location, let url = firstMeetingURL(in: location) {
            return url
        }

        if let description, let url = firstMeetingURL(in: description) {
            return url
        }

        return nil
    }

    private static let meetingURLPattern = #"https?://[^\s<>"'\)\]]+"#

    private static func firstMeetingURL(in text: String) -> URL? {
        guard let regex = try? NSRegularExpression(pattern: meetingURLPattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: range)
        for match in matches {
            guard let swiftRange = Range(match.range, in: text) else { continue }
            var raw = String(text[swiftRange])
            while let last = raw.last, ".,;:!?".contains(last) {
                raw.removeLast()
            }
            if let url = normalizedHTTPURL(raw), isKnownMeetingHost(url.host) {
                return url
            }
        }
        return nil
    }

    private static func isKnownMeetingHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "meet.google.com"
            || h == "zoom.us" || h.hasSuffix(".zoom.us")
            || h == "zoom.gov" || h.hasSuffix(".zoom.gov")
            || h == "teams.microsoft.com" || h == "teams.live.com"
            || h == "webex.com" || h.hasSuffix(".webex.com")
    }

    private static func normalizedHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }

    private static func parseEventDate(_ raw: RawEvent.EventDate, calendar: Calendar) -> (Date, Bool)? {
        if let dateTime = raw.dateTime {
            if let parsed = parseRFC3339(dateTime) {
                return (parsed, false)
            }
        }
        if let dateStr = raw.date {
            let parts = dateStr.split(separator: "-")
            if parts.count == 3,
               let y = Int(parts[0]),
               let m = Int(parts[1]),
               let d = Int(parts[2]) {
                var comps = DateComponents()
                comps.year = y
                comps.month = m
                comps.day = d
                comps.hour = 0
                comps.minute = 0
                comps.second = 0
                if let date = calendar.date(from: comps) {
                    return (date, true)
                }
            }
        }
        return nil
    }

    private static func parseRFC3339(_ string: String) -> Date? {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFractional.date(from: string) {
            return d
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

// MARK: - Store

@MainActor
public final class GoogleCalendarStore: ObservableObject {
    public static let shared = GoogleCalendarStore()
    public nonisolated static let requiredScope = GoogleCalendarOAuth.requiredScope

    @Published public var isConnected: Bool = false
    @Published public var clientID: String = ""
    @Published public var events: [GoogleCalendarEvent] = []
    @Published public var isLoading: Bool = false
    @Published public var isConnecting: Bool = false
    @Published public var lastSync: Date?
    @Published public var lastError: String?
    @Published public var nextMeetingLivePill: Bool = true {
        didSet {
            UserDefaults.standard.set(nextMeetingLivePill, forKey: Keys.livePill)
            updateLiveActivity()
        }
    }

    public let pollInterval: TimeInterval = 300 // 5 minutes

    private enum Keys {
        static let connected = "notchbox.gcal.connected"
        static let clientID = "notchbox.gcal.clientID"
        static let livePill = "notchbox.gcal.livePill"
    }

    private static let liveActivityID = "notchbox.gcal.next"

    private var refreshTimer: Timer?
    private var pillTimer: Timer?
    private var activeLoopback: GoogleCalendarLoopbackServer?

    public init() {
        let defaults = UserDefaults.standard
        let savedClientID = defaults.string(forKey: Keys.clientID)
            ?? GoogleCalendarKeychain.readString(account: GoogleCalendarKeychain.Account.clientID)
            ?? ""
        clientID = savedClientID

        if let savedLivePill = defaults.object(forKey: Keys.livePill) as? Bool {
            nextMeetingLivePill = savedLivePill
        }

        let storedConnected = defaults.bool(forKey: Keys.connected)
        if storedConnected && !savedClientID.isEmpty && GoogleCalendarKeychain.readTokens() != nil {
            isConnected = true
        } else {
            isConnected = false
        }
    }

    // MARK: - Lifecycle

    public func start() {
        guard isConnected else { return }
        if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: pollInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
        if pillTimer == nil {
            pillTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateLiveActivity() }
            }
        }
        Task { await refresh() }
    }

    // MARK: - OAuth Connect

    public func saveCredentialsAndConnect(clientID rawClientID: String, clientSecret rawClientSecret: String?) async {
        let trimmedID = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = rawClientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedID.isEmpty else {
            lastError = GoogleCalendarError.missingClientID.localizedDescription
            return
        }

        guard !isConnecting else { return }
        isConnecting = true
        lastError = nil

        let loopback = GoogleCalendarLoopbackServer()
        activeLoopback = loopback

        defer {
            loopback.stop()
            activeLoopback = nil
            isConnecting = false
        }

        do {
            guard GoogleCalendarKeychain.save(trimmedID, account: GoogleCalendarKeychain.Account.clientID) else {
                throw GoogleCalendarError.keychainFailure
            }
            if let secret = trimmedSecret, !secret.isEmpty {
                guard GoogleCalendarKeychain.save(secret, account: GoogleCalendarKeychain.Account.clientSecret) else {
                    throw GoogleCalendarError.keychainFailure
                }
            } else {
                GoogleCalendarKeychain.delete(account: GoogleCalendarKeychain.Account.clientSecret)
            }

            UserDefaults.standard.set(trimmedID, forKey: Keys.clientID)
            self.clientID = trimmedID

            let pkce = GoogleCalendarOAuth.generatePKCE()
            let state = GoogleCalendarOAuth.generateState()
            let port = try await loopback.start(expectedState: state)
            let redirectURI = "http://127.0.0.1:\(port)/callback"

            guard let authURL = GoogleCalendarOAuth.buildAuthURL(
                clientID: trimmedID,
                redirectURI: redirectURI,
                codeChallenge: pkce.codeChallenge,
                state: state
            ) else {
                throw GoogleCalendarError.invalidAuthURL
            }

            NSWorkspace.shared.open(authURL)

            let code = try await loopback.waitForCode(timeoutSeconds: 180)
            let tokens = try await GoogleCalendarOAuth.exchangeCode(
                code: code,
                clientID: trimmedID,
                clientSecret: trimmedSecret,
                redirectURI: redirectURI,
                codeVerifier: pkce.codeVerifier
            )

            guard GoogleCalendarKeychain.saveTokens(tokens) else {
                throw GoogleCalendarError.keychainFailure
            }

            UserDefaults.standard.set(true, forKey: Keys.connected)
            withAnimation(NB.snappy) {
                isConnected = true
                lastError = nil
            }

            NoticeCenter.shared.post(
                NotchNotice(
                    title: "Google Calendar connected",
                    subtitle: "Read-only upcoming events",
                    symbolName: "calendar",
                    colorName: "green",
                    source: "Google Calendar",
                    targetTab: .calendar
                )
            )

            start()
        } catch GoogleCalendarError.callbackCancelled {
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func cancelConnect() {
        activeLoopback?.cancel()
        activeLoopback = nil
        isConnecting = false
    }

    // MARK: - Refresh

    public func refresh() async {
        guard isConnected, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let token = try await validAccessToken(forceRefresh: false)
            do {
                let fetched = try await GoogleCalendarAPI.fetchUpcomingEvents(accessToken: token)
                applyFetchedEvents(fetched)
            } catch GoogleCalendarError.unauthorized {
                // Retry once after forcing a token refresh.
                let refreshed = try await validAccessToken(forceRefresh: true)
                let fetched = try await GoogleCalendarAPI.fetchUpcomingEvents(accessToken: refreshed)
                applyFetchedEvents(fetched)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func applyFetchedEvents(_ fetched: [GoogleCalendarEvent]) {
        withAnimation(NB.snappy) {
            events = fetched
            lastSync = Date()
            lastError = nil
        }
        updateLiveActivity()
    }

    private func validAccessToken(forceRefresh: Bool) async throws -> String {
        guard let storedTokens = GoogleCalendarKeychain.readTokens() else {
            throw GoogleCalendarError.unauthorized
        }

        if !forceRefresh && !storedTokens.isExpired() {
            return storedTokens.accessToken
        }

        guard let refreshToken = storedTokens.refreshToken, !refreshToken.isEmpty else {
            throw GoogleCalendarError.unauthorized
        }

        let storedClientID = GoogleCalendarKeychain.readString(account: GoogleCalendarKeychain.Account.clientID)
            ?? clientID
        guard !storedClientID.isEmpty else {
            throw GoogleCalendarError.missingClientID
        }
        let storedSecret = GoogleCalendarKeychain.readString(account: GoogleCalendarKeychain.Account.clientSecret)

        let renewed = try await GoogleCalendarOAuth.refreshAccessToken(
            refreshToken: refreshToken,
            clientID: storedClientID,
            clientSecret: storedSecret
        )
        _ = GoogleCalendarKeychain.saveTokens(renewed)
        return renewed.accessToken
    }

    // MARK: - Disconnect

    public func disconnect() {
        cancelConnect()
        refreshTimer?.invalidate()
        refreshTimer = nil
        pillTimer?.invalidate()
        pillTimer = nil

        GoogleCalendarKeychain.deleteAll()
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.connected)
        defaults.removeObject(forKey: Keys.clientID)
        defaults.removeObject(forKey: Keys.livePill)

        LiveActivityCenter.shared.remove(id: Self.liveActivityID)

        withAnimation(NB.snappy) {
            isConnected = false
            clientID = ""
            events = []
            isLoading = false
            lastSync = nil
            lastError = nil
        }
    }

    // MARK: - Actions

    public func openEvent(_ event: GoogleCalendarEvent) {
        if let url = event.htmlLink ?? URL(string: "https://calendar.google.com") {
            NSWorkspace.shared.open(url)
        }
    }

    public func joinMeeting(_ event: GoogleCalendarEvent) {
        if let url = event.joinURL ?? event.htmlLink {
            NSWorkspace.shared.open(url)
        }
    }

    public func openCalendarWeb() {
        if let url = URL(string: "https://calendar.google.com") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Live Activity Pill

    private func updateLiveActivity() {
        guard isConnected, nextMeetingLivePill else {
            LiveActivityCenter.shared.remove(id: Self.liveActivityID)
            return
        }

        let now = Date()
        let window: TimeInterval = 15 * 60

        let candidate = events.first { event in
            guard !event.isAllDay else { return false }
            if event.isHappeningNow(at: now) {
                return now.timeIntervalSince(event.startDate) <= 10 * 60
            }
            return event.startsWithin(window, of: now)
        }

        guard let meeting = candidate, let countdown = meeting.countdownLabel(from: now) else {
            LiveActivityCenter.shared.remove(id: Self.liveActivityID)
            return
        }

        let isNow = meeting.isHappeningNow(at: now)
        LiveActivityCenter.shared.upsert(
            LiveActivityItem(
                id: Self.liveActivityID,
                label: meeting.title,
                symbolName: meeting.joinURL != nil ? "video.fill" : "calendar",
                accentHex: isNow ? "#66DE94" : "#FFC761",
                trailing: .text(countdown),
                targetTab: .calendar,
                priority: 78,
                updatedAt: now,
                expiresAt: meeting.endDate
            )
        )
    }
}
