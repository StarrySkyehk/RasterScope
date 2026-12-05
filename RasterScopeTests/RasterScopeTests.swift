import CoreGraphics
import ImageIO
import XCTest
@testable import RasterScope

final class ViewportMathTests: XCTestCase {
    func testFitZoomForLandscapePortraitAndTinyImages() {
        let view = CGSize(width: 1200, height: 2400)

        // Landscape 4000x2000 -> constrained by width: 1200 / 4000 = 0.3
        let landscapeFit = ViewportMath.fitZoom(viewSizePx: view, imageSizePx: CGSize(width: 4000, height: 2000))
        XCTAssertEqual(landscapeFit, 0.3, accuracy: 0.0001)

        // Portrait 1000x3000 -> constrained by height: 2400 / 3000 = 0.8
        let portraitFit = ViewportMath.fitZoom(viewSizePx: view, imageSizePx: CGSize(width: 1000, height: 3000))
        XCTAssertEqual(portraitFit, 0.8, accuracy: 0.0001)

        // Tiny 16x16 pixel art -> constrained by width: 1200 / 16 = 75.0
        let tinyFit = ViewportMath.fitZoom(viewSizePx: view, imageSizePx: CGSize(width: 16, height: 16))
        XCTAssertEqual(tinyFit, 75.0, accuracy: 0.0001)
    }

    func testZoomedAroundPointKeepsAnchorInvariant() {
        let viewSize = CGSize(width: 1000, height: 2000)
        let imageSize = CGSize(width: 100, height: 100)
        let initial = ViewportState(zoom: 4.0, offsetX: 30.0, offsetY: -40.0)
        // Anchor lies inside the 400x400 rendered image (imgX=57.5, imgY=80.0).
        let anchor = CGPoint(x: 560, y: 1080)

        let viewCenter = CGPoint(x: viewSize.width * 0.5, y: viewSize.height * 0.5)
        let imgCenter = CGPoint(x: imageSize.width * 0.5, y: imageSize.height * 0.5)

        let beforeImgX = imgCenter.x + (anchor.x - viewCenter.x - initial.offsetX) / initial.zoom
        let beforeImgY = imgCenter.y + (anchor.y - viewCenter.y - initial.offsetY) / initial.zoom

        let updated = ViewportMath.zoomedAroundPoint(
            state: initial,
            newZoom: 16.0,
            anchorViewPx: anchor,
            viewSizePx: viewSize,
            imageSizePx: imageSize,
            integerSnap: false
        )

        let afterImgX = imgCenter.x + (anchor.x - viewCenter.x - updated.offsetX) / updated.zoom
        let afterImgY = imgCenter.y + (anchor.y - viewCenter.y - updated.offsetY) / updated.zoom

        XCTAssertEqual(beforeImgX, afterImgX, accuracy: 0.01)
        XCTAssertEqual(beforeImgY, afterImgY, accuracy: 0.01)

        // Verify corner pixel (0, 0) can still be panned to viewport center when zoomed in.
        let cornerCentered = ViewportMath.clamped(
            state: ViewportState(zoom: 16.0, offsetX: 50.0 * 16.0 - 8.0, offsetY: 50.0 * 16.0 - 8.0),
            viewSizePx: viewSize,
            imageSizePx: imageSize,
            integerSnap: false
        )
        let centerHit = ViewportMath.imagePixelCoordinate(
            atViewPointPx: viewCenter,
            state: cornerCentered,
            viewSizePx: viewSize,
            imageSizePx: imageSize
        )
        XCTAssertEqual(centerHit?.x, 0)
        XCTAssertEqual(centerHit?.y, 0)
    }

    func testSnappedIntegerZoomAndPixelHitTesting() {
        XCTAssertEqual(ViewportMath.snappedIntegerZoom(7.4), 8.0)
        XCTAssertEqual(ViewportMath.snappedIntegerZoom(1.2), 1.0)
        XCTAssertEqual(ViewportMath.snappedIntegerZoom(14.5), 16.0)
        XCTAssertEqual(ViewportMath.snappedIntegerZoom(200.0), 128.0)

        let viewSize = CGSize(width: 100, height: 100)
        let imageSize = CGSize(width: 10, height: 10)
        // Zoom = 10x fills 100x100 exactly centered at (0, 0)
        let state = ViewportState(zoom: 10.0, offsetX: 0, offsetY: 0)

        let topLeft = ViewportMath.imagePixelCoordinate(
            atViewPointPx: CGPoint(x: 1, y: 1),
            state: state,
            viewSizePx: viewSize,
            imageSizePx: imageSize
        )
        XCTAssertEqual(topLeft?.x, 0)
        XCTAssertEqual(topLeft?.y, 0)

        let pixel53 = ViewportMath.imagePixelCoordinate(
            atViewPointPx: CGPoint(x: 55, y: 35),
            state: state,
            viewSizePx: viewSize,
            imageSizePx: imageSize
        )
        XCTAssertEqual(pixel53?.x, 5)
        XCTAssertEqual(pixel53?.y, 3)

        let outOfBounds = ViewportMath.imagePixelCoordinate(
            atViewPointPx: CGPoint(x: 105, y: 50),
            state: state,
            viewSizePx: viewSize,
            imageSizePx: imageSize
        )
        XCTAssertNil(outOfBounds)
    }
}

