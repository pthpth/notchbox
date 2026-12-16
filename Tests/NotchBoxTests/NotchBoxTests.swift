import AppKit
import PDFKit
import SwiftUI
import XCTest
@testable import NotchBoxCore

final class NotchBoxTests: XCTestCase {

    func testNotchShapeAndShakeDetector() {
        let shape = NotchShape(topCornerRadius: 12, bottomCornerRadius: 20)
        let path = shape.path(in: CGRect(x: 0, y: 0, width: 640, height: 380))
        XCTAssertFalse(path.isEmpty)
        XCTAssertEqual(path.boundingRect.width, 640, accuracy: 1.0)

        var detector = ShakeDetector()
        let xs: [CGFloat] = [100, 150, 90, 160, 85, 165]
        var fired = false
        for (i, x) in xs.enumerated() {
            if detector.addSample(point: CGPoint(x: x, y: 500), timestamp: 100.0 + Double(i) * 0.06) {
                fired = true
            }
        }
        XCTAssertTrue(fired, "Horizontal shake oscillation should trigger Shelf auto-open")
    }

    func testPaletteEvaluatorMathUnitsEmojiAndHash() {
        let math = PaletteEvaluator.evaluateMath("(1024 * 64) / 8 + 12")
        XCTAssertEqual(math?.copyValue, "8204")

        let kmToMi = PaletteEvaluator.evaluateUnitConversion("10 km in mi")
        XCTAssertEqual(kmToMi?.copyValue, "6.21 MI")

        let fToC = PaletteEvaluator.evaluateUnitConversion("212 f in c")
        XCTAssertEqual(fToC?.copyValue, "100.00 C")

        let emoji = PaletteEvaluator.evaluate(":rocket")
        XCTAssertEqual(emoji.first?.copyValue, "🚀")

        let sha = PaletteEvaluator.evaluate("sha256 notchbox")
        XCTAssertEqual(sha.first?.copyValue.count, 64)
    }

    func testTextTransformsAndSnippets() {
        XCTAssertEqual(TextTransformKind.camelCase.apply(to: "hello notch world"), "helloNotchWorld")
        XCTAssertEqual(TextTransformKind.snakeCase.apply(to: "Hello Notch World"), "hello_notch_world")
        XCTAssertEqual(TextTransformKind.deduplicateLines.apply(to: "a\nb\na\nc"), "a\nb\nc")

        let b64 = TextTransformKind.base64Encode.apply(to: "NotchBox-1.0")
        XCTAssertEqual(TextTransformKind.base64Decode.apply(to: b64), "NotchBox-1.0")

        let snip = TextSnippet(title: "Test", keyword: "!t", body: "Copied: {clipboard} on {date}")
        let expanded = snip.expanded(clipboardText: "hello")
        XCTAssertTrue(expanded.hasPrefix("Copied: hello on "))
    }

