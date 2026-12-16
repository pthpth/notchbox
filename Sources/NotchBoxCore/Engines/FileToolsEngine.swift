import AppKit
import Foundation
import AVFoundation
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

public enum FileToolAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case compressImage = "image.compress"
    case convertJPEG = "image.jpeg"
    case convertPNG = "image.png"
    case convertHEIC = "image.heic"
    case resizeImage = "image.resize"
    case rotateRight = "image.rotate"
    case stripMetadata = "image.strip"
    case removeBackground = "image.cutout"
    case ocrImage = "image.ocr"
    case makeICNS = "image.icns"
    case scanQR = "image.qr"

    case mergePDF = "pdf.merge"
    case splitPDF = "pdf.split"
    case pdfToPNG = "pdf.images"
    case extractPDFText = "pdf.text"
    case searchablePDF = "pdf.ocr"
    case watermarkPDF = "pdf.watermark"
    case pageNumbersPDF = "pdf.pagenumbers"

    case convertVideoMP4 = "video.mp4"
    case extractAudioM4A = "video.audio"
    case grabVideoFrame = "video.frame"
    case convertAudioWAV = "audio.wav"

    case zipFiles = "archive.zip"
    case unzipArchive = "archive.unzip"
    case batchRename = "any.rename"

    public var id: String { rawValue }

    public var category: String {
        if rawValue.hasPrefix("image.") { return "Image & Vision" }
        if rawValue.hasPrefix("pdf.") { return "PDF" }
        if rawValue.hasPrefix("video.") || rawValue.hasPrefix("audio.") { return "Video & Audio" }
        return "Archive & Batch"
    }

    public var title: String {
        switch self {
        case .compressImage: return "Compress Image"
        case .convertJPEG: return "Convert to JPEG"
        case .convertPNG: return "Convert to PNG"
        case .convertHEIC: return "Convert to HEIC"
        case .resizeImage: return "Resize Image"
        case .rotateRight: return "Rotate 90° CW"
        case .stripMetadata: return "Strip EXIF / GPS"
        case .removeBackground: return "Remove Background"
        case .ocrImage: return "Extract Text (OCR)"
        case .makeICNS: return "Make macOS .icns"
        case .scanQR: return "Read QR / Barcodes"
        case .mergePDF: return "Merge into PDF"
        case .splitPDF: return "Split PDF Ranges"
        case .pdfToPNG: return "PDF Pages → PNG"
        case .extractPDFText: return "Extract PDF Text"
        case .searchablePDF: return "OCR Searchable PDF"
        case .watermarkPDF: return "Watermark PDF"
        case .pageNumbersPDF: return "Add Page Numbers"
        case .convertVideoMP4: return "Transcode MP4 (1080p)"
        case .extractAudioM4A: return "Extract Audio (.m4a)"
        case .grabVideoFrame: return "Grab Thumbnail Frame"
        case .convertAudioWAV: return "Convert Audio → WAV"
        case .zipFiles: return "Compress to .zip"
        case .unzipArchive: return "Extract Archive"
        case .batchRename: return "Batch Rename"
        }
    }

    public var symbolName: String {
        switch self {
        case .compressImage: return "arrow.down.right.and.arrow.up.left"
        case .convertJPEG, .convertPNG, .convertHEIC: return "photo.badge.arrow.down"
        case .resizeImage: return "aspectratio"
        case .rotateRight: return "rotate.right"
        case .stripMetadata: return "location.slash"
        case .removeBackground: return "person.crop.rectangle"
        case .ocrImage: return "doc.text.viewfinder"
        case .makeICNS: return "app.dashed"
        case .scanQR: return "qrcode.viewfinder"
        case .mergePDF: return "doc.on.doc"
        case .splitPDF: return "scissors"
        case .pdfToPNG: return "photo.on.rectangle"
        case .extractPDFText: return "text.alignleft"
        case .searchablePDF: return "magnifyingglass.circle"
        case .watermarkPDF: return "signature"
        case .pageNumbersPDF: return "number"
        case .convertVideoMP4: return "film"
        case .extractAudioM4A, .convertAudioWAV: return "waveform"
        case .grabVideoFrame: return "photo.artframe"
        case .zipFiles, .unzipArchive: return "doc.zipper"
        case .batchRename: return "character.cursor.ibeam"
        }
    }
}

public struct FileToolConfig: Codable, Equatable, Sendable {
    public var jpegQuality: Double = 0.78
    public var resizeScalePercent: Double = 50.0
    public var pdfSplitRanges: String = "1"
    public var watermarkText: String = "CONFIDENTIAL"
    public var renamePrefix: String = "item"
    public var renameStartIndex: Int = 1

    public init() {}
}

public struct FileRecipe: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var steps: [FileToolAction]
    public var config: FileToolConfig

    public init(id: UUID = UUID(), name: String, steps: [FileToolAction], config: FileToolConfig = FileToolConfig()) {
        self.id = id
        self.name = name
        self.steps = steps
        self.config = config
    }
}

