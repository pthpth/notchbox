import Foundation
import Network

// MARK: - Model

public struct MailMessage: Identifiable, Equatable, Sendable {
    public let uid: UInt32
    public var fromName: String
    public var fromAddress: String
    public var subject: String
    public var snippet: String
    public var date: Date
    /// Gmail thread id (hex), used for deep links into Gmail on the web.
    public var threadID: String
    public var isUnread: Bool

    public var id: UInt32 { uid }

    public init(
        uid: UInt32,
        fromName: String,
        fromAddress: String,
        subject: String,
        snippet: String,
        date: Date,
        threadID: String,
        isUnread: Bool = true
    ) {
        self.uid = uid
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.subject = subject
        self.snippet = snippet
        self.date = date
        self.threadID = threadID
        self.isUnread = isUnread
    }
}

public enum MailSearchScope: String, CaseIterable, Identifiable, Sendable {
    case inbox
    case allMail

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox: return "Inbox"
        case .allMail: return "All Mail"
        }
    }

    public var placeholder: String {
        switch self {
        case .inbox: return "Search Inbox (sender, subject, text)…"
        case .allMail: return "Search All Mail (sender, subject, text)…"
        }
    }
}

public struct GmailSearchResult: Sendable, Equatable {
    public let scope: MailSearchScope
    public let query: String
    public let totalMatches: Int
    public let messages: [MailMessage]

    public init(scope: MailSearchScope, query: String, totalMatches: Int, messages: [MailMessage]) {
        self.scope = scope
        self.query = query
        self.totalMatches = totalMatches
        self.messages = messages
    }
}

public struct GmailSyncResult: Sendable {
    public let uidValidity: UInt32
    public let totalUnread: Int
    public let maxUID: UInt32
    public let messages: [MailMessage]
}

public enum IMAPError: LocalizedError {
    case connection(String)
    case closed
    case timeout
    case authFailed(String)
    case command(String)
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .connection(let m): return "Couldn't reach Gmail (\(m))."
        case .closed: return "Gmail closed the connection."
        case .timeout: return "Gmail took too long to respond. Check your connection."
        case .authFailed(let m): return m
        case .command(let m): return "Gmail refused the request: \(m)"
        case .protocolError(let m): return "Unexpected response from Gmail: \(m)"
        }
    }
}

// MARK: - Session-only in-memory secret storage (no macOS Keychain, never written to disk)

public enum KeychainStore {
    static let service = "com.notchbox.gmail"

    @discardableResult
    public static func save(account: String, secret: String) -> Bool {
        SessionSecretStore.save(namespace: service, key: account, secret: secret)
    }

    public static func read(account: String) -> String? {
        SessionSecretStore.read(namespace: service, key: account)
    }

    public static func delete(account: String) {
        SessionSecretStore.delete(namespace: service, key: account)
    }
}

// MARK: - Minimal IMAP connection (TLS, literal-aware)

final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

