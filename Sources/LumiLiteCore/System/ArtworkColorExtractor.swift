import AppKit
import CoreGraphics
import Foundation

public struct RGBColorComponents: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    /// Relative luminance for WCAG contrast / ink polarity checks (0..1).
    public var luminance: Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    public static func fromHex(_ hex: String, fallback: RGBColorComponents = RGBColorComponents(r: 0.29, g: 0.87, b: 0.50)) -> RGBColorComponents {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# \t\n\r"))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return RGBColorComponents(r: r, g: g, b: b)
    }

    /// Exact CSS HSL (h in 0...360, s in 0...1, l in 0...1) to sRGB conversion.
    public static func fromHSL(hue: Double, saturation: Double, lightness: Double) -> RGBColorComponents {
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360.0
        let s = min(max(saturation, 0), 1)
        let l = min(max(lightness, 0), 1)

        if s == 0 {
            return RGBColorComponents(r: l, g: l, b: l)
        }

        func hue2rgb(_ p: Double, _ q: Double, _ tIn: Double) -> Double {
            var t = tIn
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }

        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        return RGBColorComponents(
            r: hue2rgb(p, q, h + 1.0 / 3.0),
            g: hue2rgb(p, q, h),
            b: hue2rgb(p, q, h - 1.0 / 3.0)
        )
    }
}

public enum ArtworkColorExtractor {
    /// Extracts dominant hue (0...360 degrees) from an NSImage using a 16x16 CoreGraphics downsample.
    public static func dominantHue(from image: NSImage) -> Double? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let width = 16
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var sinSum = 0.0
        var cosSum = 0.0
        var weightSum = 0.0

        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[idx]) / 255.0
            let g = Double(pixels[idx + 1]) / 255.0
            let b = Double(pixels[idx + 2]) / 255.0
            let a = Double(pixels[idx + 3]) / 255.0
            guard a > 0.2 else { continue }

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            guard delta > 0.08 else { continue }

            let saturation = maxC > 0 ? delta / maxC : 0
            let brightness = maxC
            // Weight saturated, visible mid-to-bright tones higher
            let weight = saturation * saturation * (0.3 + 0.7 * brightness)
            guard weight > 0.01 else { continue }

            var hueDeg: Double
            if maxC == r {
                hueDeg = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                hueDeg = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                hueDeg = 60.0 * (((r - g) / delta) + 4.0)
            }
            if hueDeg < 0 { hueDeg += 360.0 }

            let rad = hueDeg * .pi / 180.0
            sinSum += sin(rad) * weight
            cosSum += cos(rad) * weight
            weightSum += weight
        }

        guard weightSum > 0 else { return nil }
        var avgDeg = atan2(sinSum, cosSum) * 180.0 / .pi
        if avgDeg < 0 { avgDeg += 360.0 }
        return avgDeg
    }
}