final class PixelBufferOrientationTests: XCTestCase {
    // 2x3 asymmetric grid of 6 distinct opaque colors:
    // Row 0: A (10,0,0), B (0,20,0)
    // Row 1: C (0,0,30), D (40,40,0)
    // Row 2: E (0,50,50), F (60,0,60)
    private let a = PixelColor(r: 10, g: 0, b: 0, a: 255)
    private let b = PixelColor(r: 0, g: 20, b: 0, a: 255)
    private let c = PixelColor(r: 0, g: 0, b: 30, a: 255)
    private let d = PixelColor(r: 40, g: 40, b: 0, a: 255)
    private let e = PixelColor(r: 0, g: 50, b: 50, a: 255)
    private let f = PixelColor(r: 60, g: 0, b: 60, a: 255)

    private func makeSourceData() -> Data {
        var data = Data()
        for col in [a, b, c, d, e, f] {
            data.append(contentsOf: [col.r, col.g, col.b, col.a])
        }
        return data
    }

    func testAllEightExifOrientationsExactPixelMapping() {
        let src = makeSourceData()
        let cases: [(CGImagePropertyOrientation, Int, Int, [[PixelColor]])] = [
            (.up, 2, 3, [[a, b], [c, d], [e, f]]),
            (.upMirrored, 2, 3, [[b, a], [d, c], [f, e]]),
            (.down, 2, 3, [[f, e], [d, c], [b, a]]),
            (.downMirrored, 2, 3, [[e, f], [c, d], [a, b]]),
            (.leftMirrored, 3, 2, [[a, c, e], [b, d, f]]),
            (.right, 3, 2, [[e, c, a], [f, d, b]]),
            (.rightMirrored, 3, 2, [[f, d, b], [e, c, a]]),
            (.left, 3, 2, [[b, d, f], [a, c, e]])
        ]

        for (orientation, expectedW, expectedH, expectedGrid) in cases {
            let result = ImageLoader.applyOrientation(rgba: src, width: 2, height: 3, orientation: orientation)
            XCTAssertEqual(result.width, expectedW, "Width mismatch for \(orientation)")
            XCTAssertEqual(result.height, expectedH, "Height mismatch for \(orientation)")

            let frame = PixelFrame(width: result.width, height: result.height, rgbaBytes: result.data)
            for y in 0..<expectedH {
                for x in 0..<expectedW {
                    XCTAssertEqual(
                        frame.pixelColor(x: x, y: y),
                        expectedGrid[y][x],
                        "Pixel mismatch at (\(x),\(y)) for orientation \(orientation)"
                    )
                }
            }
        }
    }
}

final class NearestUpscalerTests: XCTestCase {
    func testUpscale2x2By4xHasZeroColorMixing() throws {
        let red = PixelColor(r: 255, g: 0, b: 0, a: 255)
        let green = PixelColor(r: 0, g: 255, b: 0, a: 255)
        let blue = PixelColor(r: 0, g: 0, b: 255, a: 255)
        let transparentYellow = PixelColor(r: 255, g: 255, b: 0, a: 0)

        var bytes = Data()
        for c in [red, green, blue, transparentYellow] {
            bytes.append(contentsOf: [c.r, c.g, c.b, c.a])
        }
        let source = PixelFrame(width: 2, height: 2, rgbaBytes: bytes)

        let upscaled = try NearestUpscaler.upscale(frame: source, factor: 4)
        XCTAssertEqual(upscaled.width, 8)
        XCTAssertEqual(upscaled.height, 8)
        XCTAssertEqual(upscaled.rgbaBytes.count, 8 * 8 * 4)

        for y in 0..<8 {
            for x in 0..<8 {
                let expected: PixelColor
                switch (x < 4, y < 4) {
                case (true, true): expected = red
                case (false, true): expected = green
                case (true, false): expected = blue
                case (false, false): expected = transparentYellow
                }
                XCTAssertEqual(upscaled.pixelColor(x: x, y: y), expected, "Mixed color at (\(x),\(y))")
            }
        }
    }