actor IMAPConnection {
    struct Response {
        let untagged: [Data]
        let status: String
        let text: String
    }

    private let connection: NWConnection
    private var buffer = Data()
    private var tagCounter = 0

    init(host: String = "imap.gmail.com", port: UInt16 = 993) {
        let params = NWParameters(tls: NWProtocolTLS.Options(), tcp: NWProtocolTCP.Options())
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 993,
            using: params
        )
    }

    func open() async throws {
        let once = ResumeOnce()
        let conn = connection
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { cont.resume() }
                case .failed(let err), .waiting(let err):
                    if once.claim() { cont.resume(throwing: IMAPError.connection(err.localizedDescription)) }
                case .cancelled:
                    if once.claim() { cont.resume(throwing: IMAPError.closed) }
                default:
                    break
                }
            }
            conn.start(queue: DispatchQueue.global(qos: .utility))
        }
        let greeting = try await readResponse()
        guard String(decoding: greeting, as: UTF8.self).hasPrefix("* OK") else {
            throw IMAPError.protocolError("unexpected greeting")
        }
    }

    func close() {
        connection.cancel()
    }

    func login(email: String, password: String) async throws {
        let r = try await command("LOGIN \(Self.quote(email)) \(Self.quote(password))")
        guard r.status == "OK" else {
            throw IMAPError.authFailed("Gmail didn't accept that address and app password. Double-check both, and make sure 2-Step Verification is on.")
        }
    }

    func logout() async {
        _ = try? await command("LOGOUT")
        connection.cancel()
    }

    @discardableResult
    func command(_ cmd: String) async throws -> Response {
        tagCounter += 1
        let tag = "N\(tagCounter)"
        try await send("\(tag) \(cmd)\r\n")
        let tagPrefix = Data((tag + " ").utf8)
        var untagged: [Data] = []
        while true {
            let resp = try await readResponse()
            if resp.starts(with: tagPrefix) {
                let rest = String(decoding: resp.dropFirst(tagPrefix.count), as: UTF8.self)
                let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
                return Response(
                    untagged: untagged,
                    status: parts.first?.uppercased() ?? "",
                    text: parts.count > 1 ? parts[1] : ""
                )
            }
            untagged.append(resp)
        }
    }

    private func send(_ text: String) async throws {
        let conn = connection
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: Data(text.utf8), completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: IMAPError.connection(err.localizedDescription))
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func receiveChunk() async throws {
        let conn = connection
        let chunk: Data = try await withCheckedThrowingContinuation { cont in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { content, _, isComplete, error in
                if let error {
                    cont.resume(throwing: IMAPError.connection(error.localizedDescription))
                } else if let content, !content.isEmpty {
                    cont.resume(returning: content)
                } else if isComplete {
                    cont.resume(throwing: IMAPError.closed)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
        buffer.append(chunk)
    }

    private func readLine() async throws -> Data {
        while true {
            if let r = buffer.range(of: Data([13, 10])) {
                let line = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
                buffer = buffer.subdata(in: r.upperBound..<buffer.endIndex)
                return line
            }
            try await receiveChunk()
        }
    }

    private func readBytes(_ n: Int) async throws -> Data {
        while buffer.count < n { try await receiveChunk() }
        let cut = buffer.startIndex + n
        let out = buffer.subdata(in: buffer.startIndex..<cut)
        buffer = buffer.subdata(in: cut..<buffer.endIndex)
        return out
    }

    /// One logical response line; any `{N}` literals are kept inline in raw protocol form.
    private func readResponse() async throws -> Data {
        var raw = try await readLine()
        while let n = Self.trailingLiteralLength(raw) {
            raw.append(contentsOf: [13, 10])
            raw.append(try await readBytes(n))
            raw.append(try await readLine())
        }
        return raw
    }

    static func trailingLiteralLength(_ line: Data) -> Int? {
        guard line.last == UInt8(ascii: "}"),
              let open = line.lastIndex(of: UInt8(ascii: "{")) else { return nil }
        let digits = line.subdata(in: line.index(after: open)..<line.index(before: line.endIndex))
        guard !digits.isEmpty, digits.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }

    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

// MARK: - IMAP value parser

indirect enum IMAPValue {
    case atom(String)
    case string(Data)
    case list([IMAPValue])
    case nilValue

    var text: String? {
        switch self {
        case .atom(let a): return a
        case .string(let d): return String(decoding: d, as: UTF8.self)
        default: return nil
        }
    }

    var data: Data? {
        switch self {
        case .string(let d): return d
        case .atom(let a): return Data(a.utf8)
        default: return nil
        }
    }
}

struct IMAPParser {
    private let bytes: [UInt8]
    private(set) var index: Int

    init(_ data: Data, start: Int = 0) {
        bytes = [UInt8](data)
        index = start
    }

    private mutating func skipSpaces() {
        while index < bytes.count, bytes[index] == 32 { index += 1 }
    }

    mutating func parseValue() -> IMAPValue? {
        skipSpaces()
        guard index < bytes.count else { return nil }
        let c = bytes[index]

        if c == UInt8(ascii: "(") {
            index += 1
            var items: [IMAPValue] = []
            while true {
                skipSpaces()
                guard index < bytes.count else { break }
                if bytes[index] == UInt8(ascii: ")") {
                    index += 1
                    break
                }
                guard let v = parseValue() else { break }
                items.append(v)
            }
            return .list(items)
        }

        if c == UInt8(ascii: ")") { return nil }

        if c == UInt8(ascii: "\"") {
            index += 1
            var out: [UInt8] = []
            while index < bytes.count {
                let b = bytes[index]
                if b == UInt8(ascii: "\\"), index + 1 < bytes.count {
                    out.append(bytes[index + 1])
                    index += 2
                    continue
                }
                if b == UInt8(ascii: "\"") {
                    index += 1
                    break
                }
                out.append(b)
                index += 1
            }
            return .string(Data(out))
        }

        if c == UInt8(ascii: "{") {
            index += 1
            var n = 0
            while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 {
                n = n * 10 + Int(bytes[index] - 48)
                index += 1
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1 }
            if index + 1 < bytes.count, bytes[index] == 13, bytes[index + 1] == 10 { index += 2 }
            let end = min(bytes.count, index + n)
            let d = Data(bytes[index..<end])
            index = end
            return .string(d)
        }

        // Atom; brackets may contain spaces/parens, e.g. BODY[HEADER.FIELDS (FROM SUBJECT)]
        var out: [UInt8] = []
        var depth = 0
        while index < bytes.count {
            let b = bytes[index]
            if b == UInt8(ascii: "[") {
                depth += 1
            } else if b == UInt8(ascii: "]") {
                depth = max(0, depth - 1)
            } else if depth == 0 && (b == 32 || b == UInt8(ascii: "(") || b == UInt8(ascii: ")")) {
                break
            }
            out.append(b)
            index += 1
        }
        if out.isEmpty {
            index += 1
            return nil
        }
        let s = String(decoding: out, as: UTF8.self)
        return s.uppercased() == "NIL" ? .nilValue : .atom(s)
    }
}

// MARK: - MIME helpers

enum MIMEDecoder {
    static func string(from data: Data, charset: String) -> String {
        let cs = charset.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")).lowercased()
        if cs.isEmpty || cs == "utf-8" || cs == "utf8" || cs == "us-ascii" {
            return String(decoding: data, as: UTF8.self)
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
        if cf != kCFStringEncodingInvalidId {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            if let s = String(data: data, encoding: enc) { return s }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func parseHeaders(_ data: Data) -> [String: String] {
        let raw = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: " ")
            .replacingOccurrences(of: "\n\t", with: " ")
        var out: [String: String] = [:]
        for line in raw.components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if out[key] == nil { out[key] = value }
        }
        return out
    }

    static func parseFrom(_ raw: String) -> (name: String, address: String) {
        let decoded = decodeEncodedWords(raw)
        if let lt = decoded.lastIndex(of: "<"), let gt = decoded.lastIndex(of: ">"), lt < gt {
            let address = String(decoded[decoded.index(after: lt)..<gt])
            let name = decoded[..<lt]
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                .trimmingCharacters(in: .whitespaces)
            return (name.isEmpty ? address : name, address)
        }
        let trimmed = decoded.trimmingCharacters(in: .whitespaces)
        return (trimmed.isEmpty ? "Unknown sender" : trimmed, trimmed)
    }

    static func decodeEncodedWords(_ input: String) -> String {
        guard input.contains("=?"),
              let regex = try? NSRegularExpression(pattern: "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=") else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }

        var result = ""
        var cursor = 0
        var lastWasEncoded = false
        for m in matches {
            let gap = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            // Whitespace between two adjacent encoded words is not displayed.
            if !(lastWasEncoded && gap.trimmingCharacters(in: .whitespaces).isEmpty) {
                result += gap
            }
            let charset = ns.substring(with: m.range(at: 1)).components(separatedBy: "*").first ?? "utf-8"
            let mode = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            let data: Data? = mode == "B"
                ? Data(base64Encoded: padBase64(text))
                : decodeQuotedPrintable(text.replacingOccurrences(of: "_", with: " "))
            if let data {
                result += string(from: data, charset: charset)
            } else {
                result += ns.substring(with: m.range)
            }
            cursor = m.range.location + m.range.length
            lastWasEncoded = true
        }
        result += ns.substring(from: cursor)
        return result
    }

    static func padBase64(_ s: String) -> String {
        var cleaned = s.components(separatedBy: .whitespacesAndNewlines).joined()
        while cleaned.count % 4 != 0 { cleaned += "=" }
        return cleaned
    }

    static func decodeQuotedPrintable(_ s: String) -> Data {
        let src = Array(s.utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(src.count)
        var i = 0
        while i < src.count {
            let b = src[i]
            if b == UInt8(ascii: "=") {
                // Soft line break
                if i + 1 < src.count, src[i + 1] == 13 || src[i + 1] == 10 {
                    i += 1
                    if i < src.count, src[i] == 13 { i += 1 }
                    if i < src.count, src[i] == 10 { i += 1 }
                    continue
                }
                if i + 2 < src.count,
                   let v = UInt8(String(decoding: src[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                    bytes.append(v)
                    i += 3
                    continue
                }
            }
            bytes.append(b)
            i += 1
        }
        return Data(bytes)
    }

    static func parseInternalDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return f.date(from: s.trimmingCharacters(in: .whitespaces))
    }

    /// Finds the first TEXT/<subtype> leaf in a BODYSTRUCTURE, returning its section path, encoding and charset.
    static func findTextPart(_ value: IMAPValue, subtype: String, path: [Int] = []) -> (path: String, encoding: String, charset: String)? {
        guard case .list(let items) = value, let first = items.first else { return nil }
        if case .list = first {
            var partNumber = 1
            for item in items {
                guard case .list = item else { break }
                if let found = findTextPart(item, subtype: subtype, path: path + [partNumber]) { return found }
                partNumber += 1
            }
            return nil
        }
        guard items.count >= 6,
              (items[0].text ?? "").uppercased() == "TEXT",
              (items[1].text ?? "").uppercased() == subtype else { return nil }
        var charset = "utf-8"
        if case .list(let params) = items[2] {
            var i = 0
            while i + 1 < params.count {
                if (params[i].text ?? "").uppercased() == "CHARSET" { charset = params[i + 1].text ?? charset }
                i += 2
            }
        }
        let encoding = (items[5].text ?? "7BIT").uppercased()
        let section = path.isEmpty ? "1" : path.map(String.init).joined(separator: ".")
        return (section, encoding, charset)
    }

    static func snippet(from data: Data, encoding: String, charset: String, html: Bool) -> String {
        let decoded: Data
        switch encoding.uppercased() {
        case "BASE64":
            let cleaned = String(decoding: data, as: UTF8.self).components(separatedBy: .whitespacesAndNewlines).joined()
            let usable = String(cleaned.prefix(cleaned.count - cleaned.count % 4))
            decoded = Data(base64Encoded: usable) ?? Data()
        case "QUOTED-PRINTABLE":
            decoded = decodeQuotedPrintable(String(decoding: data, as: UTF8.self))
        default:
            decoded = data
        }
        var text = string(from: decoded, charset: charset)
        if html { text = stripHTML(text) }
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(">") }
        let joined = lines.joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{034F}", with: "")
            .replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespaces)
        return String(joined.prefix(240))
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "(?is)<(style|script|head|title)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?is)<(style|script|head)[^>]*>.*$", with: " ", options: .regularExpression) // truncated blocks
        s = s.replacingOccurrences(of: "(?is)<!--.*?-->", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>|</p>|</div>|</tr>|</h[1-6]>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]*$", with: " ", options: .regularExpression)
        let entities: [String: String] = [
            "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'",
            "&apos;": "'", "&zwnj;": "", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”",
            "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&copy;": "©", "&reg;": "®"
        ]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v, options: .caseInsensitive) }
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9a-fA-F]+);") {
            let ns = s as NSString
            var out = ""
            var cursor = 0
            for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let token = ns.substring(with: m.range(at: 1))
                let value = token.lowercased().hasPrefix("x") ? UInt32(token.dropFirst(), radix: 16) : UInt32(token)
                if let value, let scalar = Unicode.Scalar(value), value != 0x200B, value != 0x34F, value != 0x200C {
                    out.unicodeScalars.append(scalar)
                }
                cursor = m.range.location + m.range.length
            }
            out += ns.substring(from: cursor)
            s = out
        }
        return s
    }
}

