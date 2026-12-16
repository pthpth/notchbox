import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Home

public struct HomeTabView: View {
    @ObservedObject var weatherStore = WeatherAndClockStore.shared
    @ObservedObject var media = NowPlayingAndLyricsStore.shared
    @ObservedObject var timer = TimerStore.shared
    @ObservedObject var audio = AudioDeviceManager.shared
    @ObservedObject var stats = SystemStatsMonitor.shared
    @ObservedObject var gmail = GmailStore.shared
    @ObservedObject var settings = AppSettings.shared
    @State private var showLyrics = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f
    }()

    public init() {}

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                clockCard
                mediaCard
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                NBTile(
                    icon: "cup.and.saucer",
                    title: "Keep Awake",
                    subtitle: timer.isKeepAwakeActive ? "On" : "Off",
                    active: timer.isKeepAwakeActive
                ) {
                    timer.setKeepAwake(enabled: !timer.isKeepAwakeActive, minutes: 60)
                }
                NBTile(
                    icon: audio.isMicMuted ? "mic.slash" : "mic",
                    title: "Microphone",
                    subtitle: audio.isMicMuted ? "Muted" : "Live",
                    active: audio.isMicMuted,
                    tint: NB.red
                ) {
                    audio.toggleMicMute()
                }
                NBTile(icon: "web.camera", title: "Mirror", subtitle: "Camera") {
                    media.toggleCameraMirror()
                }
                NBTile(icon: "text.viewfinder", title: "Copy Text", subtitle: "From screen") {
                    CaptureManager.shared.capture(.ocrText)
                }
            }

            statusLine
        }
        .task {
            if weatherStore.weather == nil {
                await weatherStore.refreshWeather()
            }
            media.pollActivePlayers()
        }
    }

    // MARK: Clock

    private var clockCard: some View {
        NBSurface(padding: 14, fill: true) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let parts = Self.timeParts(ctx.date)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(parts.time)
                                    .font(.system(size: 40, weight: .thin))
                                    .monospacedDigit()
                                    .foregroundStyle(NB.text)
                                    .contentTransition(.numericText())
                                    .animation(NB.snappy, value: parts.time)
                                if !parts.suffix.isEmpty {
                                    Text(parts.suffix)
                                        .font(NB.font(12, .medium))
                                        .foregroundStyle(NB.text3)
                                }
                            }
                            Text(ctx.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                                .font(NB.font(11.5, .medium))
                                .foregroundStyle(NB.text2)
                        }
                        Spacer(minLength: 8)
                        weatherBadge
                    }

                    Spacer(minLength: 8)
                    NBDivider().padding(.bottom, 9)

                    HStack(spacing: 18) {
                        ForEach(weatherStore.worldClocks.prefix(3)) { city in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(city.label.uppercased())
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .tracking(0.7)
                                    .foregroundStyle(NB.text3)
                                Text(city.formattedTime(at: ctx.date))
                                    .font(NB.mono(11))
                                    .foregroundStyle(NB.text2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private var weatherBadge: some View {
        if let w = weatherStore.weather {
            let t = settings.useFahrenheit ? (w.temperatureC * 9 / 5 + 32) : w.temperatureC
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: w.symbolName)
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 15))
                        .foregroundStyle(NB.text)
                    Text("\(Int(t.rounded()))°")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(NB.text)
                }
                Text(w.conditionText)
                    .font(NB.font(10.5))
                    .foregroundStyle(NB.text2)
                    .lineLimit(1)
                Text(w.city)
                    .font(NB.font(10.5))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
            }
            .padding(.top, 6)
        } else {
            Image(systemName: "cloud")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(NB.text3)
                .padding(.top, 8)
        }
    }

    private static func timeParts(_ date: Date) -> (time: String, suffix: String) {
        let s = timeFormatter.string(from: date)
        let pieces = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if pieces.count >= 2 {
            return (pieces[0], pieces[1...].joined(separator: " "))
        }
        return (s, "")
    }

    // MARK: Media

    private var mediaCard: some View {
        NBSurface(padding: 14, fill: true) {
            if let track = media.track {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        NBLabel(track.appName)
                        if track.isPlaying {
                            Image(systemName: "waveform")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(NB.text2)
                                .symbolEffect(.variableColor.iterative)
                        }
                        if !media.lyricsLines.isEmpty {
                            Button { showLyrics.toggle() } label: {
                                Image(systemName: "quote.bubble")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(NB.text3)
                            }
                            .buttonStyle(.plain)
                            .help("Lyrics")
                            .popover(isPresented: $showLyrics, arrowEdge: .bottom) { lyricsPopover }
                        }
                    }
                    Spacer(minLength: 8)
                    Text(track.title)
                        .font(NB.font(14, .semibold))
                        .foregroundStyle(NB.text)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(NB.font(11.5))
                        .foregroundStyle(NB.text2)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                    NBProgress(value: track.durationSec > 0 ? track.positionSec / track.durationSec : 0)
                    HStack {
                        Text(NBFormat.clock(track.positionSec))
                        Spacer()
                        Text(NBFormat.clock(track.durationSec))
                    }
                    .font(NB.mono(9.5, .regular))
                    .foregroundStyle(NB.text3)
                    .padding(.top, 4)
                    HStack(spacing: 10) {
                        Spacer()
                        NBIconButton(icon: "backward.fill", size: 28) { media.previousTrack() }
                        NBIconButton(icon: track.isPlaying ? "pause.fill" : "play.fill", active: true, size: 34) { media.playPause() }
                        NBIconButton(icon: "forward.fill", size: 28) { media.nextTrack() }
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let deniedApp = media.automationDeniedApp {
                VStack(spacing: 7) {
                    Image(systemName: "music.note")
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(NB.text3)
                    Text("\(deniedApp) is open")
                        .font(NB.font(12, .medium))
                        .foregroundStyle(NB.text2)
                    Text("Pause/play a track to sync, or allow Automation for controls")
                        .font(NB.font(10))
                        .foregroundStyle(NB.text3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                    NBButton("Automation Settings", icon: "gearshape", kind: .secondary) {
                        media.openAutomationSettings()
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(NB.text3)
                    Text("Nothing playing")
                        .font(NB.font(12, .medium))
                        .foregroundStyle(NB.text2)
                    Text("Music and Spotify show up here")
                        .font(NB.font(10.5))
                        .foregroundStyle(NB.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var lyricsPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(media.lyricsLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(NB.font(12.5)).foregroundStyle(NB.text2)
                }
            }
            .padding(16)
        }
        .frame(width: 300, height: 280)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Status

    private var statusLine: some View {
        HStack(spacing: 16) {
            stat("CPU", "\(Int(stats.cpuPercent))%")
            stat("MEM", String(format: "%.1f GB", stats.memoryUsedGB))
            if let b = stats.batteryPercent {
                stat(stats.isCharging ? "CHG" : "BAT", "\(b)%")
            }
            stat("NET", String(format: "%.0f KB/s", stats.netDownKBps))
            Spacer()
            Button {
                withAnimation(NB.snappy) { NotchViewModel.shared.selectedTab = .mail }
            } label: {
                HStack(spacing: 4) {
                    if gmail.isConnected {
                        Text(gmail.unreadCount == 0 ? "Inbox zero" : "\(gmail.unreadCount) unread")
                    } else {
                        Text("Connect Gmail")
                    }
                    Image(systemName: "arrow.right").font(.system(size: 8, weight: .semibold))
                }
                .font(NB.font(10.5, .medium))
                .foregroundStyle(NB.text2)
            }
            .buttonStyle(NBPressStyle())
        }
        .padding(.horizontal, 4)
    }

    private func stat(_ key: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(NB.text3)
            Text(value)
                .font(NB.mono(10.5))
                .foregroundStyle(NB.text2)
                .contentTransition(.numericText())
                .animation(NB.snappy, value: value)
        }
    }
}

// MARK: - 2. Files

public struct FilesTabView: View {
    @ObservedObject var store = FileToolsStore.shared
    @State private var mode = 0
    @State private var category = "Image & Vision"

    private let categories: [(String, String)] = [
        ("Image & Vision", "Image"),
        ("PDF", "PDF"),
        ("Video & Audio", "Media"),
        ("Archive & Batch", "Archive")
    ]

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            dropZone

            HStack(spacing: 8) {
                NBSegmented([(0, "Tools"), (1, "Recipes"), (2, "History")], selection: $mode)
                Spacer()
                if mode == 0 {
                    NBSegmented(categories, selection: $category)
                        .transition(.opacity)
                }
            }

            Group {
                switch mode {
                case 1: recipesView
                case 2: historyView
                default: toolsView
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .animation(NB.snappy, value: mode)
    }

    private var dropZone: some View {
        HStack(spacing: 12) {
            Image(systemName: store.selectedFiles.isEmpty ? "arrow.down.doc" : "doc.on.doc")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(NB.text2)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                if store.selectedFiles.isEmpty {
                    Text("Drop files here")
                        .font(NB.font(12, .medium))
                        .foregroundStyle(NB.text)
                    Text("or click to choose — everything runs on this Mac")
                        .font(NB.font(10.5))
                        .foregroundStyle(NB.text3)
                } else {
                    let n = store.selectedFiles.count
                    Text("\(n) file\(n == 1 ? "" : "s") ready")
                        .font(NB.font(12, .medium))
                        .foregroundStyle(NB.text)
                    Text(store.selectedFiles.map(\.lastPathComponent).joined(separator: ", "))
                        .font(NB.font(10.5))
                        .foregroundStyle(NB.text3)
                        .lineLimit(1)
                }
            }

            Spacer()

            if store.isRunning {
                ProgressView().controlSize(.small)
            }
            if !store.selectedFiles.isEmpty {
                NBButton("Clear", kind: .ghost) {
                    withAnimation(NB.snappy) { store.selectedFiles.removeAll() }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(NB.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                .foregroundStyle(Color.white.opacity(0.16))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { chooseFiles() }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            withAnimation(NB.snappy) { store.addFiles(panel.urls) }
        }
    }

    @ViewBuilder
    private var optionsRow: some View {
        switch category {
        case "Image & Vision":
            HStack(spacing: 10) {
                NBLabel("Quality").fixedSize()
                NBSlider(value: $store.config.jpegQuality, range: 0.2...1.0).frame(width: 120)
                Text("\(Int(store.config.jpegQuality * 100))%").font(NB.mono(10.5)).foregroundStyle(NB.text2).frame(width: 34, alignment: .leading)
                NBLabel("Scale").fixedSize()
                NBSlider(value: $store.config.resizeScalePercent, range: 10...200).frame(width: 120)
                Text("\(Int(store.config.resizeScalePercent))%").font(NB.mono(10.5)).foregroundStyle(NB.text2)
                Spacer(minLength: 0)
            }
        case "PDF":
            HStack(spacing: 10) {
                NBLabel("Pages").fixedSize()
                NBTextField("1-3, 5", text: $store.config.pdfSplitRanges, monospaced: true).frame(width: 110)
                NBLabel("Watermark").fixedSize()
                NBTextField("Text", text: $store.config.watermarkText).frame(width: 150)
                Spacer(minLength: 0)
            }
        case "Archive & Batch":
            HStack(spacing: 10) {
                NBLabel("Rename prefix").fixedSize()
                NBTextField("item", text: $store.config.renamePrefix).frame(width: 130)
                Spacer(minLength: 0)
            }
        default:
            EmptyView()
        }
    }

    private var toolsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            optionsRow
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(FileToolAction.allCases.filter { $0.category == category }) { action in
                        NBTile(icon: action.symbolName, title: action.title) {
                            Task { await store.run(action: action) }
                        }
                        .disabled(store.selectedFiles.isEmpty || store.isRunning)
                    }
                }
            }
        }
    }

    private var recipesView: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(store.recipes) { recipe in
                    NBRow { _ in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(recipe.name).font(NB.font(12, .medium)).foregroundStyle(NB.text)
                                Text(recipe.steps.map(\.title).joined(separator: "  →  "))
                                    .font(NB.font(10.5))
                                    .foregroundStyle(NB.text3)
                                    .lineLimit(1)
                            }
                            Spacer()
                            NBButton("Watch", icon: "eye", kind: .ghost) {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true
                                p.canChooseFiles = false
                                NSApp.activate(ignoringOtherApps: true)
                                if p.runModal() == .OK, let dir = p.url {
                                    store.addWatchFolder(dir, recipeID: recipe.id)
                                }
                            }
                            NBButton("Run", icon: "play.fill", kind: .secondary) {
                                Task { await store.runRecipe(recipe) }
                            }
                            .disabled(store.selectedFiles.isEmpty || store.isRunning)
                        }
                    }
                }

                if !store.watchRules.isEmpty {
                    NBLabel("Watching").padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                    ForEach(store.watchRules) { rule in
                        NBRow { hovering in
                            HStack(spacing: 10) {
                                NBStatusDot(NB.green)
                                Text(rule.folderPath)
                                    .font(NB.font(11.5))
                                    .foregroundStyle(NB.text2)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if hovering {
                                    NBButton("Stop", kind: .ghost) { store.removeWatchRule(rule.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var historyView: some View {
        Group {
            if store.history.isEmpty {
                NBEmpty(icon: "clock.arrow.circlepath", title: "No jobs yet", subtitle: "Finished conversions appear here with one-click undo")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(store.history) { job in
                            NBRow { hovering in
                                HStack(spacing: 10) {
                                    NBStatusDot(job.succeeded ? (job.undone ? NB.amber : NB.green) : NB.red)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(job.actionTitle).font(NB.font(12, .medium)).foregroundStyle(NB.text)
                                        Text(job.message).font(NB.font(10.5)).foregroundStyle(NB.text3).lineLimit(1)
                                    }
                                    Spacer()
                                    if hovering {
                                        if !job.outputPaths.isEmpty {
                                            NBButton("Reveal", kind: .ghost) {
                                                NSWorkspace.shared.activateFileViewerSelecting(job.outputPaths.map { URL(fileURLWithPath: $0) })
                                            }
                                        }
                                        if job.succeeded && !job.undone {
                                            NBButton("Undo", kind: .ghost) { store.undo(job) }
                                        }
                                    } else {
                                        Text(job.undone ? "undone" : NBFormat.relative(job.createdAt))
                                            .font(NB.font(10))
                                            .foregroundStyle(NB.text3)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 3. Shelf

public struct ShelfTabView: View {
    @ObservedObject var shelf = ShelfStore.shared

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(headerTitle)
                    .font(NB.font(12, .medium))
                    .foregroundStyle(NB.text2)
                    .contentTransition(.numericText())
                Spacer()
                NBButton("Add", icon: "plus", kind: .ghost) {
                    let p = NSOpenPanel()
                    p.allowsMultipleSelection = true
                    p.canChooseFiles = true
                    NSApp.activate(ignoringOtherApps: true)
                    if p.runModal() == .OK { shelf.addURLs(p.urls) }
                }
                if !shelf.items.isEmpty {
                    NBButton("Merge PDF", icon: "doc.on.doc", kind: .ghost) {
                        let urls = shelf.targetURLs
                        Task { await FileToolsStore.shared.run(action: .mergePDF, inputs: urls) }
                    }
                    NBButton("Clear", kind: .ghost) {
                        withAnimation(NB.snappy) { shelf.clearAll() }
                    }
                }
                NBIconButton(icon: "pin", help: "Float the clipboard image on screen") {
                    if let img = NSImage(pasteboard: .general) {
                        shelf.pinFloatingImage(img)
                    } else {
                        NoticeCenter.shared.post(NotchNotice(title: "No image on clipboard", subtitle: "Copy an image first", symbolName: "photo", colorName: "orange", source: "Shelf"))
                    }
                }
            }

            if shelf.items.isEmpty {
                NBEmpty(icon: "tray", title: "Shelf is empty", subtitle: "Drag files onto the notch — or give your cursor a quick shake while dragging")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 120), spacing: 8)], spacing: 8) {
                        ForEach(shelf.items) { item in
                            ShelfItemCell(item: item, selected: shelf.selectedIDs.contains(item.id))
                        }
                    }
                }
            }
        }
        .animation(NB.snappy, value: shelf.items)
    }

    private var headerTitle: String {
        let n = shelf.items.count
        guard n > 0 else { return "Shelf" }
        let sel = shelf.selectedIDs.count
        return "\(n) item\(n == 1 ? "" : "s")" + (sel > 0 ? "  ·  \(sel) selected" : "")
    }
}

struct ShelfItemCell: View {
    let item: ShelfItem
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 40, height: 40)
            Text(item.name)
                .font(NB.font(10.5))
                .foregroundStyle(NB.text2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? NB.surfaceActive : (hovering ? NB.surfaceHover : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.white.opacity(0.25) : Color.clear, lineWidth: 0.5)
        )
        .overlay(alignment: .topTrailing) {
            if hovering {
                HStack(spacing: 0) {
                    NBIconButton(icon: "folder", size: 20, help: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                    NBIconButton(icon: "xmark", size: 20, help: "Remove") {
                        withAnimation(NB.snappy) { ShelfStore.shared.remove(item.id) }
                    }
                }
                .padding(3)
                .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .onTapGesture {
            withAnimation(NB.micro) {
                ShelfStore.shared.selectedIDs.formSymmetricDifference([item.id])
            }
        }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .help(item.name)
    }
}

// MARK: - 4. Clipboard

public struct ClipboardTabView: View {
    @ObservedObject var store = ClipboardStore.shared
    @State private var search: String = ""
    @State private var mode: Int = 0
    @State private var newSnippetTitle = ""
    @State private var newSnippetBody = ""

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NBSegmented([(0, "History"), (1, "Snippets"), (2, "Transform"), (3, "Stack")], selection: $mode)
                if mode == 0 {
                    NBTextField("Search", text: $search, icon: "magnifyingglass")
                } else {
                    Spacer()
                }
                NBIconButton(icon: store.isPaused ? "play" : "pause", active: store.isPaused, help: store.isPaused ? "Resume recording" : "Pause recording") {
                    store.isPaused.toggle()
                }
                NBIconButton(icon: "trash", help: "Clear history (keeps pinned)") {
                    withAnimation(NB.snappy) { store.clearUnpinned() }
                }
            }

            Group {
                switch mode {
                case 1: snippetsView
                case 2: transformsView
                case 3: stackView
                default: historyView
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var historyView: some View {
        let filtered = store.items.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }
        return Group {
            if filtered.isEmpty {
                NBEmpty(icon: "doc.on.clipboard", title: search.isEmpty ? "Nothing copied yet" : "No matches", subtitle: search.isEmpty ? "Text, links, colors, images and files you copy appear here" : "Try a different search")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(filtered) { entry in
                            NBRow(verticalPadding: 6) { hovering in
                                HStack(spacing: 10) {
                                    glyph(entry)
                                    Text(entry.text)
                                        .font(NB.font(12))
                                        .foregroundStyle(NB.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    if hovering {
                                        HStack(spacing: 0) {
                                            NBIconButton(icon: "doc.on.doc", size: 22, help: "Copy") { store.copyText(entry.text, record: false) }
                                            NBIconButton(icon: entry.isPinned ? "pin.slash" : "pin", size: 22, help: entry.isPinned ? "Unpin" : "Pin") {
                                                withAnimation(NB.snappy) { store.togglePin(entry.id) }
                                            }
                                            NBIconButton(icon: "xmark", size: 22, help: "Delete") {
                                                withAnimation(NB.snappy) { store.delete(entry.id) }
                                            }
                                        }
                                    } else {
                                        if entry.isPinned {
                                            Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(NB.text3)
                                        }
                                        Text(entry.sourceApp)
                                            .font(NB.font(10))
                                            .foregroundStyle(NB.text3)
                                            .lineLimit(1)
                                        Text(NBFormat.relative(entry.createdAt))
                                            .font(NB.mono(10, .regular))
                                            .foregroundStyle(NB.text3)
                                    }
                                }
                                .frame(height: 22)
                            }
                            .onTapGesture(count: 2) {
                                store.copyText(entry.text, record: false)
                                NoticeCenter.shared.post(NotchNotice(title: "Copied", subtitle: entry.text, symbolName: "doc.on.clipboard", colorName: "#FFFFFF", source: "Clipboard"))
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func glyph(_ e: ClipboardEntry) -> some View {
        Group {
            switch e.kind {
            case .colorHex:
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(hex: e.text) ?? .gray)
                    .frame(width: 13, height: 13)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(NB.hairlineStrong, lineWidth: 0.5))
            case .url:
                Image(systemName: "link")
            case .file:
                Image(systemName: "doc")
            case .image:
                Image(systemName: "photo")
            case .text:
                Image(systemName: "text.alignleft")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(NB.text3)
        .frame(width: 16)
    }

    private var snippetsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NBTextField("Title", text: $newSnippetTitle).frame(width: 140)
                NBTextField("Text — use {date} {time} {clipboard}", text: $newSnippetBody) { saveSnippet() }
                NBButton("Save", kind: .primary) { saveSnippet() }
                    .disabled(newSnippetTitle.isEmpty || newSnippetBody.isEmpty)
            }
            if store.snippets.isEmpty {
                NBEmpty(icon: "text.badge.plus", title: "No snippets", subtitle: "Save text you paste often")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(store.snippets) { snip in
                            NBRow { hovering in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(snip.title).font(NB.font(12, .medium)).foregroundStyle(NB.text)
                                        Text(snip.body).font(NB.font(10.5)).foregroundStyle(NB.text3).lineLimit(1)
                                    }
                                    Spacer()
                                    if hovering {
                                        NBButton("Copy", icon: "doc.on.doc", kind: .ghost) {
                                            let current = NSPasteboard.general.string(forType: .string) ?? ""
                                            store.copyText(snip.expanded(clipboardText: current))
                                        }
                                        NBIconButton(icon: "xmark", size: 22, help: "Delete") {
                                            withAnimation(NB.snappy) { store.deleteSnippet(snip.id) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func saveSnippet() {
        guard !newSnippetTitle.isEmpty, !newSnippetBody.isEmpty else { return }
        withAnimation(NB.snappy) {
            store.addSnippet(title: newSnippetTitle, keyword: "", body: newSnippetBody)
        }
        newSnippetTitle = ""
        newSnippetBody = ""
    }

    private var transformsView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                NBLabel("Applies to clipboard").fixedSize()
                Text(String((NSPasteboard.general.string(forType: .string) ?? "—").prefix(70)))
                    .font(NB.mono(10.5, .regular))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(TextTransformKind.allCases) { tf in
                        NBChip(tf.rawValue, expand: true) {
                            if let current = NSPasteboard.general.string(forType: .string) {
                                store.copyText(tf.apply(to: current))
                                NoticeCenter.shared.post(NotchNotice(title: tf.rawValue, subtitle: "Result copied", symbolName: "wand.and.stars", colorName: "#FFFFFF", source: "Clipboard"))
                            }
                        }
                    }
                }
            }
        }
    }

    private var stackView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NBToggleRow("Record copies into the stack", subtitle: "Then paste them back in order", isOn: $store.isPasteStackRecording)
                NBButton("Paste next", icon: "arrow.down.to.line", kind: .secondary) { _ = store.popPasteStack() }
                    .disabled(store.pasteStack.isEmpty)
                NBButton("Empty", kind: .ghost) { withAnimation(NB.snappy) { store.pasteStack.removeAll() } }
                    .disabled(store.pasteStack.isEmpty)
            }
            if store.pasteStack.isEmpty {
                NBEmpty(icon: "square.stack.3d.up", title: "Stack is empty", subtitle: "Turn on recording, copy a few things, then paste them one after another")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(Array(store.pasteStack.enumerated()), id: \.offset) { idx, value in
                            NBRow(verticalPadding: 6) { _ in
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(NB.mono(10.5))
                                        .foregroundStyle(NB.text3)
                                        .frame(width: 18, alignment: .trailing)
                                    Text(value).font(NB.font(12)).foregroundStyle(NB.text).lineLimit(1)
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 5. Notes

public struct NotesTabView: View {
    @ObservedObject var store = NotesStore.shared

    public init() {}

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    NBLabel("Notes")
                    NBIconButton(icon: "square.and.pencil", size: 22, help: "New note") {
                        withAnimation(NB.snappy) { store.createNote() }
                    }
                }
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(store.notes) { note in
                            NoteListRow(note: note, selected: store.selectedNoteID == note.id) {
                                withAnimation(NB.micro) { store.selectedNoteID = note.id }
                            } onDelete: {
                                withAnimation(NB.snappy) { store.delete(note.id) }
                            }
                        }
                    }
                }
            }
            .frame(width: 168)

            if let selID = store.selectedNoteID,
               let note = store.notes.first(where: { $0.id == selID }) {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(
                        text: Binding(
                            get: { note.content },
                            set: { store.updateSelected($0) }
                        )
                    )
                    .font(NB.font(13))
                    .foregroundStyle(NB.text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NB.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NB.hairline, lineWidth: 0.5))

                    HStack {
                        Text("\(note.content.count) characters  ·  saved")
                            .font(NB.font(10))
                            .foregroundStyle(NB.text3)
                        Spacer()
                        NBButton("Copy", icon: "doc.on.doc", kind: .ghost) {
                            ClipboardStore.shared.copyText(note.content)
                        }
                    }
                }
                .id(selID)
                .transition(.opacity)
            } else {
                NBEmpty(icon: "note.text", title: "No note selected", subtitle: "Create one with the pencil")
            }
        }
    }
}

struct NoteListRow: View {
    let note: ScratchNote
    let selected: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title)
                    .font(NB.font(12, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? NB.text : NB.text2)
                    .lineLimit(1)
                Text(NBFormat.relative(note.updatedAt))
                    .font(NB.font(9.5))
                    .foregroundStyle(NB.text3)
            }
            Spacer(minLength: 0)
            if hovering {
                Button(action: onDelete) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(NB.text3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? NB.surfaceActive : (hovering ? NB.surfaceHover : Color.clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - 6. To-dos

public struct TodosTabView: View {
    @ObservedObject var store = TodosStore.shared
    @State private var draft = ""

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                NBTextField("Add a to-do and press Return", text: $draft, icon: "plus") { addDraft() }
            }

            if store.items.isEmpty {
                NBEmpty(icon: "checkmark.circle", title: "All clear", subtitle: "Add tasks here, from the palette, or with  notchbox todo \"…\"")
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 1) {
                        ForEach(store.items) { item in
                            NBRow(verticalPadding: 8) { hovering in
                                HStack(spacing: 11) {
                                    Button {
                                        withAnimation(NB.snappy) { store.toggle(item.id) }
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .strokeBorder(item.isDone ? Color.clear : Color.white.opacity(0.3), lineWidth: 1)
                                                .background(Circle().fill(item.isDone ? Color.white.opacity(0.92) : Color.clear))
                                            if item.isDone {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(Color.black)
                                            }
                                        }
                                        .frame(width: 16, height: 16)
                                    }
                                    .buttonStyle(NBPressStyle())

                                    Text(item.text)
                                        .font(NB.font(12.5))
                                        .strikethrough(item.isDone, color: NB.text3)
                                        .foregroundStyle(item.isDone ? NB.text3 : NB.text)
                                    Spacer()
                                    if hovering {
                                        NBIconButton(icon: "xmark", size: 22, help: "Delete") {
                                            withAnimation(NB.snappy) { store.remove(item.id) }
                                        }
                                    }
                                }
                                .frame(height: 22)
                            }
                        }
                    }
                }
            }

            HStack {
                let open = store.items.filter { !$0.isDone }.count
                let done = store.items.count - open
                Text("\(open) open  ·  \(done) done")
                    .font(NB.font(10.5))
                    .foregroundStyle(NB.text3)
                    .contentTransition(.numericText())
                Spacer()
                if done > 0 {
                    NBButton("Clear done", kind: .ghost) {
                        withAnimation(NB.snappy) { store.clearCompleted() }
                    }
                }
            }
        }
        .animation(NB.snappy, value: store.items)
    }

    private func addDraft() {
        withAnimation(NB.snappy) { _ = store.add(draft) }
        draft = ""
    }
}

// MARK: - 7. Timer

public struct TimerTabView: View {
    @ObservedObject var store = TimerStore.shared

    public init() {}

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 10) {
                countdownCard
                stopwatchCard
            }
            VStack(spacing: 10) {
                ambientCard
                wellbeingCard
            }
        }
    }

    private var countdownCard: some View {
        let progress = store.totalCountdownSeconds > 0 ? Double(store.remainingSeconds) / Double(store.totalCountdownSeconds) : 0
        let time = String(format: "%02d:%02d", store.remainingSeconds / 60, store.remainingSeconds % 60)
        return NBSurface(padding: 14, fill: true) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                ZStack {
                    NBRing(progress: progress, lineWidth: 2.5)
                        .frame(width: 104, height: 104)
                    VStack(spacing: 3) {
                        Text(time)
                            .font(.system(size: 25, weight: .light))
                            .monospacedDigit()
                            .foregroundStyle(NB.text)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(NB.snappy, value: store.remainingSeconds)
                        Text(store.pomodoroPhase == .idle ? "TIMER" : store.pomodoroPhase.rawValue.uppercased())
                            .font(.system(size: 8.5, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(NB.text3)
                    }
                }

                HStack(spacing: 5) {
                    ForEach([5, 15, 25, 45], id: \.self) { m in
                        NBChip("\(m)m") { store.startCountdown(minutes: m) }
                    }
                    Rectangle().fill(NB.hairline).frame(width: 0.5, height: 16).padding(.horizontal, 3)
                    if store.remainingSeconds > 0 {
                        NBIconButton(icon: store.isTimerRunning ? "pause.fill" : "play.fill", active: true, size: 26, help: store.isTimerRunning ? "Pause" : "Resume") {
                            store.togglePauseTimer()
                        }
                        NBIconButton(icon: "xmark", size: 26, help: "Reset") { store.resetTimer() }
                    } else {
                        NBButton("Focus", icon: "brain.head.profile", kind: .primary) { store.startPomodoro() }
                    }
                }

                Text("\(store.completedPomodorosToday) focus session\(store.completedPomodorosToday == 1 ? "" : "s") today")
                    .font(NB.font(10.5))
                    .foregroundStyle(NB.text3)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var stopwatchCard: some View {
        let e = store.stopwatchElapsed
        let text = String(format: "%02d:%02d.%d", Int(e) / 60, Int(e) % 60, Int((e * 10).truncatingRemainder(dividingBy: 10)))
        return NBSurface(padding: 12) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    NBLabel("Stopwatch")
                    Text(text)
                        .font(.system(size: 18, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(NB.text)
                }
                Spacer()
                if let lap = store.stopwatchLaps.first {
                    Text(String(format: "lap %.1fs", lap))
                        .font(NB.mono(10, .regular))
                        .foregroundStyle(NB.text3)
                }
                NBIconButton(icon: store.isStopwatchRunning ? "pause.fill" : "play.fill", active: store.isStopwatchRunning, help: "Start / Stop") {
                    store.toggleStopwatch()
                }
                NBIconButton(icon: "flag", help: "Lap") { store.lapStopwatch() }
                    .disabled(!store.isStopwatchRunning)
                NBIconButton(icon: "arrow.counterclockwise", help: "Reset") { store.resetStopwatch() }
            }
        }
    }

    private var ambientCard: some View {
        NBSurface(padding: 12, fill: true) {
            VStack(alignment: .leading, spacing: 9) {
                NBLabel("Ambient", trailing: "generated on-device")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(AmbientSoundKind.allCases) { kind in
                        NBChip(kind.rawValue, icon: kind.symbolName, active: store.activeAmbientSound == kind, expand: true) {
                            store.toggleAmbient(kind)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill").font(.system(size: 9)).foregroundStyle(NB.text3)
                    NBSlider(
                        value: Binding(
                            get: { Double(store.ambientVolume) },
                            set: { store.updateAmbientVolume(Float($0)) }
                        ),
                        range: 0.05...1.0
                    )
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 9)).foregroundStyle(NB.text3)
                }
            }
        }
    }

    private var wellbeingCard: some View {
        NBSurface(padding: 12) {
            VStack(alignment: .leading, spacing: 2) {
                NBLabel("Breaks")
                NBToggleRow("Eye breaks", subtitle: "20-20-20 every 20 minutes", isOn: $store.eyeBreakReminderEnabled)
                NBToggleRow("Water & stretch", subtitle: "Every 45 minutes", isOn: $store.hydrationReminderEnabled)
            }
        }
    }
}