public struct FileJobRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var actionTitle: String
    public var inputPaths: [String]
    public var outputPaths: [String]
    public var renamePairs: [[String]] // [oldPath, newPath]
    public var inputBytes: Int64
    public var outputBytes: Int64
    public var succeeded: Bool
    public var message: String
    public var createdAt: Date
    public var undone: Bool

    public init(
        id: UUID = UUID(),
        actionTitle: String,
        inputPaths: [String],
        outputPaths: [String],
        renamePairs: [[String]] = [],
        inputBytes: Int64 = 0,
        outputBytes: Int64 = 0,
        succeeded: Bool,
        message: String,
        createdAt: Date = Date(),
        undone: Bool = false
    ) {
        self.id = id
        self.actionTitle = actionTitle
        self.inputPaths = inputPaths
        self.outputPaths = outputPaths
        self.renamePairs = renamePairs
        self.inputBytes = inputBytes
        self.outputBytes = outputBytes
        self.succeeded = succeeded
        self.message = message
        self.createdAt = createdAt
        self.undone = undone
    }
}

public struct WatchFolderRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var folderPath: String
    public var recipeID: UUID
    public var enabled: Bool

    public init(id: UUID = UUID(), folderPath: String, recipeID: UUID, enabled: Bool = true) {
        self.id = id
        self.folderPath = folderPath
        self.recipeID = recipeID
        self.enabled = enabled
    }
}

public enum FileToolsError: LocalizedError {
    case invalidInput(String)
    case processingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let msg), .processingFailed(let msg): return msg
        }
    }
}

