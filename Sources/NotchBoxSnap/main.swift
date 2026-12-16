import AppKit
import SwiftUI
import NotchBoxCore

// Offscreen visual snapshot tool: renders the notch UI into PNGs for design review.
// Usage: NotchBoxSnap <output-dir>

@MainActor
func renderView<V: View>(_ view: V, size: CGSize, to url: URL) {
    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    hosting.frame = NSRect(origin: .zero, size: size)
    let window = NSWindow(
        contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = .black
    window.contentView = hosting
    window.orderFrontRegardless()

    // Let layout, timers and async tasks settle.
    RunLoop.main.run(until: Date().addingTimeInterval(0.9))
    hosting.layoutSubtreeIfNeeded()
    hosting.display()

    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: url)
        print("wrote \(url.lastPathComponent)")
    }
    window.orderOut(nil)
}

struct DesktopBackdrop<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.22, blue: 0.30), Color(red: 0.42, green: 0.36, blue: 0.40)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Simulated menu bar
            Rectangle().fill(Color.black.opacity(0.25)).frame(height: 32)
            content
        }
    }
}

@MainActor
func runSnapshots(outDir: URL) {
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let vm = NotchViewModel.shared
    let canvas = CGSize(width: 820, height: 470)

    // Simulate a 14" MacBook Pro screen with a hardware camera notch centered in the canvas.
    let notchW: CGFloat = 186
    let notchH: CGFloat = 32
    vm.geometry = NotchScreenGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
        hasHardwareNotch: true,
        notchCutoutRect: CGRect(x: 735 - notchW / 2, y: 956 - notchH, width: notchW, height: notchH)
    )

    // Closed: idle
    vm.mode = .closed
    renderView(DesktopBackdrop { NotchRootView() }, size: CGSize(width: 820, height: 120), to: outDir.appendingPathComponent("00-closed-idle.png"))

    // Closed: one live pill (timer)
    TimerStore.shared.startCountdown(minutes: 24)
    renderView(DesktopBackdrop { NotchRootView() }, size: CGSize(width: 820, height: 120), to: outDir.appendingPathComponent("01-closed-timer.png"))

    // Closed: two pills
    LiveActivityCenter.shared.upsert(LiveActivityItem(id: "snap.deploy", label: "Deploy", symbolName: "arrow.up.circle", trailing: .progress(0.64), targetTab: .home, priority: 70))
    renderView(DesktopBackdrop { NotchRootView() }, size: CGSize(width: 820, height: 120), to: outDir.appendingPathComponent("02-closed-two-pills.png"))

    // Peek
    vm.mode = .peek
    renderView(DesktopBackdrop { NotchRootView() }, size: CGSize(width: 820, height: 140), to: outDir.appendingPathComponent("03-peek.png"))
    LiveActivityCenter.shared.remove(id: "snap.deploy")
    TimerStore.shared.resetTimer()

    // Notice
    vm.mode = .closed
    NoticeCenter.shared.post(NotchNotice(title: "Build finished", subtitle: "All 5 tests passed in 3.2s", symbolName: "checkmark", colorName: "green", source: "CLI"))
    renderView(DesktopBackdrop { NotchRootView() }, size: CGSize(width: 820, height: 140), to: outDir.appendingPathComponent("04-closed-notice.png"))
    NoticeCenter.shared.dismissActive()

    // Open: every tab
    vm.mode = .open
    for (idx, tab) in NotchTab.allCases.enumerated() {
        vm.selectedTab = tab
        let name = String(format: "%02d-open-%@.png", idx + 10, tab.rawValue)
        renderView(DesktopBackdrop { NotchRootView() }, size: canvas, to: outDir.appendingPathComponent(name))
    }

    // Open: Mail tab (mocked connected inbox with 5 realistic emails + search states for visual check)
    let gmail = GmailStore.shared
    gmail.account = "you@gmail.com"
    gmail.unreadCount = 5
    gmail.lastSync = Date()
    gmail.messages = [
        MailMessage(uid: 105, fromName: "GitHub", fromAddress: "notifications@github.com", subject: "[notchbox] Release v1.2 workflow passed on macOS 15", snippet: "All XCTest suites passed on macOS 15 arm64 in 2.4s. Artifacts have been uploaded and signed for distribution.", date: Date().addingTimeInterval(-180), threadID: "194a3"),
        MailMessage(uid: 104, fromName: "Linear", fromAddress: "notifications@linear.app", subject: "NB-42 assigned to you: Polish Gmail IMAP search & layout", snippet: "Alex commented: The new two-line snippets and card padding look much easier to scan inside the notch.", date: Date().addingTimeInterval(-2400), threadID: "194a2"),
        MailMessage(uid: 103, fromName: "Stripe", fromAddress: "receipts@stripe.com", subject: "Your payout is on the way to your bank account", snippet: "A payout of $1,240.00 has been initiated and is expected to arrive within two business days.", date: Date().addingTimeInterval(-9800), threadID: "194a1"),
        MailMessage(uid: 102, fromName: "Figma", fromAddress: "comments@figma.com", subject: "Maya mentioned you in NotchBox Design System", snippet: "Let's keep the pure black surface with crisp hairline borders so cards feel calm and readable.", date: Date().addingTimeInterval(-18400), threadID: "194a0"),
        MailMessage(uid: 101, fromName: "Cloudflare", fromAddress: "noreply@cloudflare.com", subject: "SSL certificate renewed automatically", snippet: "Your Universal SSL edge certificate was renewed with zero downtime.", date: Date().addingTimeInterval(-86400), threadID: "1949f")
    ]
    vm.selectedTab = .mail
    renderView(DesktopBackdrop { NotchRootView() }, size: canvas, to: outDir.appendingPathComponent("99-open-mail-connected.png"))

    // Open: Mail search results state
    gmail.searchScope = .allMail
    gmail.searchQuery = "invoice"
    gmail.activeSearchQuery = "invoice"
    gmail.hasSearched = true
    gmail.searchTotalMatches = 2
    gmail.searchResults = [
        MailMessage(uid: 201, fromName: "Stripe", fromAddress: "receipts@stripe.com", subject: "Invoice #8412 paid — December statement", snippet: "Thanks for your payment. Your PDF receipt is attached and available in your billing dashboard.", date: Date().addingTimeInterval(-4200), threadID: "194b1", isUnread: false),
        MailMessage(uid: 200, fromName: "AWS Billing", fromAddress: "billing@aws.amazon.com", subject: "Your monthly billing summary is ready", snippet: "Total charges for this billing period are $14.20 across us-west-2.", date: Date().addingTimeInterval(-172800), threadID: "194b0", isUnread: false)
    ]
    renderView(DesktopBackdrop { NotchRootView() }, size: canvas, to: outDir.appendingPathComponent("98-open-mail-search.png"))

    // Open: Mail search empty state
    gmail.searchQuery = "quarterly-report"
    gmail.activeSearchQuery = "quarterly-report"
    gmail.searchTotalMatches = 0
    gmail.searchResults = []
    renderView(DesktopBackdrop { NotchRootView() }, size: canvas, to: outDir.appendingPathComponent("97-open-mail-search-empty.png"))

    gmail.clearSearch()
    gmail.account = nil
    gmail.messages = []
    gmail.unreadCount = 0

    // Standalone Transfers view snapshot (verify copy & zero clipping)
    renderView(
        DesktopBackdrop {
            ZStack {
                Color.black
                TransfersView().padding(16)
            }
            .frame(width: 660, height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .environment(\.colorScheme, .dark)
        },
        size: CGSize(width: 820, height: 390),
        to: outDir.appendingPathComponent("96-open-transfers.png")
    )

    vm.mode = .closed
}

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath + "/snapshots")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    runSnapshots(outDir: out)
}
exit(0)
