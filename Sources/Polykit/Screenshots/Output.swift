import AppKit
import UniformTypeIdentifiers

enum Output {
    static func png(_ shot: Shot) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = 72 * shot.scale
        CGImageDestinationAddImage(dest, shot.image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func load(_ url: URL) -> Shot? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = info?[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        return Shot(image: image, scale: max(1, (dpi / 72).rounded()))
    }

    static func thumbnail(_ url: URL, pixels: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    @MainActor static func copy(_ shot: Shot) {
        guard let data = png(shot) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        // Some older apps only accept TIFF. It is large, so it is made only if one asks.
        item.setDataProvider(tiff, forTypes: [.tiff])
        tiff.png = data
        board.writeObjects([item])
        ClipboardStore.shared.ignoreCurrent()
    }

    @MainActor static func copy(text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private final class TIFFProvider: NSObject, NSPasteboardItemDataProvider {
        var png: Data?
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            if let png, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { item.setData(tiff, forType: type) }
        }
        func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {}
    }
    @MainActor private static let tiff = TIFFProvider()

    /// Writes a file and returns where. `old` is overwritten if it is still there, so one screenshot stays one file.
    static func save(_ shot: Shot, over old: URL? = nil, in folder: URL = Settings.saveFolder) throws -> URL {
        let kind = Settings.fileType
        guard let data = kind == "jpg" ? jpeg(shot) : png(shot) else { throw CocoaError(.fileWriteUnknown) }
        let files = FileManager.default
        if let old, old.pathExtension == kind, files.fileExists(atPath: old.path) {
            try data.write(to: old)
            return old
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = name()
        for i in 1...99 {
            let url = folder.appending(path: i == 1 ? "\(base).\(kind)" : "\(base) \(i).\(kind)")
            // Never replaces a file that is already there.
            do { try data.write(to: url, options: .withoutOverwriting); return url }
            catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// JPG has no transparency, so rounded window corners get a white background instead of a black one.
    private static func jpeg(_ shot: Shot) -> Data? {
        let w = shot.image.width, h = shot.image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(.white)
        ctx.fill(all)
        ctx.draw(shot.image, in: all)
        let data = NSMutableData(), dpi = 72 * shot.scale
        guard let flat = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, flat, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
                                                kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Copies, saves, or both, and says so once. Returns the saved file.
    @MainActor @discardableResult
    static func deliver(_ shot: Shot, copy copies: Bool, save saves: Bool, over old: URL? = nil) -> URL? {
        if copies { copy(shot) }
        guard saves else {
            if copies { HUD.show("Screenshot copied", symbol: "doc.on.doc") }
            return nil
        }
        do {
            let url = try save(shot, over: old)
            HUD.show(copies ? "Copied and saved" : "Saved to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "checkmark.circle")
            return url
        } catch {
            HUD.show((copies ? "Copied, but not saved: " : "Not saved: ") + error.localizedDescription, symbol: "exclamationmark.triangle")
            return nil
        }
    }

    static func name(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Polykit \(f.string(from: date))"
    }
}