public enum FileToolsEngine {
    public static func execute(
        action: FileToolAction,
        inputs: [URL],
        config: FileToolConfig = FileToolConfig(),
        outputFolder: URL? = nil
    ) async throws -> (outputs: [URL], renamePairs: [(old: URL, new: URL)], summary: String) {
        guard !inputs.isEmpty else {
            throw FileToolsError.invalidInput("No input files selected.")
        }

        switch action {
        case .compressImage:
            let outs = try inputs.map { try encodeImage($0, utType: UTType.jpeg.identifier, ext: "jpg", quality: config.jpegQuality, stripMeta: false, outDir: outputFolder, suffix: "-compressed") }
            return (outs, [], "Compressed \(outs.count) image(s)")

        case .convertJPEG:
            let outs = try inputs.map { try encodeImage($0, utType: UTType.jpeg.identifier, ext: "jpg", quality: max(0.85, config.jpegQuality), stripMeta: false, outDir: outputFolder, suffix: "") }
            return (outs, [], "Converted \(outs.count) image(s) to JPEG")

        case .convertPNG:
            let outs = try inputs.map { try encodeImage($0, utType: UTType.png.identifier, ext: "png", quality: 1.0, stripMeta: false, outDir: outputFolder, suffix: "") }
            return (outs, [], "Converted \(outs.count) image(s) to PNG")

        case .convertHEIC:
            let outs = try inputs.map { try encodeImage($0, utType: UTType.heic.identifier, ext: "heic", quality: config.jpegQuality, stripMeta: false, outDir: outputFolder, suffix: "") }
            return (outs, [], "Converted \(outs.count) image(s) to HEIC")

        case .stripMetadata:
            let outs = try inputs.map { url -> URL in
                let ext = url.pathExtension.lowercased()
                let ut = ext == "png" ? UTType.png.identifier : UTType.jpeg.identifier
                return try encodeImage(url, utType: ut, ext: ext.isEmpty ? "jpg" : ext, quality: 0.92, stripMeta: true, outDir: outputFolder, suffix: "-clean")
            }
            return (outs, [], "Stripped metadata from \(outs.count) image(s)")

        case .resizeImage:
            let scale = max(0.05, min(4.0, config.resizeScalePercent / 100.0))
            let outs = try inputs.map { try resizeImageFile($0, scale: scale, outDir: outputFolder) }
            return (outs, [], "Resized \(outs.count) image(s) to \(Int(config.resizeScalePercent))%")

        case .rotateRight:
            let outs = try inputs.map { try rotateImage90CW($0, outDir: outputFolder) }
            return (outs, [], "Rotated \(outs.count) image(s)")

        case .removeBackground:
            let outs = try inputs.map { try removeForegroundSubject($0, outDir: outputFolder) }
            return (outs, [], "Cut out subject from \(outs.count) image(s)")

        case .ocrImage:
            var outs: [URL] = []
            var combined: [String] = []
            for url in inputs {
                let text = try recognizeTextInImageURL(url)
                combined.append(text)
                let dest = uniqueOutputURL(for: url, suffix: "-ocr", ext: "txt", outDir: outputFolder)
                try text.write(to: dest, atomically: true, encoding: .utf8)
                outs.append(dest)
            }
            if !combined.isEmpty {
                let joined = combined.joined(separator: "\n\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(joined, forType: .string)
            }
            return (outs, [], "Recognized text & copied to clipboard")

        case .makeICNS:
            let outs = try inputs.map { try buildICNS(from: $0, outDir: outputFolder) }
            return (outs, [], "Generated \(outs.count) .icns file(s)")

        case .scanQR:
            var payloads: [String] = []
            for url in inputs {
                payloads.append(contentsOf: try readBarcodes(in: url))
            }
            guard !payloads.isEmpty else {
                throw FileToolsError.processingFailed("No QR code or barcode detected.")
            }
            let text = payloads.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let dest = uniqueOutputURL(for: inputs[0], suffix: "-qrcodes", ext: "txt", outDir: outputFolder)
            try text.write(to: dest, atomically: true, encoding: .utf8)
            return ([dest], [], "Decoded \(payloads.count) code(s) & copied")

        case .mergePDF:
            let dest = try mergeIntoPDF(inputs, outDir: outputFolder)
            return ([dest], [], "Merged \(inputs.count) file(s) into \(dest.lastPathComponent)")

        case .splitPDF:
            var outs: [URL] = []
            for url in inputs {
                outs.append(contentsOf: try splitPDF(url, rangesSpec: config.pdfSplitRanges, outDir: outputFolder))
            }
            return (outs, [], "Created \(outs.count) split PDF(s)")

        case .pdfToPNG:
            var outs: [URL] = []
            for url in inputs {
                outs.append(contentsOf: try renderPDFPagesToPNG(url, outDir: outputFolder))
            }
            return (outs, [], "Rendered \(outs.count) page PNG(s)")

        case .extractPDFText:
            let outs = try inputs.map { try extractPDFText($0, outDir: outputFolder) }
            return (outs, [], "Extracted text from \(outs.count) PDF(s)")

        case .searchablePDF:
            let outs = try inputs.map { try makeSearchablePDF($0, outDir: outputFolder) }
            return (outs, [], "Created \(outs.count) searchable OCR PDF(s)")

        case .watermarkPDF:
            let outs = try inputs.map { try stampPDF($0, watermark: config.watermarkText, addPageNumbers: false, outDir: outputFolder) }
            return (outs, [], "Watermarked \(outs.count) PDF(s)")

        case .pageNumbersPDF:
            let outs = try inputs.map { try stampPDF($0, watermark: nil, addPageNumbers: true, outDir: outputFolder) }
            return (outs, [], "Numbered pages in \(outs.count) PDF(s)")

        case .convertVideoMP4:
            var outs: [URL] = []
            for url in inputs {
                outs.append(try await exportAVAsset(url, preset: AVAssetExportPreset1920x1080, fileType: .mp4, ext: "mp4", suffix: "-1080p", outDir: outputFolder))
            }
            return (outs, [], "Transcoded \(outs.count) MP4 video(s)")

        case .extractAudioM4A:
            var outs: [URL] = []
            for url in inputs {
                outs.append(try await exportAVAsset(url, preset: AVAssetExportPresetAppleM4A, fileType: .m4a, ext: "m4a", suffix: "-audio", outDir: outputFolder))
            }
            return (outs, [], "Extracted audio from \(outs.count) file(s)")

        case .grabVideoFrame:
            var outs: [URL] = []
            for url in inputs {
                outs.append(try await grabFrame(from: url, outDir: outputFolder))
            }
            return (outs, [], "Captured frame from \(outs.count) video(s)")

        case .convertAudioWAV:
            let outs = try inputs.map { try convertAudioToWAV($0, outDir: outputFolder) }
            return (outs, [], "Converted \(outs.count) audio file(s) to WAV")

        case .zipFiles:
            let dest = try createZipArchive(inputs, outDir: outputFolder)
            return ([dest], [], "Created \(dest.lastPathComponent)")

        case .unzipArchive:
            let outs = try inputs.map { try extractZipArchive($0, outDir: outputFolder) }
            return (outs, [], "Extracted \(outs.count) archive(s)")

        case .batchRename:
            let pairs = try batchRenameFiles(inputs, prefix: config.renamePrefix, startIndex: config.renameStartIndex)
            return (pairs.map(\.new), pairs, "Renamed \(pairs.count) file(s)")
        }
    }

    // MARK: - Helpers

    public static func uniqueOutputURL(for input: URL, suffix: String, ext: String, outDir: URL?) -> URL {
        let dir = outDir ?? input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent + suffix
        var candidate = dir.appendingPathComponent(stem).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)-\(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    public static func loadCGImage(_ url: URL) throws -> (CGImage, [String: Any]) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw FileToolsError.invalidInput("Could not decode image: \(url.lastPathComponent)")
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]) ?? [:]
        return (cg, props)
    }

    public static func writeCGImage(_ cg: CGImage, to dest: URL, utType: String, quality: Double, metadata: [String: Any]?) throws {
        guard let dst = CGImageDestinationCreateWithURL(dest as CFURL, utType as CFString, 1, nil) else {
            throw FileToolsError.processingFailed("Image format \(utType) unavailable on this Mac.")
        }
        var opts: [String: Any] = metadata ?? [:]
        opts[kCGImageDestinationLossyCompressionQuality as String] = quality
        CGImageDestinationAddImage(dst, cg, opts as CFDictionary)
        guard CGImageDestinationFinalize(dst) else {
            throw FileToolsError.processingFailed("Failed writing \(dest.lastPathComponent)")
        }
    }

    private static func encodeImage(_ url: URL, utType: String, ext: String, quality: Double, stripMeta: Bool, outDir: URL?, suffix: String) throws -> URL {
        let (cg, props) = try loadCGImage(url)
        var keptMeta: [String: Any]? = stripMeta ? [:] : props
        if stripMeta {
            keptMeta?[kCGImagePropertyExifDictionary as String] = nil
            keptMeta?[kCGImagePropertyGPSDictionary as String] = nil
            keptMeta?[kCGImagePropertyTIFFDictionary as String] = nil
        }
        let dest = uniqueOutputURL(for: url, suffix: suffix, ext: ext, outDir: outDir)
        try writeCGImage(cg, to: dest, utType: utType, quality: quality, metadata: stripMeta ? nil : keptMeta)
        return dest
    }

    private static func resizeImageFile(_ url: URL, scale: Double, outDir: URL?) throws -> URL {
        let (cg, _) = try loadCGImage(url)
        let newW = max(1, Int(Double(cg.width) * scale))
        let newH = max(1, Int(Double(cg.height) * scale))
        let colorSpace = cg.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FileToolsError.processingFailed("Could not allocate bitmap context.")
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        guard let outCG = ctx.makeImage() else {
            throw FileToolsError.processingFailed("Resize render failed.")
        }
        let ext = url.pathExtension.lowercased() == "png" ? "png" : "jpg"
        let ut = ext == "png" ? UTType.png.identifier : UTType.jpeg.identifier
        let dest = uniqueOutputURL(for: url, suffix: "-\(newW)x\(newH)", ext: ext, outDir: outDir)
        try writeCGImage(outCG, to: dest, utType: ut, quality: 0.88, metadata: nil)
        return dest
    }

    private static func rotateImage90CW(_ url: URL, outDir: URL?) throws -> URL {
        let (cg, _) = try loadCGImage(url)
        let ci = CIImage(cgImage: cg).oriented(.right)
        let context = CIContext()
        guard let outCG = context.createCGImage(ci, from: ci.extent) else {
            throw FileToolsError.processingFailed("Rotation failed.")
        }
        let ext = url.pathExtension.lowercased() == "png" ? "png" : "jpg"
        let ut = ext == "png" ? UTType.png.identifier : UTType.jpeg.identifier
        let dest = uniqueOutputURL(for: url, suffix: "-rotated", ext: ext, outDir: outDir)
        try writeCGImage(outCG, to: dest, utType: ut, quality: 0.90, metadata: nil)
        return dest
    }

    private static func removeForegroundSubject(_ url: URL, outDir: URL?) throws -> URL {
        let (cg, _) = try loadCGImage(url)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first else {
            throw FileToolsError.processingFailed("No foreground subject found in \(url.lastPathComponent).")
        }
        let pixelBuffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances,
            from: handler,
            croppedToInstancesExtent: true
        )
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        let ctx = CIContext()
        guard let outCG = ctx.createCGImage(ci, from: ci.extent) else {
            throw FileToolsError.processingFailed("Could not encode cutout image.")
        }
        let dest = uniqueOutputURL(for: url, suffix: "-cutout", ext: "png", outDir: outDir)
        try writeCGImage(outCG, to: dest, utType: UTType.png.identifier, quality: 1.0, metadata: nil)
        return dest
    }

    public static func recognizeTextInCGImage(_ cg: CGImage) throws -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }

    public static func recognizeTextInImageURL(_ url: URL) throws -> String {
        let (cg, _) = try loadCGImage(url)
        let text = try recognizeTextInCGImage(cg)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw FileToolsError.processingFailed("No readable text found in \(url.lastPathComponent).")
        }
        return text
    }

    private static func readBarcodes(in url: URL) throws -> [String] {
        let (cg, _) = try loadCGImage(url)
        let req = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])
        return (req.results ?? []).compactMap(\.payloadStringValue)
    }

    public static func generateQRCodeImage(from string: String, pixels: CGFloat = 512) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = pixels / max(1, output.extent.width)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: pixels, height: pixels))
    }

    private static func buildICNS(from url: URL, outDir: URL?) throws -> URL {
        let (cg, _) = try loadCGImage(url)
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("NotchBoxIcon-\(UUID().uuidString)")
        let iconsetDir = tempRoot.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let specs: [(Int, String)] = [
            (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
        ]
        for (px, name) in specs {
            guard let ctx = CGContext(
                data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: px, height: px))
            if let iconCG = ctx.makeImage() {
                try writeCGImage(iconCG, to: iconsetDir.appendingPathComponent(name), utType: UTType.png.identifier, quality: 1.0, metadata: nil)
            }
        }

        let dest = uniqueOutputURL(for: url, suffix: "", ext: "icns", outDir: outDir)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        proc.arguments = ["-c", "icns", iconsetDir.path, "-o", dest.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: dest.path) else {
            throw FileToolsError.processingFailed("iconutil failed to build .icns.")
        }
        return dest
    }

    // MARK: - PDF Operations

    private static func mergeIntoPDF(_ inputs: [URL], outDir: URL?) throws -> URL {
        let merged = PDFDocument()
        var pageIndex = 0
        for url in inputs {
            if url.pathExtension.lowercased() == "pdf", let doc = PDFDocument(url: url) {
                for i in 0..<doc.pageCount {
                    if let p = doc.page(at: i)?.copy() as? PDFPage {
                        merged.insert(p, at: pageIndex)
                        pageIndex += 1
                    }
                }
            } else if let img = NSImage(contentsOf: url), let page = PDFPage(image: img) {
                merged.insert(page, at: pageIndex)
                pageIndex += 1
            }
        }
        guard merged.pageCount > 0 else {
            throw FileToolsError.invalidInput("No valid PDF pages or images to merge.")
        }
        let dest = uniqueOutputURL(for: inputs[0], suffix: "-merged", ext: "pdf", outDir: outDir)
        guard merged.write(to: dest) else {
            throw FileToolsError.processingFailed("Failed writing merged PDF.")
        }
        return dest
    }

    private static func parsePageRanges(_ spec: String, totalPages: Int) throws -> [ClosedRange<Int>] {
        let parts = spec.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else {
            return (1...totalPages).map { $0...$0 }
        }
        var ranges: [ClosedRange<Int>] = []
        for part in parts {
            if part.contains("-") {
                let bounds = part.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                let start = Int(bounds.first ?? "") ?? 1
                let end = (bounds.count > 1 && !bounds[1].isEmpty) ? (Int(bounds[1]) ?? totalPages) : totalPages
                let clampedStart = max(1, min(totalPages, start))
                let clampedEnd = max(clampedStart, min(totalPages, end))
                ranges.append(clampedStart...clampedEnd)
            } else if let single = Int(part), single >= 1 && single <= totalPages {
                ranges.append(single...single)
            }
        }
        if ranges.isEmpty {
            throw FileToolsError.invalidInput("Invalid page range '\(spec)' for \(totalPages)-page PDF.")
        }
        return ranges
    }

    private static func splitPDF(_ url: URL, rangesSpec: String, outDir: URL?) throws -> [URL] {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw FileToolsError.invalidInput("Cannot open PDF: \(url.lastPathComponent)")
        }
        let ranges = try parsePageRanges(rangesSpec, totalPages: doc.pageCount)
        var outputs: [URL] = []
        for r in ranges {
            let sub = PDFDocument()
            var idx = 0
            for p in r {
                if let page = doc.page(at: p - 1)?.copy() as? PDFPage {
                    sub.insert(page, at: idx)
                    idx += 1
                }
            }
            let label = r.lowerBound == r.upperBound ? "-p\(r.lowerBound)" : "-p\(r.lowerBound)-\(r.upperBound)"
            let dest = uniqueOutputURL(for: url, suffix: label, ext: "pdf", outDir: outDir)
            if sub.write(to: dest) {
                outputs.append(dest)
            }
        }
        return outputs
    }

    private static func renderPDFPagesToPNG(_ url: URL, outDir: URL?) throws -> [URL] {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw FileToolsError.invalidInput("Cannot open PDF: \(url.lastPathComponent)")
        }
        var outputs: [URL] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let cg = try renderPDFPage(page, dpi: 144)
            let dest = uniqueOutputURL(for: url, suffix: "-page\(i + 1)", ext: "png", outDir: outDir)
            try writeCGImage(cg, to: dest, utType: UTType.png.identifier, quality: 1.0, metadata: nil)
            outputs.append(dest)
        }
        return outputs
    }

    private static func renderPDFPage(_ page: PDFPage, dpi: CGFloat) throws -> CGImage {
        let bounds = page.bounds(for: .mediaBox)
        let scale = dpi / 72.0
        let w = max(1, Int(bounds.width * scale))
        let h = max(1, Int(bounds.height * scale))
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FileToolsError.processingFailed("Could not allocate PDF render buffer.")
        }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)
        guard let cg = ctx.makeImage() else {
            throw FileToolsError.processingFailed("Failed rendering PDF page.")
        }
        return cg
    }

    private static func extractPDFText(_ url: URL, outDir: URL?) throws -> URL {
        guard let doc = PDFDocument(url: url) else {
            throw FileToolsError.invalidInput("Cannot open PDF: \(url.lastPathComponent)")
        }
        let text = doc.string ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FileToolsError.processingFailed("PDF contains no selectable text (try OCR Searchable PDF).")
        }
        let dest = uniqueOutputURL(for: url, suffix: "-text", ext: "txt", outDir: outDir)
        try text.write(to: dest, atomically: true, encoding: .utf8)
        return dest
    }

    private static func makeSearchablePDF(_ url: URL, outDir: URL?) throws -> URL {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw FileToolsError.invalidInput("Cannot open PDF: \(url.lastPathComponent)")
        }
        let dest = uniqueOutputURL(for: url, suffix: "-searchable", ext: "pdf", outDir: outDir)
        var mediaBox = doc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(dest as CFURL, mediaBox: &mediaBox, nil) else {
            throw FileToolsError.processingFailed("Could not create output PDF context.")
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var box = page.bounds(for: .mediaBox)
            let cg = try renderPDFPage(page, dpi: 150)
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            try? handler.perform([req])

            pdfCtx.beginPage(mediaBox: &box)
            pdfCtx.draw(cg, in: box)
            for obs in req.results ?? [] {
                guard let candidate = obs.topCandidates(1).first?.string else { continue }
                let bb = obs.boundingBox
                let rect = CGRect(
                    x: box.minX + bb.minX * box.width,
                    y: box.minY + bb.minY * box.height,
                    width: bb.width * box.width,
                    height: bb.height * box.height
                )
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: max(8, rect.height * 0.82)),
                    .foregroundColor: NSColor.clear
                ]
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: pdfCtx, flipped: false)
                (candidate as NSString).draw(in: rect, withAttributes: attrs)
                NSGraphicsContext.restoreGraphicsState()
            }
            pdfCtx.endPage()
        }
        pdfCtx.closePDF()
        return dest
    }

    private static func stampPDF(_ url: URL, watermark: String?, addPageNumbers: Bool, outDir: URL?) throws -> URL {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw FileToolsError.invalidInput("Cannot open PDF: \(url.lastPathComponent)")
        }
        let suffix = watermark != nil ? "-watermarked" : "-numbered"
        let dest = uniqueOutputURL(for: url, suffix: suffix, ext: "pdf", outDir: outDir)
        var firstBox = doc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(dest as CFURL, mediaBox: &firstBox, nil) else {
            throw FileToolsError.processingFailed("Could not open PDF writer.")
        }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var box = page.bounds(for: .mediaBox)
            pdfCtx.beginPage(mediaBox: &box)
            page.draw(with: .mediaBox, to: pdfCtx)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdfCtx, flipped: false)
            if let wm = watermark, !wm.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.boldSystemFont(ofSize: 44),
                    .foregroundColor: NSColor.gray.withAlphaComponent(0.22)
                ]
                let size = (wm as NSString).size(withAttributes: attrs)
                pdfCtx.saveGState()
                pdfCtx.translateBy(x: box.midX, y: box.midY)
                pdfCtx.rotate(by: .pi / 6)
                (wm as NSString).draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attrs)
                pdfCtx.restoreGState()
            }
            if addPageNumbers {
                let label = "\(i + 1) / \(doc.pageCount)"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                    .foregroundColor: NSColor.darkGray
                ]
                let size = (label as NSString).size(withAttributes: attrs)
                (label as NSString).draw(at: CGPoint(x: box.midX - size.width / 2, y: box.minY + 18), withAttributes: attrs)
            }
            NSGraphicsContext.restoreGraphicsState()
            pdfCtx.endPage()
        }
        pdfCtx.closePDF()
        return dest
    }

    // MARK: - Media & Archives

    private static func exportAVAsset(_ url: URL, preset: String, fileType: AVFileType, ext: String, suffix: String, outDir: URL?) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw FileToolsError.processingFailed("Cannot initialize AVAssetExportSession for \(url.lastPathComponent).")
        }
        let dest = uniqueOutputURL(for: url, suffix: suffix, ext: ext, outDir: outDir)
        session.outputURL = dest
        session.outputFileType = fileType
        session.shouldOptimizeForNetworkUse = true
        await session.export()
        if let err = session.error {
            throw FileToolsError.processingFailed(err.localizedDescription)
        }
        guard session.status == .completed else {
            throw FileToolsError.processingFailed("Export ended with status \(session.status.rawValue).")
        }
        return dest
    }

    private static func grabFrame(from url: URL, outDir: URL?) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = max(0, min(1.0, CMTimeGetSeconds(duration) * 0.25))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let cg = try gen.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
        let dest = uniqueOutputURL(for: url, suffix: "-frame", ext: "png", outDir: outDir)
        try writeCGImage(cg, to: dest, utType: UTType.png.identifier, quality: 1.0, metadata: nil)
        return dest
    }

    private static func convertAudioToWAV(_ url: URL, outDir: URL?) throws -> URL {
        let inFile = try AVAudioFile(forReading: url)
        let format = inFile.processingFormat
        let dest = uniqueOutputURL(for: url, suffix: "", ext: "wav", outDir: outDir)
        let outFile = try AVAudioFile(forWriting: dest, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw FileToolsError.processingFailed("Audio buffer allocation failed.")
        }
        while inFile.framePosition < inFile.length {
            try inFile.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try outFile.write(from: buffer)
        }
        return dest
    }

    private static func createZipArchive(_ inputs: [URL], outDir: URL?) throws -> URL {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("NotchBoxZip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        for u in inputs {
            let target = staging.appendingPathComponent(u.lastPathComponent)
            try FileManager.default.copyItem(at: u, to: target)
        }
        let base = inputs.count == 1 ? inputs[0] : inputs[0].deletingLastPathComponent().appendingPathComponent("Archive")
        let dest = uniqueOutputURL(for: base, suffix: "", ext: "zip", outDir: outDir)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--sequesterRsrc", staging.path, dest.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw FileToolsError.processingFailed("ditto failed creating zip archive.")
        }
        return dest
    }

    private static func extractZipArchive(_ url: URL, outDir: URL?) throws -> URL {
        let destFolder = uniqueOutputURL(for: url, suffix: "-extracted", ext: "folder", outDir: outDir).deletingPathExtension()
        try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-x", "-k", url.path, destFolder.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw FileToolsError.processingFailed("ditto failed extracting \(url.lastPathComponent).")
        }
        return destFolder
    }

    private static func batchRenameFiles(_ inputs: [URL], prefix: String, startIndex: Int) throws -> [(old: URL, new: URL)] {
        var pairs: [(old: URL, new: URL)] = []
        let cleanPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "file" : prefix
        for (idx, url) in inputs.enumerated() {
            let num = String(format: "%03d", startIndex + idx)
            let ext = url.pathExtension
            let newName = ext.isEmpty ? "\(cleanPrefix)-\(num)" : "\(cleanPrefix)-\(num).\(ext)"
            let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
            if dest != url {
                try FileManager.default.moveItem(at: url, to: dest)
                pairs.append((old: url, new: dest))
            }
        }
        return pairs
    }

    public static func totalBytes(of urls: [URL]) -> Int64 {
        urls.reduce(0) { acc, u in
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return acc + Int64(size)
        }
    }
}