    func testFileToolsImageQRPDFArchiveAndBatchRename() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchBoxTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. Create a real QR code PNG image
        guard let qrImg = FileToolsEngine.generateQRCodeImage(from: "https://notchbox.local/hello", pixels: 400),
              let tiff = qrImg.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Could not synthesize test QR PNG")
            return
        }
        let imgURL = tmp.appendingPathComponent("sample.png")
        try pngData.write(to: imgURL)

        // Scan QR back via Vision
        let qrRes = try await FileToolsEngine.execute(action: .scanQR, inputs: [imgURL], outputFolder: tmp)
        let qrTxt = try String(contentsOf: qrRes.outputs[0], encoding: .utf8)
        XCTAssertTrue(qrTxt.contains("https://notchbox.local/hello"))

        // Convert to JPEG, Resize 50%, Strip Metadata, Make ICNS
        var cfg = FileToolConfig()
        cfg.resizeScalePercent = 50
        let jpgRes = try await FileToolsEngine.execute(action: .convertJPEG, inputs: [imgURL], config: cfg, outputFolder: tmp)
        XCTAssertTrue(FileManager.default.fileExists(atPath: jpgRes.outputs[0].path))

        let resizeRes = try await FileToolsEngine.execute(action: .resizeImage, inputs: [imgURL], config: cfg, outputFolder: tmp)
        let (resizedCG, _) = try FileToolsEngine.loadCGImage(resizeRes.outputs[0])
        XCTAssertEqual(resizedCG.width, 200)

        let icnsRes = try await FileToolsEngine.execute(action: .makeICNS, inputs: [imgURL], outputFolder: tmp)
        XCTAssertEqual(icnsRes.outputs[0].pathExtension, "icns")

        // 2. Merge 2 images into a 2-page PDF, Watermark, Page Numbers, Split page 2, Render PNGs
        let pdfMerge = try await FileToolsEngine.execute(action: .mergePDF, inputs: [imgURL, jpgRes.outputs[0]], outputFolder: tmp)
        let mergedDoc = PDFDocument(url: pdfMerge.outputs[0])
        XCTAssertEqual(mergedDoc?.pageCount, 2)

        let numbered = try await FileToolsEngine.execute(action: .pageNumbersPDF, inputs: [pdfMerge.outputs[0]], outputFolder: tmp)
        XCTAssertEqual(PDFDocument(url: numbered.outputs[0])?.pageCount, 2)

        cfg.pdfSplitRanges = "2"
        let splitRes = try await FileToolsEngine.execute(action: .splitPDF, inputs: [pdfMerge.outputs[0]], config: cfg, outputFolder: tmp)
        XCTAssertEqual(PDFDocument(url: splitRes.outputs[0])?.pageCount, 1)

        // 3. Zip & Unzip
        let zipRes = try await FileToolsEngine.execute(action: .zipFiles, inputs: [imgURL, pdfMerge.outputs[0]], outputFolder: tmp)
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipRes.outputs[0].path))
        let unzipRes = try await FileToolsEngine.execute(action: .unzipArchive, inputs: [zipRes.outputs[0]], outputFolder: tmp)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unzipRes.outputs[0].path))

        // 4. Batch Rename
        let rFile = tmp.appendingPathComponent("raw.txt")
        try "hello".write(to: rFile, atomically: true, encoding: .utf8)
        cfg.renamePrefix = "doc"
        cfg.renameStartIndex = 7
        let renRes = try await FileToolsEngine.execute(action: .batchRename, inputs: [rFile], config: cfg)
        XCTAssertEqual(renRes.outputs.first?.lastPathComponent, "doc-007.txt")
    }

    func testConstantTimeTokenComparison() {
        XCTAssertTrue(LocalAPIServer.constantTimeEquals("secret-token-123", "secret-token-123"))
        XCTAssertFalse(LocalAPIServer.constantTimeEquals("secret-token-123", "secret-token-124"))
        XCTAssertFalse(LocalAPIServer.constantTimeEquals("", ""))
    }

    func testGmailIMAPParserAndMIMEDecoder() {
        // 1. Trailing literal length
        XCTAssertEqual(IMAPConnection.trailingLiteralLength(Data("* 1 FETCH (BODY[HEADER] {142}".utf8)), 142)
        XCTAssertNil(IMAPConnection.trailingLiteralLength(Data("A001 OK Success".utf8)))

        // 2. IMAP value parser with nested lists, quoted strings, and literals
        let raw = Data("(UID 9012 X-GM-THRID 1812345678901234567 BODYSTRUCTURE ((\"TEXT\" \"PLAIN\" (\"CHARSET\" \"UTF-8\") NIL NIL \"QUOTED-PRINTABLE\" 120 4) (\"TEXT\" \"HTML\" (\"CHARSET\" \"UTF-8\") NIL NIL \"BASE64\" 450 8) \"ALTERNATIVE\"))".utf8)
        var parser = IMAPParser(raw)
        guard case .list(let items)? = parser.parseValue() else {
            XCTFail("Expected IMAP list")
            return
        }
        XCTAssertEqual(items[0].text, "UID")
        XCTAssertEqual(items[1].text, "9012")
        let bodyStruct = items[5]
        let plainPart = MIMEDecoder.findTextPart(bodyStruct, subtype: "PLAIN")
        XCTAssertEqual(plainPart?.path, "1")
        XCTAssertEqual(plainPart?.encoding, "QUOTED-PRINTABLE")
        XCTAssertEqual(plainPart?.charset, "UTF-8")

        let htmlPart = MIMEDecoder.findTextPart(bodyStruct, subtype: "HTML")
        XCTAssertEqual(htmlPart?.path, "2")
        XCTAssertEqual(htmlPart?.encoding, "BASE64")

        // 3. RFC 2047 encoded words (Base64 + Q-encoding)
        let b64Subject = "=?UTF-8?B?SGVsbG8gTm90Y2hCb3g=?="
        XCTAssertEqual(MIMEDecoder.decodeEncodedWords(b64Subject), "Hello NotchBox")

        let qSubject = "=?UTF-8?Q?Deploy_succeeded=21?="
        XCTAssertEqual(MIMEDecoder.decodeEncodedWords(qSubject), "Deploy succeeded!")

        // 4. From header parsing
        let parsedFrom = MIMEDecoder.parseFrom("\"GitHub Actions\" <notifications@github.com>")
        XCTAssertEqual(parsedFrom.name, "GitHub Actions")
        XCTAssertEqual(parsedFrom.address, "notifications@github.com")

        // 5. Quoted-printable + HTML snippet extraction
        let htmlBody = Data("<html><body><style>.x{display:none}</style><p>Hello <b>world</b> &amp; welcome!</p></body></html>".utf8)
        let snip = MIMEDecoder.snippet(from: htmlBody, encoding: "7BIT", charset: "utf-8", html: true)
        XCTAssertEqual(snip, "Hello world & welcome!")

        // 6. Active NotchTab list is pruned to the 8 kept tabs
        XCTAssertEqual(NotchTab.allCases, [.home, .mail, .shelf, .clipboard, .timer, .sound, .calendar, .stats])
    }

    func testGmailIMAPSearchHelpers() {
        // 1. Search UID parsing (sorted newest first)
        let untagged = [Data("* SEARCH 12 45 9 102".utf8)]
        XCTAssertEqual(GmailIMAP.parseSearchUIDs(untagged), [102, 45, 12, 9])

        // 2. All Mail mailbox detection via LIST \All special-use attribute
        let listLines = [
            Data("* LIST (\\HasNoChildren) \"/\" \"INBOX\"".utf8),
            Data("* LIST (\\All \\HasNoChildren) \"/\" \"[Gmail]/All Mail\"".utf8),
            Data("* LIST (\\Sent \\HasNoChildren) \"/\" \"[Gmail]/Sent Mail\"".utf8)
        ]
        XCTAssertEqual(GmailIMAP.parseAllMailMailbox(listLines), "[Gmail]/All Mail")

        let localizedList = [
            Data("* LIST (\\All \\HasNoChildren) \"/\" \"[Google Mail]/All Mail\"".utf8)
        ]
        XCTAssertEqual(GmailIMAP.parseAllMailMailbox(localizedList), "[Google Mail]/All Mail")

        // 3. X-GM-RAW and fallback search command escaping
        let rawCmd = GmailIMAP.buildGmailRawSearchCommand(query: "from:alex \"invoice\"\n")
        XCTAssertEqual(rawCmd, "UID SEARCH X-GM-RAW \"from:alex \\\"invoice\\\"\"")

        let fallbackCmd = GmailIMAP.buildFallbackSearchCommand(query: "receipt")
        XCTAssertEqual(fallbackCmd, "UID SEARCH OR OR FROM \"receipt\" SUBJECT \"receipt\" BODY \"receipt\"")
    }

    @MainActor
    func testGmailStoreSearchStatesAndScopes() async {
        let store = GmailStore()
        store.account = "tester@example.com"
        store.passwordOverride = "dummy-test-token"

        // 1. Successful search in All Mail scope
        final class CaptureBox: @unchecked Sendable {
            var scope: MailSearchScope?
            var query: String?
        }
        let box = CaptureBox()
        store.searchRunner = { _, _, query, scope, _, _ in
            box.scope = scope
            box.query = query
            return GmailSearchResult(
                scope: scope,
                query: query,
                totalMatches: 2,
                messages: [
                    MailMessage(uid: 501, fromName: "Billing", fromAddress: "billing@example.com", subject: "Monthly invoice", snippet: "Your statement for December is ready to review.", date: Date(), threadID: "abc1", isUnread: false),
                    MailMessage(uid: 500, fromName: "Support", fromAddress: "help@example.com", subject: "Invoice question", snippet: "Following up on your invoice inquiry.", date: Date(), threadID: "abc2", isUnread: true)
                ]
            )
        }

        store.searchScope = .allMail
        store.searchQuery = "invoice"
        await store.runSearch(query: "invoice", scope: .allMail)

        XCTAssertEqual(box.scope, .allMail)
        XCTAssertEqual(box.query, "invoice")
        XCTAssertFalse(store.isSearching)
        XCTAssertNil(store.searchError)
        XCTAssertTrue(store.hasSearched)
        XCTAssertEqual(store.searchTotalMatches, 2)
        XCTAssertEqual(store.searchResults.count, 2)
        XCTAssertFalse(store.searchResults[0].isUnread)
        XCTAssertTrue(store.searchResults[1].isUnread)

        // 2. Empty result state in Inbox scope
        store.searchRunner = { _, _, query, scope, _, _ in
            GmailSearchResult(scope: scope, query: query, totalMatches: 0, messages: [])
        }
        store.searchScope = .inbox
        await store.runSearch(query: "nonexistent", scope: .inbox)
        XCTAssertTrue(store.hasSearched)
        XCTAssertNil(store.searchError)
        XCTAssertTrue(store.searchResults.isEmpty)
        XCTAssertEqual(store.searchTotalMatches, 0)

        // 3. Error state
        store.searchRunner = { _, _, _, _, _, _ in
            throw IMAPError.timeout
        }
        await store.runSearch(query: "timeout-case", scope: .inbox)
        XCTAssertFalse(store.isSearching)
        XCTAssertNotNil(store.searchError)
        XCTAssertTrue(store.searchResults.isEmpty)

        // 4. Clear search restores non-search state
        store.clearSearch()
        XCTAssertEqual(store.searchQuery, "")
        XCTAssertFalse(store.isSearchActive)
        XCTAssertFalse(store.hasSearched)
        XCTAssertNil(store.searchError)
    }

    @MainActor
    func testSessionSecretStoreAndUnverifiedInboxGuard() async {
        // 1. SessionSecretStore is in-memory, isolated by namespace, and cleans up
        let nsA = "test.ns.a.\(UUID().uuidString)"
        let nsB = "test.ns.b.\(UUID().uuidString)"
        defer {
            SessionSecretStore.clearAll(namespace: nsA)
            SessionSecretStore.clearAll(namespace: nsB)
        }
        XCTAssertTrue(SessionSecretStore.save(namespace: nsA, key: "k", secret: "s1"))
        XCTAssertTrue(SessionSecretStore.save(namespace: nsB, key: "k", secret: "s2"))
        XCTAssertEqual(SessionSecretStore.read(namespace: nsA, key: "k"), "s1")
        XCTAssertEqual(SessionSecretStore.read(namespace: nsB, key: "k"), "s2")
        SessionSecretStore.delete(namespace: nsA, key: "k")
        XCTAssertNil(SessionSecretStore.read(namespace: nsA, key: "k"))
        XCTAssertEqual(SessionSecretStore.read(namespace: nsB, key: "k"), "s2")

        // 2. Mail must NOT claim Inbox zero when credentials are missing or unverified
        let store = GmailStore()
        store.account = "unverified@example.com"
        store.messages = []
        store.lastSync = nil
        store.lastError = nil
        XCTAssertFalse(store.canShowInboxZero, "Unsynced inbox must not show Inbox zero")

        await store.sync()
        XCTAssertNotNil(store.lastError, "Sync without session credentials must surface an error")
        XCTAssertFalse(store.canShowInboxZero, "Failed credential read must not show Inbox zero")

        // Only a verified, error-free empty sync may show Inbox zero
        store.lastError = nil
        store.lastSync = Date()
        XCTAssertTrue(store.canShowInboxZero)
    }

    @MainActor
    func testNotchPanelKeyFocusAndEditKeyEquivalents() {
        // Verify NotchPanel can become key, does NOT use .nonactivatingPanel, and maps Cmd+V/C/X/A/Z without touching the system clipboard.
        let panel = NotchPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 360))
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.becomesKeyOnlyIfNeeded)
        XCTAssertFalse(panel.styleMask.contains(.nonactivatingPanel), "NotchPanel must not use .nonactivatingPanel so clicking text fields activates NotchBox")

        // Host the actual GoogleCalendarTabView inside NotchPanel and verify its real SwiftUI NSTextField receives focus & dummy input.
        let hosting = NSHostingView(rootView: GoogleCalendarTabView().frame(width: 628, height: 300))
        hosting.frame = NSRect(x: 0, y: 0, width: 628, height: 300)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        hosting.layoutSubtreeIfNeeded()

        func findTextFields(in view: NSView) -> [NSTextField] {
            var found: [NSTextField] = []
            if let tf = view as? NSTextField, tf.isEditable {
                found.append(tf)
            }
            for sub in view.subviews {
                found.append(contentsOf: findTextFields(in: sub))
            }
            return found
        }

        let fields = findTextFields(in: hosting)
        XCTAssertGreaterThanOrEqual(fields.count, 1, "GoogleCalendarTabView should host an editable Client ID NSTextField")
        let clientField = fields[0]
        XCTAssertTrue(panel.makeFirstResponder(clientField), "NotchPanel must allow the SwiftUI Client ID field to become first responder")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Insert dummy non-secret text through the active field editor (real NSTextView caret path)
        let dummyText = "dummy-public-client-12345.apps.googleusercontent.com"
        if let editor = clientField.currentEditor() as? NSTextView {
            editor.insertText(dummyText, replacementRange: NSRange(location: 0, length: 0))
            XCTAssertEqual(editor.string, dummyText)
        } else {
            clientField.stringValue = dummyText
            XCTAssertEqual(clientField.stringValue, dummyText)
        }
        panel.orderOut(nil)

        func makeCmdKey(_ char: String, shift: Bool = false) -> NSEvent? {
            let flags: NSEvent.ModifierFlags = shift ? [.command, .shift] : [.command]
            return NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: panel.windowNumber,
                context: nil,
                characters: char,
                charactersIgnoringModifiers: char,
                isARepeat: false,
                keyCode: 0
            )
        }

        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("v")!), #selector(NSText.paste(_:)))
        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("c")!), #selector(NSText.copy(_:)))
        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("x")!), #selector(NSText.cut(_:)))
        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("a")!), #selector(NSText.selectAll(_:)))
        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("z")!), Selector(("undo:")))
        XCTAssertEqual(NotchPanel.editAction(for: makeCmdKey("z", shift: true)!), Selector(("redo:")))
    }

    func testSpotifyAndMusicDistributedNotificationParsing() {
        let playing = NowPlayingAndLyricsStore.parseDistributedNotification(
            appName: "Spotify",
            userInfo: [
                "Player State": "Playing",
                "Name": "Sample Track",
                "Artist": "Sample Artist",
                "Album": "Sample Album",
                "Duration": NSNumber(value: 240000),
                "Playback Position": NSNumber(value: 12.5)
            ]
        )
        guard case .track(let t) = playing else {
            XCTFail("Expected parsed Spotify track")
            return
        }
        XCTAssertEqual(t.appName, "Spotify")
        XCTAssertEqual(t.title, "Sample Track")
        XCTAssertEqual(t.artist, "Sample Artist")
        XCTAssertTrue(t.isPlaying)
        XCTAssertEqual(t.durationSec, 240.0, accuracy: 0.01)
        XCTAssertEqual(t.positionSec, 12.5, accuracy: 0.01)

        let paused = NowPlayingAndLyricsStore.parseDistributedNotification(
            appName: "Spotify",
            userInfo: [
                "Player State": "Paused",
                "Name": "Sample Track",
                "Artist": "Sample Artist",
                "Duration": NSNumber(value: 240000)
            ]
        )
        if case .track(let p) = paused {
            XCTAssertFalse(p.isPlaying)
        } else {
            XCTFail("Expected paused track")
        }

        let stopped = NowPlayingAndLyricsStore.parseDistributedNotification(
            appName: "Spotify",
            userInfo: ["Player State": "Stopped"]
        )
        XCTAssertEqual(stopped, .stopped)
    }
}
