import AppKit
import CryptoKit
import Foundation
import Network

// MARK: - Loopback HTTP API Server (127.0.0.1 only)

@MainActor
public final class LocalAPIServer: ObservableObject {
    public static let shared = LocalAPIServer()

    @Published public private(set) var isListening: Bool = false
    @Published public private(set) var listeningPort: UInt16 = 0
    @Published public private(set) var lastError: String?

    private var listener: NWListener?

    public init() {}

    public func startIfEnabled() {
        stop()
        guard AppSettings.shared.localAPIEnabled else { return }
        let requestedPort = UInt16(clamping: max(1024, min(65535, AppSettings.shared.localAPIPort)))
        start(port: requestedPort)
    }

    public func start(port: UInt16) {
        stop()
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
            let nwListener = try NWListener(using: params)
            nwListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:
                        self?.isListening = true
                        self?.listeningPort = nwListener.port?.rawValue ?? port
                        self?.lastError = nil
                    case .failed(let err):
                        self?.isListening = false
                        self?.lastError = err.localizedDescription
                    case .cancelled:
                        self?.isListening = false
                    default:
                        break
                    }
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .global(qos: .userInitiated))
                self?.receiveHTTPRequest(on: conn)
            }
            nwListener.start(queue: .global(qos: .userInitiated))
            self.listener = nwListener
        } catch {
            self.isListening = false
            self.lastError = error.localizedDescription
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isListening = false
    }

    nonisolated private func receiveHTTPRequest(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else {
                conn.cancel()
                return
            }
            Task { @MainActor in
                let response = await self.handleRawHTTP(data)
                conn.send(content: response, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
    }

    private func handleRawHTTP(_ data: Data) async -> Data {
        guard let raw = String(data: data, encoding: .utf8) else {
            return makeHTTPResponse(status: 400, json: ["error": "invalid utf8 request"])
        }
        let sections = raw.components(separatedBy: "\r\n\r\n")
        let headerLines = (sections.first ?? "").components(separatedBy: "\r\n")
        guard let reqLine = headerLines.first else {
            return makeHTTPResponse(status: 400, json: ["error": "empty request"])
        }
        let reqParts = reqLine.split(separator: " ").map(String.init)
        guard reqParts.count >= 2 else {
            return makeHTTPResponse(status: 400, json: ["error": "malformed request line"])
        }
        let method = reqParts[0].uppercased()
        let fullPath = reqParts[1]
        let path = fullPath.split(separator: "?").first.map(String.init) ?? fullPath

        var headers: [String: String] = [:]
        for line in headerLines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        // Unauthenticated health probe for loopback diagnostics
        if method == "GET" && path == "/v1/health" {
            return makeHTTPResponse(status: 200, json: ["ok": true, "app": "NotchBox", "version": "1.0.0"])
        }

        // Bearer token verification (constant-time byte comparison)
        let expectedToken = AppSettings.shared.localAPIToken
        let authHeader = headers["authorization"] ?? ""
        let suppliedToken = authHeader.hasPrefix("Bearer ") ? String(authHeader.dropFirst(7)).trimmingCharacters(in: .whitespaces) : ""
        guard Self.constantTimeEquals(suppliedToken, expectedToken) else {
            return makeHTTPResponse(status: 401, json: ["error": "missing or invalid Bearer token"])
        }

        let bodyStr = sections.dropFirst().joined(separator: "\r\n\r\n")
        let bodyJSON: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(bodyStr.utf8)) as? [String: Any]) ?? [:]

        switch (method, path) {
        case ("GET", "/v1/stats"):
            SystemStatsMonitor.shared.sampleNow()
            return makeHTTPResponse(status: 200, json: SystemStatsMonitor.shared.snapshotJSON())

        case ("POST", "/v1/notice"):
            guard let title = bodyJSON["title"] as? String, !title.isEmpty else {
                return makeHTTPResponse(status: 400, json: ["error": "title is required"])
            }
            let subtitle = bodyJSON["subtitle"] as? String
            let color = (bodyJSON["color"] as? String) ?? "blue"
            NoticeCenter.shared.post(
                NotchNotice(title: title, subtitle: subtitle, symbolName: "terminal.fill", colorName: color, source: "LocalAPI")
            )
            return makeHTTPResponse(status: 200, json: ["ok": true])

        case ("POST", "/v1/activity"):
            guard let id = bodyJSON["id"] as? String, !id.isEmpty else {
                return makeHTTPResponse(status: 400, json: ["error": "id is required"])
            }
            let label = (bodyJSON["label"] as? String) ?? id
            let trailing: LiveActivityItem.Trailing
            if let prog = (bodyJSON["progress"] as? Double) ?? (bodyJSON["progress"] as? Int).map(Double.init) {
                trailing = .progress(max(0, min(1, prog / 100.0)))
            } else if let text = bodyJSON["text"] as? String {
                trailing = .text(text)
            } else {
                trailing = .badge("LIVE")
            }
            let ttl = max(10, min(86_400, (bodyJSON["ttl"] as? Double) ?? 900))
            LiveActivityCenter.shared.upsert(
                LiveActivityItem(
                    id: "api.\(id)",
                    label: label,
                    symbolName: "bolt.horizontal.circle.fill",
                    trailing: trailing,
                    targetTab: .home,
                    priority: 75,
                    expiresAt: Date().addingTimeInterval(ttl)
                )
            )
            return makeHTTPResponse(status: 200, json: ["ok": true, "id": id])

        case ("DELETE", _) where path.hasPrefix("/v1/activity/"):
            let id = String(path.dropFirst("/v1/activity/".count))
            LiveActivityCenter.shared.remove(id: "api.\(id)")
            return makeHTTPResponse(status: 200, json: ["ok": true, "removed": id])

        case ("POST", "/v1/timer"):
            let minutes = (bodyJSON["minutes"] as? Int) ?? 25
            TimerStore.shared.startCountdown(minutes: max(1, minutes))
            return makeHTTPResponse(status: 200, json: ["ok": true, "minutes": max(1, minutes)])

        case ("POST", "/v1/todo"):
            guard let text = bodyJSON["text"] as? String, let item = TodosStore.shared.add(text) else {
                return makeHTTPResponse(status: 400, json: ["error": "text is required"])
            }
            return makeHTTPResponse(status: 200, json: ["ok": true, "id": item.id.uuidString, "text": item.text])

        case ("GET", "/v1/todos"):
            let list = TodosStore.shared.items.map { ["id": $0.id.uuidString, "text": $0.text, "done": $0.isDone] as [String: Any] }
            return makeHTTPResponse(status: 200, json: ["todos": list])

        case ("POST", "/v1/clipboard"):
            guard let text = bodyJSON["text"] as? String else {
                return makeHTTPResponse(status: 400, json: ["error": "text is required"])
            }
            ClipboardStore.shared.copyText(text)
            return makeHTTPResponse(status: 200, json: ["ok": true])

        case ("POST", "/v1/shelf"):
            guard let paths = bodyJSON["paths"] as? [String], !paths.isEmpty else {
                return makeHTTPResponse(status: 400, json: ["error": "paths array is required"])
            }
            let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else {
                return makeHTTPResponse(status: 400, json: ["error": "paths must list existing files"])
            }
            ShelfStore.shared.addURLs(urls)
            return makeHTTPResponse(status: 200, json: ["ok": true, "added": urls.count])

        case ("POST", "/v1/open"):
            let tabRaw = (bodyJSON["tab"] as? String) ?? "home"
            let tab = NotchTab(rawValue: tabRaw.lowercased()) ?? .home
            NotchViewModel.shared.open(tab: tab, sticky: true)
            return makeHTTPResponse(status: 200, json: ["ok": true, "tab": tab.rawValue])

        default:
            return makeHTTPResponse(status: 404, json: ["error": "unknown endpoint or method"])
        }
    }

    private func makeHTTPResponse(status: Int, json: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data("{}".utf8)
        let statusText: String
        switch status {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 401: statusText = "Unauthorized"
        case 404: statusText = "Not Found"
        default: statusText = "Error"
        }
        var header = "HTTP/1.1 \(status) \(statusText)\r\n"
        header += "Content-Type: application/json\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(body)
        return out
    }

    nonisolated public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard !aBytes.isEmpty, aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    public static func cliScriptContents(domain: String = "com.notchbox.app") -> String {
        return """
        #!/bin/sh
        # notchbox: Control NotchBox from Terminal via loopback HTTP API (127.0.0.1)
        DOMAIN="\(domain)"
        PORT="${NOTCHBOX_PORT:-$(defaults read "$DOMAIN" notchbox.localAPIPort 2>/dev/null || echo 52526)}"
        TOKEN="${NOTCHBOX_TOKEN:-$(defaults read "$DOMAIN" notchbox.localAPIToken 2>/dev/null)}"
        esc() { printf '%s' "$1" | sed -e 's/\\\\/\\\\\\\\/g' -e 's/"/\\\\"/g' | tr '\\n\\t' '  '; }
        api() { curl -sS -m 5 -X "$1" "http://127.0.0.1:$PORT$2" -H "Authorization: Bearer $TOKEN" ${3:+-H "Content-Type: application/json" -d "$3"}; echo; }
        case "$1" in
          health)     curl -sS -m 5 "http://127.0.0.1:$PORT/v1/health"; echo ;;
          notify|n)   api POST /v1/notice "{\\"title\\":\\"$(esc "$2")\\",\\"subtitle\\":\\"$(esc "$3")\\",\\"color\\":\\"${4:-blue}\\"}" ;;
          progress)   api POST /v1/activity "{\\"id\\":\\"$(esc "$2")\\",\\"progress\\":${3:-50},\\"label\\":\\"$(esc "${4:-$2}")\\"}" ;;
          status)     api POST /v1/activity "{\\"id\\":\\"$(esc "$2")\\",\\"text\\":\\"$(esc "$3")\\",\\"label\\":\\"$(esc "${4:-$2}")\\"}" ;;
          done)       api DELETE "/v1/activity/$2" ;;
          timer)      api POST /v1/timer "{\\"minutes\\":${2:-25}}" ;;
          todo)       api POST /v1/todo "{\\"text\\":\\"$(esc "$2")\\"}" ;;
          todos)      api GET /v1/todos ;;
          copy)       api POST /v1/clipboard "{\\"text\\":\\"$(esc "$2")\\"}" ;;
          shelf)      shift; list=""; for f in "$@"; do p=$(cd "$(dirname "$f")" && pwd)/$(basename "$f"); list="$list\\"$(esc "$p")\\","; done
                      api POST /v1/shelf "{\\"paths\\":[${list%,}]}" ;;
          stats)      api GET /v1/stats ;;
          open)       api POST /v1/open "{\\"tab\\":\\"${2:-home}\\"}" ;;
          run)        shift; start=$(date +%s); "$@"; code=$?; took=$(( $(date +%s) - start ))
                      if [ $code -eq 0 ]; then t="Finished in ${took}s"; c="green"; else t="Failed (exit $code) after ${took}s"; c="red"; fi
                      api POST /v1/notice "{\\"title\\":\\"$t\\",\\"subtitle\\":\\"$(esc "$*")\\",\\"color\\":\\"$c\\"}" >/dev/null
                      exit $code ;;
          *) cat <<'HELP'
        notchbox stats                            CPU, memory, disk, battery, network as JSON
        notchbox notify "Title" ["subtitle"]      Show a toast banner in the notch
        notchbox progress <id> <0-100> ["label"]  Show live progress pill in closed notch
        notchbox status <id> "text" ["label"]     Show live status pill in closed notch
        notchbox done <id>                        Remove live activity pill
        notchbox timer [minutes]                  Start countdown timer
        notchbox todo "text" | notchbox todos     Add or list to-dos
        notchbox copy "text"                      Copy text into clipboard & history
        notchbox shelf <files...>                 Add files onto the NotchBox Shelf
        notchbox open [tab]                       Open a notch tab (home, files, stats, claude...)
        notchbox run <command...>                 Run command and post pass/fail duration notice
        HELP
          ;;
        esac
        """
    }

    @discardableResult
    public func installCLIScript() -> Result<String, Error> {
        let candidates = [
            "/opt/homebrew/bin/notchbox",
            "/usr/local/bin/notchbox",
            (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/notchbox")
        ]
        let domain = Bundle.main.bundleIdentifier ?? "com.notchbox.app"
        let script = Self.cliScriptContents(domain: domain)

        for target in candidates {
            let dir = (target as NSString).deletingLastPathComponent
            if !FileManager.default.fileExists(atPath: dir) {
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            }
            if FileManager.default.isWritableFile(atPath: dir) {
                do {
                    try script.write(toFile: target, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target)
                    return .success(target)
                } catch {
                    continue
                }
            }
        }
        return .failure(NSError(domain: "NotchBox", code: 1, userInfo: [NSLocalizedDescriptionKey: "No writable bin directory found."]))
    }
}

