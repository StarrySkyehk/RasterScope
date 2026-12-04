import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Photos

public enum NearestUpscalerError: LocalizedError, Sendable {
    case invalidFactor
    case outputTooLarge(width: Int, height: Int)
    case emptyCrop
    case failedToEncodePNG

    public var errorDescription: String? {
        switch self {
        case .invalidFactor:
            return "放大倍数必须为大于或等于 1 的整数。"
        case .outputTooLarge(let width, let height):
            return "导出分辨率过大（\(width) × \(height)），请减小放大倍数或裁剪可视区域。"
        case .emptyCrop:
            return "所选导出区域为空。"
        case .failedToEncodePNG:
            return "无法编码无损 PNG 图片。"
        }
    }
}

public enum NearestUpscaler {
    public static let maxOutputDimension = 8192

    public static func upscale(
        frame: PixelFrame,
        factor: Int,
        cropRect: CGRect? = nil
    ) throws -> PixelFrame {
        guard factor >= 1 else {
            throw NearestUpscalerError.invalidFactor
        }

        let x0: Int
        let y0: Int
        let cropW: Int
        let cropH: Int

        if let cropRect {
            x0 = max(0, min(frame.width - 1, Int(floor(cropRect.minX))))
            y0 = max(0, min(frame.height - 1, Int(floor(cropRect.minY))))
            let x1 = max(x0 + 1, min(frame.width, Int(ceil(cropRect.maxX))))
            let y1 = max(y0 + 1, min(frame.height, Int(ceil(cropRect.maxY))))
            cropW = x1 - x0
            cropH = y1 - y0
        } else {
            x0 = 0
            y0 = 0
            cropW = frame.width
            cropH = frame.height
        }

        guard cropW > 0, cropH > 0 else {
            throw NearestUpscalerError.emptyCrop
        }

        let outW = cropW * factor
        let outH = cropH * factor
        guard outW <= maxOutputDimension, outH <= maxOutputDimension else {
            throw NearestUpscalerError.outputTooLarge(width: outW, height: outH)
        }

        var outData = Data(count: outW * outH * 4)
        let srcStride = frame.width * 4
        let dstStride = outW * 4

        frame.rgbaBytes.withUnsafeBytes { srcRaw in
            outData.withUnsafeMutableBytes { dstRaw in
                let src = srcRaw.bindMemory(to: UInt8.self)
                let dst = dstRaw.bindMemory(to: UInt8.self)

                for sy in 0..<cropH {
                    let srcRowBase = (y0 + sy) * srcStride + x0 * 4
                    let firstDstRowBase = (sy * factor) * dstStride

                    // Build one horizontally duplicated scanline first.
                    for sx in 0..<cropW {
                        let sp = srcRowBase + sx * 4
                        let r = src[sp]
                        let g = src[sp + 1]
                        let b = src[sp + 2]
                        let a = src[sp + 3]

                        let dstXBase = firstDstRowBase + (sx * factor) * 4
                        for fx in 0..<factor {
                            let dp = dstXBase + fx * 4
                            dst[dp] = r
                            dst[dp + 1] = g
                            dst[dp + 2] = b
                            dst[dp + 3] = a
                        }
                    }

                    // Duplicate the completed scanline vertically (factor - 1) times.
                    if factor > 1, let dstBaseAddr = dst.baseAddress {
                        let firstRowPtr = dstBaseAddr.advanced(by: firstDstRowBase)
                        for fy in 1..<factor {
                            let targetPtr = dstBaseAddr.advanced(by: (sy * factor + fy) * dstStride)
                            targetPtr.update(from: firstRowPtr, count: dstStride)
                        }
                    }
                }
            }
        }

        return PixelFrame(width: outW, height: outH, rgbaBytes: outData, duration: frame.duration)
    }

    public static func encodePNG(frame: PixelFrame) throws -> Data {
        guard let cgImage = frame.makeCGImage() else {
            throw NearestUpscalerError.failedToEncodePNG
        }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw NearestUpscalerError.failedToEncodePNG
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NearestUpscalerError.failedToEncodePNG
        }
        return mutableData as Data
    }

    public static func savePNGToPhotos(_ pngData: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = UTType.png.identifier
                request.addResource(with: .photo, data: pngData, options: options)
            }, completionHandler: { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if !success {
                    continuation.resume(throwing: NearestUpscalerError.failedToEncodePNG)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }
}
