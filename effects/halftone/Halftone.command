#!/usr/bin/swift -O
// Run ./Halftone.command "photo.jpg" or open the script to paste a path.
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Increase the dot count for a finer pattern. The other controls range from 0 to 1.
let dotsAcrossLongEdge: Double = 500
let inkStrength: Double = 0.68  // Mix the print with the original photo.
let warmth: Double = 0.36      // Tint the paper toward yellow.
let softness: Double = 0.42     // Soften the edges of the dots.

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// Try literal paths first. Finder and Terminal may add quotes or escape spaces.
func photoURL(_ entry: String) throws -> URL {
    let path = entry.trimmingCharacters(in: .whitespacesAndNewlines)
    var clean = path
    if path.count >= 2, let quote = path.first, quote == "'" || quote == "\"", path.last == quote {
        clean = String(path.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }
    // Keep the character after each backslash without evaluating shell commands.
    let unescaped = clean.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
    var candidates = [entry, path, clean, unescaped]
    if let url = URL(string: clean), url.isFileURL { candidates.append(url.path) }
    for name in candidates where !name.isEmpty {
        let file = URL(fileURLWithPath: (name as NSString).expandingTildeInPath)
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: file.path, isDirectory: &directory), !directory.boolValue {
            return file
        }
    }
    throw Problem("Couldn't find that photo. Try dragging the file into Terminal.")
}

// Build one repeating 256 × 256 tile. The two cosine waves give each dot its shape.
let screen: [Double] = {
    let wave = (0..<256).map { cos(Double($0) * .pi / 128) }
    var histogram = [Int](repeating: 0, count: 4097)
    let ranks = wave.flatMap { y in
        wave.map { x in Int((2048 - 1024 * (x + y)).rounded()) }
    }
    for rank in ranks { histogram[rank] += 1 }

    // Convert height to area so 30% ink fills about 30% of the tile.
    var total = 0
    let areas = histogram.map { count -> Double in
        defer { total += count }
        return (Double(total) + Double(count) / 2) / Double(ranks.count)
    }
    return ranks.map { areas[$0] }
}()

// Each ink uses the same tile at a different angle and offset.
struct Plate {
    let dx, dy, offset: Double

    init(_ degrees: Double, _ spacing: Double, offset: Double = 0) {
        let radians = degrees * .pi / 180
        dx = cos(radians) * 256 / spacing
        dy = sin(radians) * 256 / spacing
        self.offset = offset
    }

    func coverage(_ tone: Double, _ x: Double, _ y: Double, _ feather: Double) -> Double {
        // Rotate into the tile and wrap both coordinates to 0…255.
        let u = Int(x * dx + y * dy + offset) & 255
        let v = Int(floor(y * dx - x * dy)) & 255
        let threshold = screen[u + 256 * v]

        // Smooth the transition at the dot edge, especially in midtones.
        let width = 0.0001 + feather * sqrt(max(0, tone * (1 - tone)))
        let t = min(1, max(0, 0.5 + (tone - threshold) / width))
        return t * t * (3 - 2 * t)
    }
}

func render(_ image: CGImage) throws -> CGImage {
    let width = image.width, height = image.height
    // Keep at least four pixels per dot so fine patterns remain visible.
    let spacing = max(4, Double(max(width, height)) / dotsAcrossLongEdge)
    let feather = 2.8 / spacing + 1.8 * softness
    let cyan = Plate(15, spacing), magenta = Plate(75, spacing, offset: 75)
    let yellow = Plate(0, spacing, offset: 50), black = Plate(45, spacing)

    // Use the same RGBA byte order for every input format.
    let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: space, bitmapInfo: format),
          let data = context.data else { throw Problem("Not enough memory to process this image.") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = data.assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 47583  // A fixed seed keeps the grain identical across runs.

    for row in 0..<height {
        for col in 0..<width {
            let x = Double(col), y = Double(row)
            let i = (row * width + col) * 4
            let alpha = Double(pixels[i + 3])
            if alpha == 0 { continue }

            // Undo premultiplication before separating the colors into inks.
            let red = Double(pixels[i]) / alpha
            let green = Double(pixels[i + 1]) / alpha
            let blue = Double(pixels[i + 2]) / alpha
            // Print most shared darkness in black, leaving some color in neutral areas.
            let blackTone = 0.83 * (1 - max(red, green, blue))
            let light = 1 - 0.975 * black.coverage(blackTone, x, y, feather)
            seed = seed &* 1664525 &+ 1013904223
            let grain = (Double(seed >> 16) / 65536 - 0.5) * 11

            // Each ink absorbs its complementary channel. Restore alpha after blending.
            func channel(_ original: Double, ink: Plate, paper: Double, shadow: Double) -> UInt8 {
                let coverage = ink.coverage(1 - original / (1 - blackTone), x, y, feather)
                let printed = shadow + light * paper * (1 - coverage)
                let tone = original + inkStrength * ((printed + grain) / 255 - original)
                return UInt8((alpha * min(1, max(0, tone))).rounded())
            }
            pixels[i]     = channel(red,   ink: cyan,    paper: 248 - 5 * warmth,  shadow: 7)
            pixels[i + 1] = channel(green, ink: magenta, paper: 250 - 29 * warmth, shadow: 5)
            pixels[i + 2] = channel(blue,  ink: yellow,  paper: 250 - 65 * warmth, shadow: 5)
        }
    }
    guard let result = context.makeImage() else { throw Problem("Couldn't render the image.") }
    return result
}

func loadPhoto(_ file: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else {
        throw Problem("Couldn't read this image. Try a JPEG, HEIC, TIFF or PNG.")
    }
    // ImageIO's thumbnail API applies camera orientation at the requested full size.
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw Problem("Couldn't decode this photo.")
    }
    return image
}

func savePNG(_ image: CGImage, beside file: URL) throws -> URL {
    // Encode only the rendered pixels, leaving out the source photo's metadata.
    let buffer = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)
        else { throw Problem("Couldn't create the PNG.") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw Problem("Couldn't encode the PNG.") }

    // Let the write detect name collisions so two runs can't overwrite each other.
    let stem = file.deletingPathExtension().lastPathComponent + "-halftone"
    var number = 1
    while true {
        let suffix = number == 1 ? "" : "-\(number)"
        let output = file.deletingLastPathComponent().appendingPathComponent(stem + suffix + ".png")
        do {
            try (buffer as Data).write(to: output, options: .withoutOverwriting)
            return output
        } catch CocoaError.fileWriteFileExists { number += 1 }
    }
}

func inputPath() -> String {
    let args = CommandLine.arguments.dropFirst()
    if !args.isEmpty { return args.joined(separator: " ") }
    print("Paste a photo path or drag a photo here, then press Return: ", terminator: "")
    fflush(stdout)
    guard let input = readLine(), !input.isEmpty else { exit(0) }
    return input
}

do {
    let file = try photoURL(inputPath())
    let printImage = try render(loadPhoto(file))
    let output = try savePNG(printImage, beside: file)
    print("Saved \(output.path)")
} catch {
    let message = (error as? Problem)?.description ?? error.localizedDescription
    FileHandle.standardError.write(Data(("Halftone: " + message + "\n").utf8))
    exit(1)
}