@MainActor
public final class FileToolsStore: ObservableObject {
    public static let shared = FileToolsStore()

    @Published public var selectedFiles: [URL] = []
    @Published public var config = FileToolConfig()
    @Published public var isRunning: Bool = false
    @Published public var history: [FileJobRecord] = []
    @Published public var recipes: [FileRecipe] = []
    @Published public var watchRules: [WatchFolderRule] = []

    private let historyFile = "file-job-history.json"
    private let recipesFile = "file-recipes.json"
    private let watchFile = "watch-folders.json"
    private var watchTimer: Timer?
    private var seenWatchFiles: [UUID: Set<String>] = [:]

    public init() {
        history = AppPaths.loadJSON([FileJobRecord].self, from: historyFile) ?? []
        if let savedRecipes = AppPaths.loadJSON([FileRecipe].self, from: recipesFile), !savedRecipes.isEmpty {
            recipes = savedRecipes
        } else {
            recipes = [
                FileRecipe(name: "Web Ready JPEG", steps: [.resizeImage, .compressImage, .stripMetadata]),
                FileRecipe(name: "Clean PNG Cutout", steps: [.removeBackground, .stripMetadata])
            ]
        }
        watchRules = AppPaths.loadJSON([WatchFolderRule].self, from: watchFile) ?? []
        startWatchFolderLoop()
    }

