import Foundation
import CoreGraphics
import ImageIO
import Photos
import UniformTypeIdentifiers

public enum ImageLoaderError: LocalizedError, Sendable {
    case unreadableSource
    case emptyFrames
    case failedToCreateBitmapContext
    case photoAssetMissingData(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableSource:
            return "无法解析该图片的原始像素数据。"
        case .emptyFrames:
            return "图片中未包含有效帧。"
        case .failedToCreateBitmapContext:
            return "无法创建像素解码缓冲区。"
        case .photoAssetMissingData(let detail):
            return "读取相册原图失败：\(detail)"
        }
    }
}

public enum ImageLoader {
    public static func decode(
        data: Data,
        displayName: String,
        source: ImageSourceKind
    ) throws -> LoadedImage {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            throw ImageLoaderError.unreadableSource
        }

        let count = CGImageSourceGetCount(imageSource)
        guard count > 0 else {
            throw ImageLoaderError.emptyFrames
        }

        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let orientationRaw = (sourceProperties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationRaw) ?? .up

        let utiString = CGImageSourceGetType(imageSource) as String?
        let formatName = humanReadableFormat(utiString: utiString)

        var decodedFrames: [PixelFrame] = []
        decodedFrames.reserveCapacity(count)

        var firstBitsPerComponent = 8
        var firstColorSpaceName = "sRGB"
        var detectedAlpha = false

