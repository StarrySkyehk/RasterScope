import Foundation

public enum TestPatternGenerator {
    public static func makeLoadedImage(for kind: TestPatternKind) -> LoadedImage {
        let frame: PixelFrame
        switch kind {
        case .pixelArtCat16:
            frame = makePixelArtCat16()
        case .checkerCalibration32:
            frame = makeCheckerCalibration32()
        case .subpixelGrid64:
            frame = makeSubpixelGrid64()
        }

        let metadata = ImageMetadata(
            displayName: kind.title,
            width: frame.width,
            height: frame.height,
            fileSizeBytes: frame.rgbaBytes.count,
            formatName: "RAW RGBA8 (内置测试卡)",
            colorSpaceName: "sRGB",
            bitsPerComponent: 8,
            hasAlpha: kind == .pixelArtCat16,
            orientationRaw: 1,
            frameCount: 1
        )

        return LoadedImage(
            source: .testPattern(kind),
            frames: [frame],
            metadata: metadata
        )
    }

    private static func makePixelArtCat16() -> PixelFrame {
        let rows: [String] = [
            "................",
            "..OO........OO..",
            ".OPPO......OPPO.",
            ".OPKOO....OOKPO.",
            ".OOKOOOOOOOOOKO.",
            ".OOOOOOOOOOOOOO.",
            ".OOWBOOOOOOWBOO.",
            ".OOBBOOOOOOBBOO.",
            ".OOOOOOCCOOOOOO.",
            "..OOOOKKKKOOOO..",
            "...OOOOOOOOOO...",
            "..OYYOOOOOOYYO..",
            "..OOYOOOOOOYOO..",
            "...OOOOOOOOOO...",
            "...OOO....OOO...",
            "................"
        ]
        let palette: [Character: (UInt8, UInt8, UInt8, UInt8)] = [
            ".": (0, 0, 0, 0),
            "O": (255, 168, 62, 255),
            "P": (255, 128, 165, 255),
            "K": (28, 30, 38, 255),
            "W": (255, 255, 255, 255),
            "B": (42, 166, 255, 255),
            "C": (255, 92, 118, 255),
            "Y": (255, 224, 92, 255)
        ]

        var bytes = Data(capacity: 16 * 16 * 4)
        for row in rows {
            for ch in row {
                let c = palette[ch] ?? (0, 0, 0, 0)
                bytes.append(contentsOf: [c.0, c.1, c.2, c.3])
            }
        }
        return PixelFrame(width: 16, height: 16, rgbaBytes: bytes)
    }

    private static func makeCheckerCalibration32() -> PixelFrame {
        let w = 32
        let h = 32
        var bytes = Data(capacity: w * h * 4)

        for y in 0..<h {
            for x in 0..<w {
                let r: UInt8
                let g: UInt8
                let b: UInt8

                if y < 16 && x < 16 {
                    // 1px pure black/white checkerboard (linear filtering blurs this to grey).
                    let white = (x + y) % 2 == 0
                    let v: UInt8 = white ? 255 : 0
                    r = v; g = v; b = v
                } else if y < 16 && x >= 16 {
                    // Alternating 1px Red / Cyan columns.
                    if x % 2 == 0 {
                        r = 255; g = 0; b = 0
                    } else {
                        r = 0; g = 255; b = 255
                    }
                } else if y >= 16 && x < 16 {
                    // Alternating 1px Green / Magenta rows.
                    if y % 2 == 0 {
                        r = 0; g = 255; b = 0
                    } else {
                        r = 255; g = 0; b = 255
                    }
                } else {
                    // Stepped discrete 4-level RGB bars.
                    let localX = x - 16
                    let localY = y - 16
                    let level = UInt8(min(255, (localX / 4) * 85))
                    switch localY / 4 {
                    case 0: r = level; g = 0; b = 0
                    case 1: r = 0; g = level; b = 0
                    case 2: r = 0; g = 0; b = level
                    default: r = level; g = level; b = level
                    }
                }

                bytes.append(contentsOf: [r, g, b, 255])
            }
        }
        return PixelFrame(width: w, height: h, rgbaBytes: bytes)
    }

    private static func makeSubpixelGrid64() -> PixelFrame {
        let w = 64
        let h = 64
        var bytes = Data(capacity: w * h * 4)

        for y in 0..<h {
            for x in 0..<w {
                var r: UInt8 = 18
                var g: UInt8 = 22
                var b: UInt8 = 32

                let distEdge = min(min(x, w - 1 - x), min(y, h - 1 - y))
                if distEdge % 6 == 0 {
                    r = 68; g = 208; b = 255
                }
                if x == y || x + y == w - 1 {
                    r = 255; g = 214; b = 70
                }
                if abs(x - y * 2) <= 0 || abs(y - x * 2) <= 0 {
                    r = 255; g = 88; b = 128
                }
                if (x == 31 || x == 32) && (y == 31 || y == 32) {
                    r = 255; g = 255; b = 255
                }

                bytes.append(contentsOf: [r, g, b, 255])
            }
        }
        return PixelFrame(width: w, height: h, rgbaBytes: bytes)
    }
}