    public func addFiles(_ urls: [URL]) {
        for u in urls where !selectedFiles.contains(u) {
            selectedFiles.append(u)
        }
    }

    public func run(action: FileToolAction, inputs: [URL]? = nil, outputFolder: URL? = nil) async {
        let targets = inputs ?? selectedFiles
        guard !targets.isEmpty else { return }
        isRunning = true
        let activityID = "filejob.\(UUID().uuidString)"
        LiveActivityCenter.shared.upsert(
            LiveActivityItem(
                id: activityID,
                label: action.title,
                symbolName: action.symbolName,
                trailing: .progress(0.35),
                targetTab: nil,
                priority: 80
            )
        )
        let inBytes = FileToolsEngine.totalBytes(of: targets)

        do {
            let result = try await FileToolsEngine.execute(action: action, inputs: targets, config: config, outputFolder: outputFolder)
            let outBytes = FileToolsEngine.totalBytes(of: result.outputs)
            let record = FileJobRecord(
                actionTitle: action.title,
                inputPaths: targets.map(\.path),
                outputPaths: result.outputs.map(\.path),
                renamePairs: result.renamePairs.map { [$0.old.path, $0.new.path] },
                inputBytes: inBytes,
                outputBytes: outBytes,
                succeeded: true,
                message: result.summary
            )
            recordJob(record)
            NoticeCenter.shared.post(
                NotchNotice(title: action.title, subtitle: result.summary, symbolName: "checkmark.circle.fill", colorName: "green", source: "Files")
            )
        } catch {
            let record = FileJobRecord(
                actionTitle: action.title,
                inputPaths: targets.map(\.path),
                outputPaths: [],
                inputBytes: inBytes,
                succeeded: false,
                message: error.localizedDescription
            )
            recordJob(record)
            NoticeCenter.shared.post(
                NotchNotice(title: "\(action.title) failed", subtitle: error.localizedDescription, symbolName: "exclamationmark.triangle.fill", colorName: "red", source: "Files")
            )
        }

        LiveActivityCenter.shared.remove(id: activityID)
        isRunning = false
    }