// MARK: - URL Scheme Router (notchbox://...)

@MainActor
public enum URLSchemeRouter {
    public static func handle(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "notchbox" else { return false }
        let host = (url.host ?? "").lowercased()
        let pathPart = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name.lowercased(), v)
        })

        switch host {
        case "open":
            let tab = NotchTab(rawValue: pathPart) ?? .home
            NotchViewModel.shared.open(tab: tab, sticky: true)
            return true

        case "timer":
            let mins = Int(query["minutes"] ?? "25") ?? 25
            TimerStore.shared.startCountdown(minutes: max(1, mins))
            return true

        case "focus":
            TimerStore.shared.startPomodoro()
            return true

        case "todo":
            if let text = query["text"], !text.isEmpty {
                TodosStore.shared.add(text)
                NoticeCenter.shared.post(NotchNotice(title: "To-do added", subtitle: text, symbolName: "checklist", colorName: "green", source: "URL"))
                return true
            }
            return false

        case "note":
            if let text = query["text"], !text.isEmpty {
                NotesStore.shared.createNote(initialText: text)
                NoticeCenter.shared.post(NotchNotice(title: "Note saved", subtitle: text, symbolName: "note.text", colorName: "blue", source: "URL"))
                return true
            }
            return false

        case "keepawake":
            let mins = query["minutes"].flatMap(Int.init)
            TimerStore.shared.setKeepAwake(enabled: true, minutes: mins)
            return true

        case "mic":
            guard confirmExternalAction("toggle your microphone mute state") else { return false }
            AudioDeviceManager.shared.toggleMicMute()
            return true

        case "capture":
            guard confirmExternalAction("capture your screen (\(pathPart.isEmpty ? "area" : pathPart))") else { return false }
            let mode: CaptureManager.Mode
            switch pathPart {
            case "window": mode = .window
            case "screen", "fullscreen": mode = .fullscreen
            case "text", "ocr": mode = .ocrText
            default: mode = .area
            }
            CaptureManager.shared.capture(mode)
            return true

        case "run":
            guard let actionRaw = query["action"],
                  let action = FileToolAction(rawValue: actionRaw),
                  let path = query["path"] else { return false }
            guard confirmExternalAction("run \(action.title) on \(path)") else { return false }
            let fileURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            Task {
                await FileToolsStore.shared.run(action: action, inputs: [fileURL])
            }
            return true

        default:
            return false
        }
    }

    private static func confirmExternalAction(_ description: String) -> Bool {
        if AppSettings.shared.allowURLActionsWithoutPrompt { return true }
        let alert = NSAlert()
        alert.messageText = "Allow notchbox:// link?"
        alert.informativeText = "An external notchbox:// link wants to \(description)."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Always allow notchbox:// links without asking"
        NSApp.activate(ignoringOtherApps: true)
        let resp = alert.runModal()
        if alert.suppressionButton?.state == .on {
            AppSettings.shared.allowURLActionsWithoutPrompt = true
        }
        return resp == .alertFirstButtonReturn
    }
}