    func testPNGRoundTripPreservesExactPixels() throws {
        let p0 = PixelColor(r: 250, g: 10, b: 20, a: 255)
        let p1 = PixelColor(r: 15, g: 240, b: 30, a: 255)
        let p2 = PixelColor(r: 25, g: 45, b: 235, a: 255)
        let p3 = PixelColor(r: 220, g: 210, b: 5, a: 255)

        var bytes = Data()
        for c in [p0, p1, p2, p3] {
            bytes.append(contentsOf: [c.r, c.g, c.b, c.a])
        }
        let source = PixelFrame(width: 2, height: 2, rgbaBytes: bytes)
        let upscaled = try NearestUpscaler.upscale(frame: source, factor: 3)
        let pngData = try NearestUpscaler.encodePNG(frame: upscaled)
        let decoded = try ImageLoader.decode(data: pngData, displayName: "roundtrip.png", source: .importedData(name: "roundtrip.png"))

        XCTAssertEqual(decoded.metadata.width, 6)
        XCTAssertEqual(decoded.metadata.height, 6)

        let decodedFrame = decoded.primaryFrame
        for y in 0..<6 {
            for x in 0..<6 {
                let expected: PixelColor
                switch (x < 3, y < 3) {
                case (true, true): expected = p0
                case (false, true): expected = p1
                case (true, false): expected = p2
                case (false, false): expected = p3
                }
                XCTAssertEqual(decodedFrame.pixelColor(x: x, y: y), expected, "PNG roundtrip altered pixel at (\(x),\(y))")
            }
        }
    }
}

final class TestPatternGeneratorTests: XCTestCase {
    func testAllBuiltInPatternsAreValid() {
        for kind in TestPatternKind.allCases {
            let loaded = TestPatternGenerator.makeLoadedImage(for: kind)
            let frame = loaded.primaryFrame
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertEqual(frame.rgbaBytes.count, frame.width * frame.height * 4)
            XCTAssertEqual(loaded.metadata.width, frame.width)
            XCTAssertEqual(loaded.metadata.height, frame.height)
            XCTAssertNotNil(frame.makeCGImage())
        }
    }
}

final class ThumbnailCropperTests: XCTestCase {
    func testCenterSquareCropsTallLongScreenshotAndWidePanorama() throws {
        // 1) Tall long screenshot (100x800): center rows 350..<450 are green, top/bottom are red.
        let tallW = 100
        let tallH = 800
        var tallBytes = Data(capacity: tallW * tallH * 4)
        for y in 0..<tallH {
            let isCenter = y >= 350 && y < 450
            let r: UInt8 = isCenter ? 0 : 255
            let g: UInt8 = isCenter ? 255 : 0
            for _ in 0..<tallW {
                tallBytes.append(contentsOf: [r, g, 0, 255])
            }
        }
        let tallCG = try XCTUnwrap(PixelFrame(width: tallW, height: tallH, rgbaBytes: tallBytes).makeCGImage())
        let tallCropped = ThumbnailCropper.centerSquare(cgImage: tallCG)
        XCTAssertEqual(tallCropped.width, 100)
        XCTAssertEqual(tallCropped.height, 100)

        let tallCroppedRGBA = try ImageLoader.extractStraightRGBA8(from: tallCropped)
        let tallFrame = PixelFrame(width: 100, height: 100, rgbaBytes: tallCroppedRGBA)
        XCTAssertEqual(tallFrame.pixelColor(x: 0, y: 0), PixelColor(r: 0, g: 255, b: 0, a: 255))
        XCTAssertEqual(tallFrame.pixelColor(x: 99, y: 99), PixelColor(r: 0, g: 255, b: 0, a: 255))

        // 2) Wide panorama (800x100): center cols 350..<450 are blue, left/right are red.
        let wideW = 800
        let wideH = 100
        var wideBytes = Data(capacity: wideW * wideH * 4)
        for _ in 0..<wideH {
            for x in 0..<wideW {
                let isCenter = x >= 350 && x < 450
                let r: UInt8 = isCenter ? 0 : 255
                let b: UInt8 = isCenter ? 255 : 0
                wideBytes.append(contentsOf: [r, 0, b, 255])
            }
        }
        let wideCG = try XCTUnwrap(PixelFrame(width: wideW, height: wideH, rgbaBytes: wideBytes).makeCGImage())
        let wideCropped = ThumbnailCropper.centerSquare(cgImage: wideCG)
        XCTAssertEqual(wideCropped.width, 100)
        XCTAssertEqual(wideCropped.height, 100)

        let wideCroppedRGBA = try ImageLoader.extractStraightRGBA8(from: wideCropped)
        let wideFrame = PixelFrame(width: 100, height: 100, rgbaBytes: wideCroppedRGBA)
        XCTAssertEqual(wideFrame.pixelColor(x: 0, y: 0), PixelColor(r: 0, g: 0, b: 255, a: 255))
        XCTAssertEqual(wideFrame.pixelColor(x: 99, y: 99), PixelColor(r: 0, g: 0, b: 255, a: 255))

        // 3) Already square (64x64): remains 64x64 unchanged.
        let sqBytes = Data(repeating: 128, count: 64 * 64 * 4)
        let sqCG = try XCTUnwrap(PixelFrame(width: 64, height: 64, rgbaBytes: sqBytes).makeCGImage())
        let sqCropped = ThumbnailCropper.centerSquare(cgImage: sqCG)
        XCTAssertEqual(sqCropped.width, 64)
        XCTAssertEqual(sqCropped.height, 64)
    }
}