// MARK: - Gmail operations

public enum GmailIMAP {
    static func parseFetch(_ raw: Data) -> [String: IMAPValue]? {
        guard let range = raw.range(of: Data(" FETCH ".utf8)) else { return nil }
        var parser = IMAPParser(raw, start: raw.distance(from: raw.startIndex, to: range.upperBound))
        guard case .list(let items)? = parser.parseValue() else { return nil }
        var dict: [String: IMAPValue] = [:]
        var i = 0
        while i + 1 < items.count {
            if case .atom(let key) = items[i] { dict[key.uppercased()] = items[i + 1] }
            i += 2
        }
        return dict
    }

    static func withSession<T: Sendable>(
        email: String,
        password: String,
        timeout: Double = 35,
        _ body: @escaping @Sendable (IMAPConnection) async throws -> T
    ) async throws -> T {
        let conn = IMAPConnection()
        do {
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask {
                    try await conn.open()
                    try await conn.login(email: email, password: password)
                    let result = try await body(conn)
                    await conn.logout()
                    return result
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    await conn.close()
                    throw IMAPError.timeout
                }
                guard let first = try await group.next() else { throw IMAPError.timeout }
                group.cancelAll()
                return first
            }
        } catch {
            await conn.close()
            throw error
        }
    }

    static func parseSearchUIDs(_ untagged: [Data]) -> [UInt32] {
        var uids: [UInt32] = []
        for line in untagged {
            let s = String(decoding: line, as: UTF8.self)
            guard s.hasPrefix("* SEARCH") else { continue }
            uids.append(contentsOf: s.dropFirst(8).split(separator: " ").compactMap { UInt32($0) })
        }
        uids.sort(by: >)
        return uids
    }

    static func parseAllMailMailbox(_ untagged: [Data]) -> String? {
        for line in untagged {
            let s = String(decoding: line, as: UTF8.self)
            guard s.hasPrefix("* LIST "), s.contains("\\All") else { continue }
            guard let closeParen = s.firstIndex(of: ")") else { continue }
            var rest = s[s.index(after: closeParen)...].trimmingCharacters(in: .whitespaces)
            // Skip hierarchy delimiter (quoted string like "/" or NIL)
            if rest.hasPrefix("\"") {
                rest.removeFirst()
                if let endDelim = rest.firstIndex(of: "\"") {
                    rest = rest[rest.index(after: endDelim)...].trimmingCharacters(in: .whitespaces)
                }
            } else if let sp = rest.firstIndex(of: " ") {
                rest = rest[rest.index(after: sp)...].trimmingCharacters(in: .whitespaces)
            }
            if rest.hasPrefix("\""), rest.hasSuffix("\""), rest.count >= 2 {
                rest = String(rest.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            if !rest.isEmpty { return rest }
        }
        return nil
    }

    static func buildGmailRawSearchCommand(query: String) -> String {
        let cleaned = query
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "UID SEARCH X-GM-RAW \(IMAPConnection.quote(cleaned))"
    }

    static func buildFallbackSearchCommand(query: String) -> String {
        let cleaned = query
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let q = IMAPConnection.quote(cleaned)
        return "UID SEARCH OR OR FROM \(q) SUBJECT \(q) BODY \(q)"
    }

    private static func fetchMessages(
        conn: IMAPConnection,
        uids: [UInt32],
        cachedSnippets: [UInt32: String],
        limit: Int
    ) async throws -> [MailMessage] {
        let wanted = Array(uids.prefix(limit))
        guard !wanted.isEmpty else { return [] }

        let set = wanted.map(String.init).joined(separator: ",")
        let fetch = try await conn.command("UID FETCH \(set) (UID FLAGS INTERNALDATE X-GM-THRID BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])")
        guard fetch.status == "OK" else { throw IMAPError.command(fetch.text) }

        var messages: [MailMessage] = []
        var textParts: [UInt32: (path: String, encoding: String, charset: String, html: Bool)] = [:]
        for line in fetch.untagged {
            guard let dict = GmailIMAP.parseFetch(line),
                  let uidText = dict["UID"]?.text,
                  let uid = UInt32(uidText) else { continue }
            let headerData = dict.first(where: { $0.key.hasPrefix("BODY[HEADER") })?.value.data ?? Data()
            let headers = MIMEDecoder.parseHeaders(headerData)
            let from = MIMEDecoder.parseFrom(headers["from"] ?? "")
            let subject = MIMEDecoder.decodeEncodedWords(headers["subject"] ?? "")
            let date = MIMEDecoder.parseInternalDate(dict["INTERNALDATE"]?.text ?? "") ?? Date()
            let thread = dict["X-GM-THRID"]?.text.flatMap { UInt64($0) }.map { String($0, radix: 16) } ?? ""
            var isSeen = false
            if case .list(let flagItems)? = dict["FLAGS"] {
                isSeen = flagItems.contains { ($0.text ?? "").caseInsensitiveCompare("\\Seen") == .orderedSame }
            }

            if let structure = dict["BODYSTRUCTURE"] {
                if let p = MIMEDecoder.findTextPart(structure, subtype: "PLAIN") {
                    textParts[uid] = (p.path, p.encoding, p.charset, false)
                } else if let p = MIMEDecoder.findTextPart(structure, subtype: "HTML") {
                    textParts[uid] = (p.path, p.encoding, p.charset, true)
                }
            }
            messages.append(
                MailMessage(
                    uid: uid,
                    fromName: from.name,
                    fromAddress: from.address,
                    subject: subject,
                    snippet: cachedSnippets[uid] ?? "",
                    date: date,
                    threadID: thread,
                    isUnread: !isSeen
                )
            )
        }

        // Fetch a short preview for messages we haven't seen before.
        for idx in messages.indices where cachedSnippets[messages[idx].uid] == nil {
            let uid = messages[idx].uid
            guard let part = textParts[uid] else { continue }
            let bytes = part.html ? 16000 : 3000
            let r = try await conn.command("UID FETCH \(uid) (BODY.PEEK[\(part.path)]<0.\(bytes)>)")
            guard r.status == "OK" else { continue }
            for line in r.untagged {
                guard let dict = GmailIMAP.parseFetch(line),
                      let body = dict.first(where: { $0.key.hasPrefix("BODY[") })?.value.data else { continue }
                messages[idx].snippet = MIMEDecoder.snippet(from: body, encoding: part.encoding, charset: part.charset, html: part.html)
            }
        }

        messages.sort { $0.uid > $1.uid }
        return messages
    }

    /// Fetches the newest unread INBOX messages (read-only; never changes flags).
    public static func fetchUnread(
        email: String,
        password: String,
        cachedSnippets: [UInt32: String],
        limit: Int = 25
    ) async throws -> GmailSyncResult {
        try await withSession(email: email, password: password) { conn in
            let examine = try await conn.command("EXAMINE INBOX")
            guard examine.status == "OK" else { throw IMAPError.command(examine.text) }
            var validity: UInt32 = 0
            for line in examine.untagged {
                let s = String(decoding: line, as: UTF8.self)
                if let r = s.range(of: "UIDVALIDITY ") {
                    validity = UInt32(s[r.upperBound...].prefix { $0.isNumber }) ?? 0
                }
            }

            let search = try await conn.command("UID SEARCH UNSEEN")
            guard search.status == "OK" else { throw IMAPError.command(search.text) }
            let uids = parseSearchUIDs(search.untagged)
            guard !uids.isEmpty else {
                return GmailSyncResult(uidValidity: validity, totalUnread: 0, maxUID: 0, messages: [])
            }

            let messages = try await fetchMessages(conn: conn, uids: uids, cachedSnippets: cachedSnippets, limit: limit)
            return GmailSyncResult(uidValidity: validity, totalUnread: uids.count, maxUID: uids.first ?? 0, messages: messages)
        }
    }

    /// Searches Gmail via IMAP (read-only) in the selected scope (Inbox or All Mail).
    public static func search(
        email: String,
        password: String,
        query: String,
        scope: MailSearchScope,
        cachedSnippets: [UInt32: String],
        limit: Int = 25
    ) async throws -> GmailSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return GmailSearchResult(scope: scope, query: "", totalMatches: 0, messages: [])
        }
        return try await withSession(email: email, password: password) { conn in
            let mailbox: String
            switch scope {
            case .inbox:
                mailbox = "INBOX"
            case .allMail:
                let list = try await conn.command("LIST \"\" \"*\"")
                if list.status == "OK", let detected = parseAllMailMailbox(list.untagged) {
                    mailbox = detected
                } else {
                    mailbox = "[Gmail]/All Mail"
                }
            }

            let examine = try await conn.command("EXAMINE \(IMAPConnection.quote(mailbox))")
            guard examine.status == "OK" else { throw IMAPError.command(examine.text) }

            var searchResp = try await conn.command(buildGmailRawSearchCommand(query: trimmed))
            if searchResp.status != "OK" {
                searchResp = try await conn.command(buildFallbackSearchCommand(query: trimmed))
            }
            guard searchResp.status == "OK" else { throw IMAPError.command(searchResp.text) }

            let uids = parseSearchUIDs(searchResp.untagged)
            guard !uids.isEmpty else {
                return GmailSearchResult(scope: scope, query: trimmed, totalMatches: 0, messages: [])
            }
            let messages = try await fetchMessages(conn: conn, uids: uids, cachedSnippets: cachedSnippets, limit: limit)
            return GmailSearchResult(scope: scope, query: trimmed, totalMatches: uids.count, messages: messages)
        }
    }

    /// Marks a message read, or archives it (removes the Inbox label, Gmail-style).
    public static func update(email: String, password: String, uid: UInt32, archive: Bool) async throws {
        _ = try await withSession(email: email, password: password) { conn -> Bool in
            let select = try await conn.command("SELECT INBOX")
            guard select.status == "OK" else { throw IMAPError.command(select.text) }
            let cmd = archive
                ? "UID STORE \(uid) -X-GM-LABELS (\\Inbox)"
                : "UID STORE \(uid) +FLAGS.SILENT (\\Seen)"
            let r = try await conn.command(cmd)
            guard r.status == "OK" else { throw IMAPError.command(r.text) }
            return true
        }
    }
}