// MARK: - Command Palette Inline Math, Unit, Emoji & DevTools Evaluator

public enum PaletteEvaluator {
    public struct QuickAnswer: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let title: String
        public let subtitle: String
        public let copyValue: String
        public let symbolName: String
    }

    public static func evaluate(_ rawQuery: String) -> [QuickAnswer] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var results: [QuickAnswer] = []

        // 1. Emoji lookup (:fire, :rocket, etc.)
        if q.hasPrefix(":") && q.count >= 2 {
            let key = String(q.dropFirst()).lowercased()
            let catalog: [(String, String)] = [
                ("fire", "🔥"), ("rocket", "🚀"), ("sparkles", "✨"), ("check", "✅"),
                ("warning", "⚠️"), ("heart", "❤️"), ("thumbsup", "👍"), ("party", "🎉"),
                ("eyes", "👀"), ("star", "⭐"), ("bolt", "⚡"), ("bug", "🐛"),
                ("lock", "🔒"), ("coffee", "☕"), ("brain", "🧠"), ("wave", "👋")
            ]
            for (name, emoji) in catalog where name.contains(key) {
                results.append(QuickAnswer(title: "\(emoji)  :\(name):", subtitle: "Press Return to copy emoji", copyValue: emoji, symbolName: "face.smiling"))
            }
            return results
        }

        // 2. Unit conversion ("5 km in mi", "100 f in c", "72 kg in lb", "2048 mb in gb")
        if let unitAns = evaluateUnitConversion(q) {
            results.append(unitAns)
        }

        // 3. Arithmetic expression ("12*7", "(1024*64)/8", "2^10")
        if let mathAns = evaluateMath(q) {
            results.append(mathAns)
        }

        // 4. DevTools keywords
        let lower = q.lowercased()
        if "uuid".contains(lower) || lower.contains("uuid") {
            let u = UUID().uuidString.lowercased()
            results.append(QuickAnswer(title: u, subtitle: "New UUID v4 · Return copies", copyValue: u, symbolName: "number.square"))
        }
        if lower.contains("epoch") || lower.contains("unix") || lower == "now" {
            let sec = String(Int(Date().timeIntervalSince1970))
            let iso = ISO8601DateFormatter().string(from: Date())
            results.append(QuickAnswer(title: sec, subtitle: "Unix Epoch Seconds · Return copies", copyValue: sec, symbolName: "clock"))
            results.append(QuickAnswer(title: iso, subtitle: "UTC ISO-8601 Timestamp · Return copies", copyValue: iso, symbolName: "globe"))
        }
        if lower.hasPrefix("sha256 ") {
            let payload = String(q.dropFirst(7))
            let digest = SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
            results.append(QuickAnswer(title: digest, subtitle: "SHA-256 of '\(payload)'", copyValue: digest, symbolName: "lock.shield"))
        }

        return results
    }

    public static func evaluateUnitConversion(_ query: String) -> QuickAnswer? {
        let pattern = #"^(-?[0-9]+(?:\.[0-9]+)?)\s*([a-zA-Z°]+)\s+(?:in|to)\s+([a-zA-Z°]+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)),
              let valRange = Range(match.range(at: 1), in: query),
              let fromRange = Range(match.range(at: 2), in: query),
              let toRange = Range(match.range(at: 3), in: query),
              let val = Double(query[valRange]) else { return nil }

        let from = query[fromRange].lowercased()
        let to = query[toRange].lowercased()

        let converted: Double?
        switch (from, to) {
        case ("km", "mi"): converted = val * 0.621371
        case ("mi", "km"): converted = val * 1.60934
        case ("m", "ft"): converted = val * 3.28084
        case ("ft", "m"): converted = val / 3.28084
        case ("kg", "lb"), ("kg", "lbs"): converted = val * 2.20462
        case ("lb", "kg"), ("lbs", "kg"): converted = val / 2.20462
        case ("c", "f"), ("°c", "°f"): converted = val * 9.0 / 5.0 + 32.0
        case ("f", "c"), ("°f", "°c"): converted = (val - 32.0) * 5.0 / 9.0
        case ("mb", "gb"): converted = val / 1024.0
        case ("gb", "mb"): converted = val * 1024.0
        case ("gb", "tb"): converted = val / 1024.0
        case ("tb", "gb"): converted = val * 1024.0
        default: converted = nil
        }

        guard let out = converted else { return nil }
        let formatted = String(format: "%.2f %@", out, to.uppercased())
        return QuickAnswer(title: formatted, subtitle: "\(val) \(from.uppercased()) → \(to.uppercased()) · Return copies", copyValue: formatted, symbolName: "arrow.left.arrow.right")
    }

    public static func evaluateMath(_ query: String) -> QuickAnswer? {
        let allowed = CharacterSet(charactersIn: "0123456789.+-*/() ")
        guard query.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              query.contains(where: { "+-*/".contains($0) }),
              query.contains(where: \.isNumber) else { return nil }

        // Safe recursive-descent arithmetic parser (never NSExpression ObjC exception crash)
        var parser = SafeMathParser(query)
        guard let result = parser.parseExpression(), parser.isAtEnd, result.isFinite else { return nil }
        let formatted = result.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", result) : String(format: "%.4f", result)
        return QuickAnswer(title: "= \(formatted)", subtitle: "\(query) · Return copies result", copyValue: formatted, symbolName: "equal.circle.fill")
    }
}

