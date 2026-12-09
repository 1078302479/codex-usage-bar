import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let sourceURL = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = NSImage(contentsOf: sourceURL) else { fatalError("Missing selected app icon") }
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        let output = directory.appendingPathComponent(name)
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let alternate = sourceURL.deletingLastPathComponent().appendingPathComponent("\(stem)-\(size).png")
        if FileManager.default.fileExists(atPath: alternate.path) {
            try Data(contentsOf: alternate).write(to: output)
            continue
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
    }
}

// Use the existing PNG variants when iconutil cannot write in a restricted build environment.
if CommandLine.arguments.count == 4 {
    let output = URL(fileURLWithPath: CommandLine.arguments[3])
    let variants = [
        ("icp4", "icon_16x16"), ("ic11", "icon_16x16@2x"),
        ("icp5", "icon_32x32"), ("ic12", "icon_32x32@2x"),
        ("ic07", "icon_128x128"), ("ic13", "icon_128x128@2x"),
        ("ic08", "icon_256x256"), ("ic14", "icon_256x256@2x"),
        ("ic09", "icon_512x512"), ("ic10", "icon_512x512@2x"),
    ]

    func lengthField(_ length: Int) -> Data {
        var bigEndian = UInt32(length).bigEndian
        return withUnsafeBytes(of: &bigEndian) { Data($0) }
    }

    var chunks = Data()
    for (type, name) in variants {
        let png = try Data(contentsOf: directory.appendingPathComponent(name + ".png"))
        chunks.append(contentsOf: type.utf8)
        chunks.append(lengthField(png.count + 8))
        chunks.append(png)
    }
    var icon = Data("icns".utf8)
    icon.append(lengthField(chunks.count + 8))
    icon.append(chunks)
    try icon.write(to: output)
}
