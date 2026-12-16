import Foundation
import SwiftUI

public enum NotchTab: String, CaseIterable, Codable, Identifiable, Sendable {
    case home
    case mail
    case shelf
    case clipboard
    case timer
    case sound
    case calendar
    case stats

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: return "Home"
        case .mail: return "Mail"
        case .shelf: return "Shelf"
        case .clipboard: return "Clipboard"
        case .timer: return "Timer"
        case .sound: return "Sound"
        case .calendar: return "Calendar"
        case .stats: return "Stats"
        }
    }

    public var symbolName: String {
        switch self {
        case .home: return "square.grid.2x2"
        case .mail: return "envelope"
        case .shelf: return "tray"
        case .clipboard: return "doc.on.clipboard"
        case .timer: return "timer"
        case .sound: return "speaker.wave.2"
        case .calendar: return "calendar"
        case .stats: return "waveform.path.ecg"
        }
    }

    public var summary: String {
        switch self {
        case .home: return "Clock, weather, world clock, media player, lyrics, and quick controls"
        case .mail: return "Gmail unread inbox, new-mail notch alerts, mark read, and archive"
        case .shelf: return "Persistent file drop shelf, floating reference images, and quick markup"
        case .clipboard: return "Searchable clipboard history, paste stack, snippets, and text transforms"
        case .timer: return "Countdown timers, Pomodoro cycles, stopwatch, breaks, and ambient audio"
        case .sound: return "Output/input audio switcher, mic gain, balance, alert device, and profiles"
        case .calendar: return "Direct Google Calendar read-only upcoming meetings and join links"
        case .stats: return "Live CPU, RAM, disk, battery, downloads/transfers, and localhost ports"
        }
    }
}

public enum AppPaths {
    public static var appSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("NotchBox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func file(_ name: String) -> URL {
        appSupportRoot.appendingPathComponent(name)
    }

    public static func subfolder(_ name: String) -> URL {
        let dir = appSupportRoot.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static func saveJSON<T: Encodable>(_ value: T, to filename: String) {
        let url = file(filename)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public static func loadJSON<T: Decodable>(_ type: T.Type, from filename: String) -> T? {
        let url = file(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }
}
