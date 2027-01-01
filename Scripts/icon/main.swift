// Writes every size of the app icon. Compiled together with Sources/Polykit/UI/Glyph.swift by build.sh.
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func png(_ px: Int, _ body: (CGRect) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    body(CGRect(x: 0, y: 0, width: px, height: px))
    return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try png(size) { Glyph.drawAppIcon(in: $0) }.write(to: out.appending(path: "icon_\(size)x\(size).png"))
    try png(size * 2) { Glyph.drawAppIcon(in: $0) }.write(to: out.appending(path: "icon_\(size)x\(size)@2x.png"))
}