    public func runRecipe(_ recipe: FileRecipe, inputs: [URL]? = nil, outputFolder: URL? = nil) async {
        var current = inputs ?? selectedFiles
        guard !current.isEmpty else { return }
        isRunning = true
        let inBytes = FileToolsEngine.totalBytes(of: current)
        do {
            for step in recipe.steps {
                let res = try await FileToolsEngine.execute(action: step, inputs: current, config: recipe.config, outputFolder: outputFolder)
                current = res.outputs
            }
            let outBytes = FileToolsEngine.totalBytes(of: current)
            recordJob(
                FileJobRecord(
                    actionTitle: "Recipe: \(recipe.name)",
                    inputPaths: (inputs ?? selectedFiles).map(\.path),
                    outputPaths: current.map(\.path),
                    inputBytes: inBytes,
                    outputBytes: outBytes,
                    succeeded: true,
                    message: "Completed \(recipe.steps.count) step(s) → \(current.count) file(s)"
                )
            )
            NoticeCenter.shared.post(
                NotchNotice(title: "Recipe finished", subtitle: recipe.name, symbolName: "checkmark.circle.fill", colorName: "green", source: "Recipes")
            )
        } catch {
            NoticeCenter.shared.post(
                NotchNotice(title: "Recipe failed", subtitle: error.localizedDescription, symbolName: "exclamationmark.triangle.fill", colorName: "red", source: "Recipes")
            )
        }
        isRunning = false
    }

