import Foundation
import XCTest
@testable import NotchBoxCore

final class TransfersTests: XCTestCase {

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchBoxTransfersTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testScanPartialFilesStripsExtensionsLeavesProgressNilAndComputesSpeed() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let crdownloadURL = dir.appendingPathComponent("NotchBox-2.0.dmg.crdownload")
        let partURL = dir.appendingPathComponent("dataset.tar.gz.part")
        let aria2URL = dir.appendingPathComponent("ubuntu.iso.aria2")

        try Data(repeating: 0x11, count: 100_000).write(to: crdownloadURL)
        try Data(repeating: 0x22, count: 50_000).write(to: partURL)
        try Data(repeating: 0x33, count: 200_000).write(to: aria2URL)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let firstScan = TransfersScanner.scanDirectory(dir, previousSamples: [:], now: t0)

        XCTAssertEqual(firstScan.active.count, 3)

        let byName = Dictionary(uniqueKeysWithValues: firstScan.active.map { ($0.name, $0) })

        let chrome = try XCTUnwrap(byName["NotchBox-2.0.dmg"])
        XCTAssertEqual(chrome.source, .browserDownload)
        XCTAssertEqual(chrome.sourceLabel, "Chrome / Chromium")
        XCTAssertEqual(chrome.bytesReceived, 100_000)
        XCTAssertNil(chrome.totalBytes)
        XCTAssertNil(chrome.progress)
        XCTAssertNil(chrome.bytesPerSecond)

        let firefox = try XCTUnwrap(byName["dataset.tar.gz"])
        XCTAssertEqual(firefox.source, .browserDownload)
        XCTAssertEqual(firefox.sourceLabel, "Firefox")
        XCTAssertEqual(firefox.bytesReceived, 50_000)
        XCTAssertNil(firefox.totalBytes)
        XCTAssertNil(firefox.progress)
        XCTAssertNil(firefox.bytesPerSecond)

        let aria2 = try XCTUnwrap(byName["ubuntu.iso"])
        XCTAssertEqual(aria2.source, .browserDownload)
        XCTAssertEqual(aria2.sourceLabel, "aria2")
        XCTAssertEqual(aria2.bytesReceived, 200_000)
        XCTAssertNil(aria2.totalBytes)
        XCTAssertNil(aria2.progress)
        XCTAssertNil(aria2.bytesPerSecond)

        // Grow each partial file over a 2-second interval and rescan.
        try Data(repeating: 0x11, count: 600_000).write(to: crdownloadURL) // +500_000 B / 2s = 250_000 B/s
        try Data(repeating: 0x22, count: 250_000).write(to: partURL)       // +200_000 B / 2s = 100_000 B/s
        try Data(repeating: 0x33, count: 600_000).write(to: aria2URL)      // +400_000 B / 2s = 200_000 B/s

        let t1 = t0.addingTimeInterval(2.0)
        let secondScan = TransfersScanner.scanDirectory(dir, previousSamples: firstScan.samples, now: t1)
        let byName2 = Dictionary(uniqueKeysWithValues: secondScan.active.map { ($0.name, $0) })

        let chrome2 = try XCTUnwrap(byName2["NotchBox-2.0.dmg"])
        XCTAssertNil(chrome2.progress)
        XCTAssertEqual(try XCTUnwrap(chrome2.bytesPerSecond), 250_000, accuracy: 1.0)

        let firefox2 = try XCTUnwrap(byName2["dataset.tar.gz"])
        XCTAssertNil(firefox2.progress)
        XCTAssertEqual(try XCTUnwrap(firefox2.bytesPerSecond), 100_000, accuracy: 1.0)