        let decodeOptions: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: false
        ]

        for index in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(imageSource, index, decodeOptions as CFDictionary) else {
                continue
            }
            if index == 0 {
                firstBitsPerComponent = cgImage.bitsPerComponent
                if let csName = cgImage.colorSpace?.name as String? {
                    firstColorSpaceName = simplifyColorSpaceName(csName)
                }
                let alphaInfo = cgImage.alphaInfo
                detectedAlpha = alphaInfo != .none && alphaInfo != .noneSkipLast && alphaInfo != .noneSkipFirst
            }

            let rawRGBA = try extractStraightRGBA8(from: cgImage)
            let oriented = applyOrientation(
                rgba: rawRGBA,
                width: cgImage.width,
                height: cgImage.height,
                orientation: orientation
            )
            let delay = frameDelay(at: index, in: imageSource)
            decodedFrames.append(
                PixelFrame(
                    width: oriented.width,
                    height: oriented.height,
                    rgbaBytes: oriented.data,
                    duration: delay
                )
            )
        }

        guard let firstFrame = decodedFrames.first else {
            throw ImageLoaderError.emptyFrames
        }

        let metadata = ImageMetadata(
            displayName: displayName,
            width: firstFrame.width,
            height: firstFrame.height,
            fileSizeBytes: data.count,
            formatName: formatName,
            colorSpaceName: firstColorSpaceName,
            bitsPerComponent: firstBitsPerComponent,
            hasAlpha: detectedAlpha,
            orientationRaw: orientationRaw,
            frameCount: decodedFrames.count
        )

        return LoadedImage(source: source, frames: decodedFrames, metadata: metadata)
    }

    public static func loadFromURL(_ url: URL) async throws -> LoadedImage {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try Data(contentsOf: url)
        let name = url.lastPathComponent.isEmpty ? "未命名图片" : url.lastPathComponent
        return try decode(data: data, displayName: name, source: .fileURL(url))
    }

    public static func loadFromPHAsset(_ asset: PHAsset) async throws -> LoadedImage {
        let (data, uti, orientation) = try await requestOriginalData(for: asset)
        let resources = PHAssetResource.assetResources(for: asset)
        let filename = resources.first?.originalFilename
            ?? (uti.flatMap { UTType($0)?.preferredFilenameExtension }.map { "Photo.\($0)" })
            ?? "相册图片"

        // PHImageManager already provides file data; CGImageSource respects EXIF inside data,
        // or if orientation differs on some HEIC wrappers, decode directly from original data.
        _ = orientation
        return try decode(
            data: data,
            displayName: filename,
            source: .photoAsset(localIdentifier: asset.localIdentifier)
        )
    }

    private static func requestOriginalData(
        for asset: PHAsset
    ) async throws -> (Data, String?, CGImagePropertyOrientation) {
        try await withCheckedThrowingContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false

            final class ResumeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false

                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if resumed { return false }
                    resumed = true
                    return true
                }
            }

            let guardBox = ResumeGuard()
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, dataUTI, orientation, info in
                guard guardBox.claim() else { return }
                if let error = info?[PHImageErrorKey] as? NSError {
                    continuation.resume(throwing: ImageLoaderError.photoAssetMissingData(error.localizedDescription))
                    return
                }
                guard let data else {
                    continuation.resume(throwing: ImageLoaderError.photoAssetMissingData("图片数据为空"))
                    return
                }
                continuation.resume(returning: (data, dataUTI, orientation))
            }
        }
    }

    public static func extractStraightRGBA8(from cgImage: CGImage) throws -> Data {
        let width = max(1, cgImage.width)
        let height = max(1, cgImage.height)
        let bytesPerRow = width * 4
        var buffer = Data(count: bytesPerRow * height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ImageLoaderError.failedToCreateBitmapContext
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            .union(.byteOrder32Big)

        let rendered: Bool = buffer.withUnsafeMutableBytes { rawPtr in
            guard let baseAddress = rawPtr.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        guard rendered else {
            throw ImageLoaderError.failedToCreateBitmapContext
        }

        // Convert premultiplied RGBA to straight RGBA so shader alpha compositing stays exact.
        buffer.withUnsafeMutableBytes { rawPtr in
            let ptr = rawPtr.bindMemory(to: UInt8.self)
            let totalBytes = width * height * 4
            var i = 0
            while i < totalBytes {
                let a = ptr[i + 3]
                if a == 0 {
                    ptr[i] = 0
                    ptr[i + 1] = 0
                    ptr[i + 2] = 0
                } else if a < 255 {
                    let alpha = Int(a)
                    ptr[i] = UInt8(min(255, (Int(ptr[i]) * 255 + alpha / 2) / alpha))
                    ptr[i + 1] = UInt8(min(255, (Int(ptr[i + 1]) * 255 + alpha / 2) / alpha))
                    ptr[i + 2] = UInt8(min(255, (Int(ptr[i + 2]) * 255 + alpha / 2) / alpha))
                }
                i += 4
            }
        }

        return buffer
    }

    /// Exact lossless pixel coordinate remapping for all 8 EXIF orientations.
    /// Zero resampling or color mixing occurs.
    public static func applyOrientation(
        rgba: Data,
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation
    ) -> (data: Data, width: Int, height: Int) {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else {
            return (rgba, width, height)
        }
        if orientation == .up {
            return (rgba, width, height)
        }

        let swapsDimensions = orientation == .left || orientation == .right ||
            orientation == .leftMirrored || orientation == .rightMirrored
        let outWidth = swapsDimensions ? height : width
        let outHeight = swapsDimensions ? width : height

        var outData = Data(count: outWidth * outHeight * 4)

        rgba.withUnsafeBytes { srcRaw in
            outData.withUnsafeMutableBytes { dstRaw in
                let src = srcRaw.bindMemory(to: UInt8.self)
                let dst = dstRaw.bindMemory(to: UInt8.self)

                for sy in 0..<height {
                    for sx in 0..<width {
                        let dx: Int
                        let dy: Int
                        switch orientation {
                        case .up:
                            dx = sx
                            dy = sy
                        case .upMirrored:
                            dx = width - 1 - sx
                            dy = sy
                        case .down:
                            dx = width - 1 - sx
                            dy = height - 1 - sy
                        case .downMirrored:
                            dx = sx
                            dy = height - 1 - sy
                        case .leftMirrored:
                            dx = sy
                            dy = sx
                        case .right:
                            dx = height - 1 - sy
                            dy = sx
                        case .rightMirrored:
                            dx = height - 1 - sy
                            dy = width - 1 - sx
                        case .left:
                            dx = sy
                            dy = width - 1 - sx
                        @unknown default:
                            dx = sx
                            dy = sy
                        }

                        let srcIndex = (sy * width + sx) * 4
                        let dstIndex = (dy * outWidth + dx) * 4
                        dst[dstIndex] = src[srcIndex]
                        dst[dstIndex + 1] = src[srcIndex + 1]
                        dst[dstIndex + 2] = src[srcIndex + 2]
                        dst[dstIndex + 3] = src[srcIndex + 3]
                    }
                }
            }
        }

        return (outData, outWidth, outHeight)
    }

    private static func frameDelay(at index: Int, in source: CGImageSource) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        let containerDict = (props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            ?? (props[kCGImagePropertyPNGDictionary] as? [CFString: Any])
            ?? (props[kCGImagePropertyWebPDictionary] as? [CFString: Any])

        if let unclamped = containerDict?[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0 {
            return max(0.02, unclamped)
        }
        if let delay = containerDict?[kCGImagePropertyGIFDelayTime] as? Double, delay > 0 {
            return max(0.02, delay)
        }
        return 0.1
    }

    private static func humanReadableFormat(utiString: String?) -> String {
        guard let utiString, let type = UTType(utiString) else {
            return utiString ?? "未知格式"
        }
        if type == .png { return "PNG" }
        if type == .jpeg { return "JPEG" }
        if type == .heic { return "HEIC" }
        if type == .heif { return "HEIF" }
        if type == .gif { return "GIF" }
        if type == .webP { return "WebP" }
        if type == .tiff { return "TIFF" }
        if type == .bmp { return "BMP" }
        return type.preferredFilenameExtension?.uppercased() ?? type.identifier
    }

    private static func simplifyColorSpaceName(_ raw: String) -> String {
        if raw.contains("sRGB") { return "sRGB" }
        if raw.contains("DisplayP3") { return "Display P3" }
        if raw.contains("AdobeRGB") { return "Adobe RGB" }
        if raw.contains("Gray") { return "灰度" }
        return raw.replacingOccurrences(of: "kCGColorSpace", with: "")
    }
}
