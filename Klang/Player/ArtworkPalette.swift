import SwiftUI
import UIKit

/// Farben, die aus einem Cover gewonnen werden (für den Player-Hintergrund).
struct ArtworkPalette: Equatable, Sendable {
    struct RGB: Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }

        var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

        var hsb: (hue: Double, saturation: Double, brightness: Double) {
            let maxValue = max(red, green, blue)
            let minValue = min(red, green, blue)
            let delta = maxValue - minValue
            var hue = 0.0
            if delta > 0 {
                if maxValue == red {
                    hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
                } else if maxValue == green {
                    hue = (blue - red) / delta + 2
                } else {
                    hue = (red - green) / delta + 4
                }
                hue /= 6
                if hue < 0 { hue += 1 }
            }
            let saturation = maxValue == 0 ? 0 : delta / maxValue
            return (hue, saturation, maxValue)
        }

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        init(hue: Double, saturation: Double, brightness: Double) {
            let h = (hue - floor(hue)) * 6
            let c = brightness * saturation
            let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
            let m = brightness - c
            let (r, g, b): (Double, Double, Double)
            switch Int(h) {
            case 0: (r, g, b) = (c, x, 0)
            case 1: (r, g, b) = (x, c, 0)
            case 2: (r, g, b) = (0, c, x)
            case 3: (r, g, b) = (0, x, c)
            case 4: (r, g, b) = (x, 0, c)
            default: (r, g, b) = (c, 0, x)
            }
            self.init(red: r + m, green: g + m, blue: b + m)
        }

        /// Begrenzt die Helligkeit, damit weißer Text gut lesbar bleibt.
        func clamped(minBrightness: Double, maxBrightness: Double, maxSaturation: Double = 0.85) -> RGB {
            let value = hsb
            return RGB(
                hue: value.hue,
                saturation: min(value.saturation, maxSaturation),
                brightness: min(max(value.brightness, minBrightness), maxBrightness)
            )
        }
    }

    /// Vier Farben für den animierten Verlauf (dunkel genug für weiße Schrift).
    var colors: [RGB]
    /// Dominante (unveränderte) Farbe.
    var dominant: RGB

    var swiftUIColors: [Color] { colors.map(\.color) }

    static let fallback = ArtworkPalette(
        colors: [
            RGB(red: 0.32, green: 0.12, blue: 0.20),
            RGB(red: 0.20, green: 0.10, blue: 0.28),
            RGB(red: 0.45, green: 0.14, blue: 0.24),
            RGB(red: 0.12, green: 0.08, blue: 0.16)
        ],
        dominant: RGB(red: 0.45, green: 0.14, blue: 0.24)
    )

    /// Analysiert ein Bild im Hintergrund.
    static func extract(from image: UIImage?) async -> ArtworkPalette {
        guard let cgImage = image?.cgImage else { return .fallback }
        return await Task.detached(priority: .utility) {
            ArtworkPalette.compute(from: cgImage) ?? ArtworkPalette.fallback
        }.value
    }

    private static func compute(from cgImage: CGImage) -> ArtworkPalette? {
        let side = 24
        let bytesPerRow = side * 4
        var pixels = [UInt8](repeating: 0, count: side * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        // Farben in Würfel quantisieren (je Kanal 8 Stufen) und nach Häufigkeit × Sättigung gewichten.
        struct Bucket {
            var count = 0
            var red = 0.0
            var green = 0.0
            var blue = 0.0
        }
        var buckets: [Int: Bucket] = [:]
        // Zusätzlich Quadranten-Durchschnitte, damit der Verlauf die Bildaufteilung widerspiegelt.
        var quadrants = [Bucket](repeating: Bucket(), count: 4)

        for y in 0..<side {
            for x in 0..<side {
                let offset = y * bytesPerRow + x * 4
                let alpha = Double(pixels[offset + 3]) / 255
                guard alpha > 0.5 else { continue }
                let r = Double(pixels[offset]) / 255 / alpha
                let g = Double(pixels[offset + 1]) / 255 / alpha
                let b = Double(pixels[offset + 2]) / 255 / alpha
                let key = (Int(min(r, 1) * 7.99) << 6) | (Int(min(g, 1) * 7.99) << 3) | Int(min(b, 1) * 7.99)
                var bucket = buckets[key, default: Bucket()]
                bucket.count += 1
                bucket.red += r
                bucket.green += g
                bucket.blue += b
                buckets[key] = bucket

                let quadrant = (y < side / 2 ? 0 : 2) + (x < side / 2 ? 0 : 1)
                quadrants[quadrant].count += 1
                quadrants[quadrant].red += r
                quadrants[quadrant].green += g
                quadrants[quadrant].blue += b
            }
        }
        guard !buckets.isEmpty else { return nil }

        func average(_ bucket: Bucket) -> RGB {
            let n = Double(max(bucket.count, 1))
            return RGB(red: bucket.red / n, green: bucket.green / n, blue: bucket.blue / n)
        }

        let ranked = buckets.values
            .map { bucket -> (RGB, Double) in
                let color = average(bucket)
                let hsb = color.hsb
                // Sehr dunkle/helle Grautöne weniger stark gewichten.
                let vividness = 0.35 + hsb.saturation * (0.4 + 0.6 * hsb.brightness)
                return (color, Double(bucket.count) * vividness)
            }
            .sorted { $0.1 > $1.1 }

        let dominant = ranked[0].0
        // Bis zu drei weitere, ausreichend unterschiedliche Farben auswählen.
        var picks: [RGB] = [dominant]
        for (color, _) in ranked.dropFirst() where picks.count < 3 {
            let distinct = picks.allSatisfy { existing in
                abs(existing.red - color.red) + abs(existing.green - color.green) + abs(existing.blue - color.blue) > 0.35
            }
            if distinct { picks.append(color) }
        }
        let quadrantColors = quadrants.filter { $0.count > 0 }.map(average)
        while picks.count < 4 {
            if picks.count - 1 < quadrantColors.count {
                picks.append(quadrantColors[picks.count - 1])
            } else {
                let base = dominant.hsb
                picks.append(RGB(hue: base.hue + 0.04 * Double(picks.count), saturation: base.saturation, brightness: base.brightness * 0.7))
            }
        }

        let colors = picks.prefix(4).enumerated().map { index, color in
            color.clamped(minBrightness: 0.16, maxBrightness: index == 0 ? 0.62 : 0.52)
        }
        return ArtworkPalette(colors: Array(colors), dominant: dominant)
    }
}