        let aria2_2 = try XCTUnwrap(byName2["ubuntu.iso"])
        XCTAssertNil(aria2_2.progress)
        XCTAssertEqual(try XCTUnwrap(aria2_2.bytesPerSecond), 200_000, accuracy: 1.0)
    }

    func testScanSafariDownloadBundleWithInfoPlistComputesRealProgress() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let bundleURL = dir.appendingPathComponent("XcodeTools.dmg.download", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let payloadURL = bundleURL.appendingPathComponent("XcodeTools.dmg")
        try Data(repeating: 0xAA, count: 250_000).write(to: payloadURL)

        let plistDict: [String: Any] = [
            "DownloadEntryProgressBytesSoFar": 250_000,
            "DownloadEntryProgressTotalToLoad": 1_000_000
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try plistData.write(to: bundleURL.appendingPathComponent("Info.plist"))

        let result = TransfersScanner.scanDirectory(dir, previousSamples: [:], now: Date())
        XCTAssertEqual(result.active.count, 1)

        let safari = try XCTUnwrap(result.active.first)
        XCTAssertEqual(safari.name, "XcodeTools.dmg")
        XCTAssertEqual(safari.source, .browserDownload)
        XCTAssertEqual(safari.sourceLabel, "Safari")
        XCTAssertEqual(safari.bytesReceived, 250_000)
        XCTAssertEqual(safari.totalBytes, 1_000_000)
        XCTAssertEqual(try XCTUnwrap(safari.progress), 0.25, accuracy: 0.0001)

        // Safari bundle without Info.plist should still report payload bytes with nil progress.
        let noPlistBundle = dir.appendingPathComponent("Archive.zip.download", isDirectory: true)
        try FileManager.default.createDirectory(at: noPlistBundle, withIntermediateDirectories: true)
        try Data(repeating: 0xBB, count: 65_536).write(to: noPlistBundle.appendingPathComponent("Archive.zip"))

        let result2 = TransfersScanner.scanDirectory(dir, previousSamples: [:], now: Date())
        let byName = Dictionary(uniqueKeysWithValues: result2.active.map { ($0.name, $0) })
        let noPlist = try XCTUnwrap(byName["Archive.zip"])
        XCTAssertEqual(noPlist.bytesReceived, 65_536)
        XCTAssertNil(noPlist.totalBytes)
        XCTAssertNil(noPlist.progress)
    }

    func testIgnoresOrdinaryCompletedFiles() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("hello".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try Data(repeating: 0x01, count: 4096).write(to: dir.appendingPathComponent("report.pdf"))
        try Data(repeating: 0x02, count: 8192).write(to: dir.appendingPathComponent("Installer.dmg"))

        let result = TransfersScanner.scanDirectory(dir, previousSamples: [:], now: Date())
        XCTAssertTrue(result.active.isEmpty)
        XCTAssertTrue(result.samples.isEmpty)
    }

    func testByteAndSpeedFormattingHelpers() {
        XCTAssertEqual(TransfersMonitor.formatBytes(0), "0 B")
        XCTAssertEqual(TransfersMonitor.formatBytes(512), "512 B")
        XCTAssertEqual(TransfersMonitor.formatBytes(1_024), "1.0 KB")
        XCTAssertEqual(TransfersMonitor.formatBytes(1_536), "1.5 KB")
        XCTAssertEqual(TransfersMonitor.formatBytes(1_048_576), "1.0 MB")
        XCTAssertEqual(TransfersMonitor.formatBytes(1_610_612_736), "1.50 GB")

        XCTAssertEqual(TransfersMonitor.formatSpeed(0), "0 B/s")
        XCTAssertEqual(TransfersMonitor.formatSpeed(1_024), "1.0 KB/s")
        XCTAssertEqual(TransfersMonitor.formatSpeed(2_621_440), "2.5 MB/s")
    }

    func testIgnoresStaleAbandonedPartialFiles() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let staleURL = dir.appendingPathComponent("Unconfirmed 12345.crdownload")
        try Data(repeating: 0xAA, count: 4096).write(to: staleURL)
        let tenMinsAgo = Date().addingTimeInterval(-600)
        try FileManager.default.setAttributes([.modificationDate: tenMinsAgo], ofItemAtPath: staleURL.path)

        let freshURL = dir.appendingPathComponent("active.crdownload")
        try Data(repeating: 0xBB, count: 4096).write(to: freshURL)

        let (active, _) = TransfersScanner.scanDirectory(dir, now: Date(), maxStaleAge: 300)
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual(active.first?.name, "active")

        // Safari .download bundle with an old outer directory mtime but a freshly written inner payload must still be tracked.
        let bundleURL = dir.appendingPathComponent("BigArchive.zip.download", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let innerPayload = bundleURL.appendingPathComponent("BigArchive.zip")
        try Data(repeating: 0xCC, count: 8192).write(to: innerPayload)
        try FileManager.default.setAttributes([.modificationDate: tenMinsAgo], ofItemAtPath: bundleURL.path)

        let (activeWithBundle, _) = TransfersScanner.scanDirectory(dir, now: Date(), maxStaleAge: 300)
        XCTAssertTrue(activeWithBundle.contains(where: { $0.name == "BigArchive.zip" }))
    }
}