private struct SafeMathParser {
    private let chars: [Character]
    private var idx: Int = 0

    init(_ input: String) {
        self.chars = Array(input.filter { !$0.isWhitespace })
    }

    var isAtEnd: Bool { idx == chars.count }

    mutating func parseExpression() -> Double? {
        guard var lhs = parseTerm() else { return nil }
        while idx < chars.count && (chars[idx] == "+" || chars[idx] == "-") {
            let op = chars[idx]
            idx += 1
            guard let rhs = parseTerm() else { return nil }
            lhs = (op == "+") ? (lhs + rhs) : (lhs - rhs)
        }
        return lhs
    }

    private mutating func parseTerm() -> Double? {
        guard var lhs = parseFactor() else { return nil }
        while idx < chars.count && (chars[idx] == "*" || chars[idx] == "/") {
            let op = chars[idx]
            idx += 1
            guard let rhs = parseFactor() else { return nil }
            if op == "/" && rhs == 0 { return nil }
            lhs = (op == "*") ? (lhs * rhs) : (lhs / rhs)
        }
        return lhs
    }

    private mutating func parseFactor() -> Double? {
        guard idx < chars.count else { return nil }
        if chars[idx] == "-" {
            idx += 1
            return parseFactor().map { -$0 }
        }
        if chars[idx] == "(" {
            idx += 1
            guard let inner = parseExpression(), idx < chars.count, chars[idx] == ")" else { return nil }
            idx += 1
            return inner
        }
        let start = idx
        var dotCount = 0
        while idx < chars.count && (chars[idx].isNumber || chars[idx] == ".") {
            if chars[idx] == "." { dotCount += 1 }
            idx += 1
        }
        guard idx > start, dotCount <= 1 else { return nil }
        return Double(String(chars[start..<idx]))
    }
}
