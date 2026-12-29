#!/usr/bin/swift -O
// macOS: open this file and paste a path, or run ./Halftone.command "photo.jpg".
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Starting point based on the CD booklet close-up. Adjust here to taste.
let dotsAcrossLongEdge = 500.0
let inkStrength = 0.68   // 0 = original, 1 = fully screened
let warmth = 0.36        // 0 to 1
let softness = 0.42      // 0 to 1

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// Interpret Finder's quotes and backslash escapes without running any shell commands.
func photoURL(_ entry: String) throws -> URL {
    let path = entry.trimmingCharacters(in: .whitespacesAndNewlines)
    var clean = path
    if path.count >= 2, let quote = path.first, quote == "'" || quote == "\"", path.last == quote {
        clean = String(path.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }
    var unescaped = "", escaped = false
    for ch in clean {
        if ch == "\\" && !escaped { escaped = true; continue }
        unescaped.append(ch)
        escaped = false
    }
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

// Rank the points in a repeating round-dot screen by area. A tone of 30%
// covers 30% of the cell before feathering. In shadows the dots join.
let screen: [Double] = {
    let wave = (0..<256).map { cos(Double($0) * .pi / 128) }
    var histogram = [Int](repeating: 0, count: 4097)
    var ranks = [Int]()
    for y in wave {
        for x in wave {
            let index = Int((2048 - 1024 * (x + y)).rounded())
            histogram[index] += 1
            ranks.append(index)
        }
    }
    var total = 0
    let areas = histogram.map { count -> Double in
        defer { total += count }
        return (Double(total) + Double(count) / 2) / 65536
    }
    return ranks.map { areas[$0] }
}()

struct Plate {
    let dx, dy, phase: Double
    init(_ angle: Double, _ pitch: Double, _ phase: Double = 0) {
        dx = cos(angle * .pi / 180) * 256 / pitch
        dy = sin(angle * .pi / 180) * 256 / pitch
        self.phase = phase
    }
    @inline(__always)
    func ink(_ value: Double, _ x: Double, _ y: Double, _ feather: Double) -> Double {
        let u = Int(x * dx + y * dy + phase) & 255
        let v = Int((y * dx - x * dy).rounded(.down)) & 255
        let t = screen[u + 256 * v]
        let width = 0.0001 + feather * sqrt(max(0, value * (1 - value)))
        let a = max(0, min(1, 0.5 + (value - t) / width))
        return a * a * (3 - 2 * a)
    }
}

func render(_ image: CGImage) throws -> CGImage {
    let w = image.width, h = image.height
    let pitch = max(4, Double(max(w,h)) / dotsAcrossLongEdge)
    let cyan = Plate(15, pitch), magenta = Plate(75, pitch, 75)
    let yellow = Plate(0, pitch, 50), black = Plate(45, pitch)
    let feather = 2.8 / pitch + 1.8 * softness
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: w * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue),
          let data = ctx.data else { throw Problem("Not enough memory to process this image.") }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let pixels = data.assumingMemoryBound(to: UInt8.self)
    var seed: UInt32 = 47583
    for row in 0..<h {
        let y = Double(row)
        for col in 0..<w {
            let x = Double(col)
            let i = (row * w + col) * 4
            let alpha = Double(pixels[i+3])
            if alpha == 0 { continue }
            let r = Double(pixels[i]) / alpha
            let g = Double(pixels[i+1]) / alpha
            let b = Double(pixels[i+2]) / alpha
            // Partial black replacement keeps some colored dots in neutral areas.
            let k = 0.83 * (1 - max(r,g,b))
            let c = cyan.ink(1 - r / (1-k), x, y, feather)
            let m = magenta.ink(1 - g / (1-k), x, y, feather)
            let j = yellow.ink(1 - b / (1-k), x, y, feather)
            let light = 1 - 0.975 * black.ink(k, x, y, feather)
            seed = seed &* 1664525 &+ 1013904223
            let grain = (Double(seed >> 16) / 65536 - 0.5) * 11
            func blend(_ original: Double, _ printed: Double) -> UInt8 {
                let tone = original + inkStrength * ((printed + grain) / 255 - original)
                return UInt8((alpha * min(1, max(0, tone))).rounded())
            }
            pixels[i] = blend(r, 7 + light * (248 - 5 * warmth) * (1 - c))
            pixels[i+1] = blend(g, 5 + light * (250 - 29 * warmth) * (1 - m))
            pixels[i+2] = blend(b, 5 + light * (250 - 65 * warmth) * (1 - j))
        }
    }
    guard let printImage = ctx.makeImage() else { throw Problem("Couldn't render the image.") }
    return printImage
}

func process(_ file: URL) throws -> URL {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else {
        throw Problem("Couldn't read this image. Try a JPEG, HEIC, TIFF or PNG.")
    }
    // Apply the camera orientation at full resolution. Do not copy GPS or other metadata.
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: max(width,height)]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw Problem("Couldn't decode this photo.")
    }
    let result = try render(image)
    let buffer = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil)
        else { throw Problem("Couldn't create the PNG.") }
    CGImageDestinationAddImage(dest, result, nil)
    guard CGImageDestinationFinalize(dest) else { throw Problem("Couldn't encode the PNG.") }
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

do {
    let path: String
    if CommandLine.arguments.count > 1 {
        path = CommandLine.arguments.dropFirst().joined(separator: " ")
    } else {
        print("Paste a photo path or drag a photo here, then press Return: ", terminator: "")
        fflush(stdout)
        guard let input = readLine(), !input.isEmpty else { exit(0) }
        path = input
    }
    let output = try process(photoURL(path))
    print("Saved \(output.path)")
} catch {
    let message = (error as? Problem)?.description ?? error.localizedDescription
    FileHandle.standardError.write(Data(("Halftone: " + message + "\n").utf8))
    exit(1)
}