    public func undo(_ job: FileJobRecord) {
        guard let idx = history.firstIndex(where: { $0.id == job.id }), !history[idx].undone else { return }
        if !job.renamePairs.isEmpty {
            for pair in job.renamePairs where pair.count == 2 {
                try? FileManager.default.moveItem(atPath: pair[1], toPath: pair[0])
            }
        } else {
            for path in job.outputPaths {
                let u = URL(fileURLWithPath: path)
                try? FileManager.default.trashItem(at: u, resultingItemURL: nil)
            }
        }
        history[idx].undone = true
        AppPaths.saveJSON(history, to: historyFile)
        NoticeCenter.shared.post(NotchNotice(title: "Undid \(job.actionTitle)", subtitle: "Originals untouched", symbolName: "arrow.uturn.backward.circle.fill", colorName: "orange", source: "Files"))
    }

    public func addRecipe(name: String, steps: [FileToolAction]) {
        guard !name.isEmpty, !steps.isEmpty else { return }
        recipes.append(FileRecipe(name: name, steps: steps, config: config))
        AppPaths.saveJSON(recipes, to: recipesFile)
    }

    public func deleteRecipe(_ id: UUID) {
        recipes.removeAll { $0.id == id }
        AppPaths.saveJSON(recipes, to: recipesFile)
    }

