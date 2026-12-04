import Foundation
import CoreGraphics

public enum SamplingMode: Int, CaseIterable, Sendable, Identifiable {
    case nearest = 0
    case splitCompare = 1
    case linear = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .nearest:
            return "无插值"
        case .splitCompare:
            return "分屏对比"
        case .linear:
            return "线性对比"
        }
    }

    public var systemImage: String {
        switch self {
        case .nearest:
            return "squareshape.split.2x2"
        case .splitCompare:
            return "rectangle.split.2x1"
        case .linear:
            return "drop.halffull"
        }
    }
}

public enum CanvasBackdrop: Int, CaseIterable, Sendable, Identifiable {
    case darkroom = 0
    case checkerboard = 1
    case black = 2
    case white = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .darkroom:
            return "暗房灰"
        case .checkerboard:
            return "透明棋盘"
        case .black:
            return "纯黑"
        case .white:
            return "纯白"
        }
    }

    public func next() -> CanvasBackdrop {
        let all = Self.allCases
        let nextIndex = (rawValue + 1) % all.count
        return all[nextIndex]
    }
}

public enum TestPatternKind: String, CaseIterable, Sendable, Identifiable {
    case pixelArtCat16
    case checkerCalibration32
    case subpixelGrid64

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pixelArtCat16:
            return "像素精灵 16×16"
        case .checkerCalibration32:
            return "1px 棋盘与色阶 32×32"
        case .subpixelGrid64:
            return "斜线与方格 64×64"
        }
    }

    public var subtitle: String {
        switch self {
        case .pixelArtCat16:
            return "低分辨率像素画放大测试"
        case .checkerCalibration32:
            return "检验 1 像素黑白交替无发灰"
        case .subpixelGrid64:
            return "对比锯齿边缘与线性模糊"
        }
    }
}

public enum ImageSourceKind: Equatable, Sendable {
    case photoAsset(localIdentifier: String)
    case fileURL(URL)
    case clipboard
    case testPattern(TestPatternKind)
    case importedData(name: String)
}

public struct PixelColor: Equatable, Sendable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8
    public let a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var hexRGB: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public var hexRGBA: String {
        String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    public var rgbText: String {
        if a == 255 {
            return "RGB(\(r), \(g), \(b))"
        }
        return "RGBA(\(r), \(g), \(b), \(a))"
    }
}

public struct PixelFrame: Sendable {
    public let width: Int
    public let height: Int
    public let rgbaBytes: Data
    public let duration: TimeInterval

    public init(width: Int, height: Int, rgbaBytes: Data, duration: TimeInterval = 0.1) {
        self.width = max(1, width)
        self.height = max(1, height)
        self.rgbaBytes = rgbaBytes
        self.duration = max(0.02, duration)
    }

    public func pixelColor(x: Int, y: Int) -> PixelColor? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let offset = (y * width + x) * 4
        guard offset + 3 < rgbaBytes.count else { return nil }
        return rgbaBytes.withUnsafeBytes { rawBuffer in
            let ptr = rawBuffer.bindMemory(to: UInt8.self)
            return PixelColor(
                r: ptr[offset],
                g: ptr[offset + 1],
                b: ptr[offset + 2],
                a: ptr[offset + 3]
            )
        }
    }

    public func makeCGImage() -> CGImage? {
        let bytesPerRow = width * 4
        guard rgbaBytes.count >= bytesPerRow * height else { return nil }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: rgbaBytes as CFData) else {
            return nil
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
            .union(.byteOrder32Big)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

public struct ImageMetadata: Sendable, Equatable {
    public let displayName: String
    public let width: Int
    public let height: Int
    public let fileSizeBytes: Int
    public let formatName: String
    public let colorSpaceName: String
    public let bitsPerComponent: Int
    public let hasAlpha: Bool
    public let orientationRaw: UInt32
    public let frameCount: Int

    public init(
        displayName: String,
        width: Int,
        height: Int,
        fileSizeBytes: Int,
        formatName: String,
        colorSpaceName: String,
        bitsPerComponent: Int,
        hasAlpha: Bool,
        orientationRaw: UInt32,
        frameCount: Int
    ) {
        self.displayName = displayName
        self.width = width
        self.height = height
        self.fileSizeBytes = fileSizeBytes
        self.formatName = formatName
        self.colorSpaceName = colorSpaceName
        self.bitsPerComponent = bitsPerComponent
        self.hasAlpha = hasAlpha
        self.orientationRaw = orientationRaw
        self.frameCount = frameCount
    }

    public var totalPixels: Int {
        width * height
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSizeBytes), countStyle: .file)
    }
}

public struct LoadedImage: Identifiable, Sendable {
    public let id: UUID
    public let source: ImageSourceKind
    public let frames: [PixelFrame]
    public let metadata: ImageMetadata

    public init(
        id: UUID = UUID(),
        source: ImageSourceKind,
        frames: [PixelFrame],
        metadata: ImageMetadata
    ) {
        self.id = id
        self.source = source
        self.frames = frames
        self.metadata = metadata
    }

    public var primaryFrame: PixelFrame {
        frames[0]
    }
}