    public func addWatchFolder(_ folder: URL, recipeID: UUID) {
        let rule = WatchFolderRule(folderPath: folder.path, recipeID: recipeID)
        watchRules.append(rule)
        seedSeenFiles(for: rule)
        AppPaths.saveJSON(watchRules, to: watchFile)
    }

    public func removeWatchRule(_ id: UUID) {
        watchRules.removeAll { $0.id == id }
        seenWatchFiles.removeValue(forKey: id)
        AppPaths.saveJSON(watchRules, to: watchFile)
    }

    private func recordJob(_ record: FileJobRecord) {
        history.insert(record, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        AppPaths.saveJSON(history, to: historyFile)
    }

    private func seedSeenFiles(for rule: WatchFolderRule) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rule.folderPath)) ?? []
        seenWatchFiles[rule.id] = Set(names)
    }

    private func startWatchFolderLoop() {
        for r in watchRules { seedSeenFiles(for: r) }
        watchTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollWatchFolders()
            }
        }
    }

    private func pollWatchFolders() async {
        guard !isRunning else { return }
        for rule in watchRules where rule.enabled {
            guard let recipe = recipes.first(where: { $0.id == rule.recipeID }) else { continue }
            let dirURL = URL(fileURLWithPath: rule.folderPath)
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: rule.folderPath) else { continue }
            var known = seenWatchFiles[rule.id] ?? []
            let newNames = items.filter { name in
                !name.hasPrefix(".") && name != "Processed by NotchBox" && !known.contains(name)
            }
            for n in items { known.insert(n) }
            seenWatchFiles[rule.id] = known

            if !newNames.isEmpty {
                let outDir = dirURL.appendingPathComponent("Processed by NotchBox", isDirectory: true)
                try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
                let newURLs = newNames.map { dirURL.appendingPathComponent($0) }
                await runRecipe(recipe, inputs: newURLs, outputFolder: outDir)
            }
        }
    }
}
