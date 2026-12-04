import Foundation
import CoreGraphics

public struct ViewportState: Equatable, Sendable {
    /// Physical screen pixels per 1 source image pixel.
    public var zoom: Double
    /// Pan offset in physical screen pixels relative to centered image.
    public var offsetX: Double
    public var offsetY: Double

    public init(zoom: Double = 1.0, offsetX: Double = 0.0, offsetY: Double = 0.0) {
        self.zoom = zoom
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

public enum ViewportMath {
    public static let minZoomFloor: Double = 0.05
    public static let maxZoom: Double = 128.0
    public static let integerZoomStops: [Double] = [
        1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128
    ]

    public static func fitZoom(viewSizePx: CGSize, imageSizePx: CGSize) -> Double {
        guard viewSizePx.width > 0, viewSizePx.height > 0,
              imageSizePx.width > 0, imageSizePx.height > 0 else {
            return 1.0
        }
        let scaleX = Double(viewSizePx.width) / Double(imageSizePx.width)
        let scaleY = Double(viewSizePx.height) / Double(imageSizePx.height)
        return min(maxZoom, max(minZoomFloor, min(scaleX, scaleY)))
    }

    public static func minAllowedZoom(viewSizePx: CGSize, imageSizePx: CGSize) -> Double {
        min(1.0, fitZoom(viewSizePx: viewSizePx, imageSizePx: imageSizePx) * 0.65)
    }

    public static func snappedIntegerZoom(_ rawZoom: Double) -> Double {
        let clamped = min(maxZoom, max(1.0, rawZoom))
        var best = integerZoomStops[0]
        var bestDiff = abs(clamped - best)
        for stop in integerZoomStops.dropFirst() {
            let diff = abs(clamped - stop)
            if diff < bestDiff {
                best = stop
                bestDiff = diff
            }
        }
        return best
    }

    public static func effectiveZoom(_ rawZoom: Double, integerSnap: Bool) -> Double {
        let clamped = min(maxZoom, max(minZoomFloor, rawZoom))
        if integerSnap && clamped >= 1.0 {
            return snappedIntegerZoom(clamped)
        }
        return clamped
    }

    public static func zoomedAroundPoint(
        state: ViewportState,
        newZoom: Double,
        anchorViewPx: CGPoint,
        viewSizePx: CGSize,
        imageSizePx: CGSize,
        integerSnap: Bool
    ) -> ViewportState {
        let oldZoom = max(minZoomFloor, state.zoom)
        let minZ = minAllowedZoom(viewSizePx: viewSizePx, imageSizePx: imageSizePx)
        let boundedRaw = min(maxZoom, max(minZ, newZoom))
        let targetZoom = (integerSnap && boundedRaw >= 1.0)
            ? snappedIntegerZoom(boundedRaw)
            : boundedRaw

        let viewCenterX = Double(viewSizePx.width) * 0.5
        let viewCenterY = Double(viewSizePx.height) * 0.5
        let imgCenterX = Double(imageSizePx.width) * 0.5
        let imgCenterY = Double(imageSizePx.height) * 0.5

        // Image coordinate currently under anchorViewPx:
        // screenPx = viewCenter + offset + (imgCoord - imgCenter) * zoom
        let imgX = imgCenterX + (Double(anchorViewPx.x) - viewCenterX - state.offsetX) / oldZoom
        let imgY = imgCenterY + (Double(anchorViewPx.y) - viewCenterY - state.offsetY) / oldZoom

        let newOffsetX = Double(anchorViewPx.x) - viewCenterX - (imgX - imgCenterX) * targetZoom
        let newOffsetY = Double(anchorViewPx.y) - viewCenterY - (imgY - imgCenterY) * targetZoom

        return clamped(
            state: ViewportState(zoom: targetZoom, offsetX: newOffsetX, offsetY: newOffsetY),
            viewSizePx: viewSizePx,
            imageSizePx: imageSizePx,
            integerSnap: integerSnap
        )
    }

    public static func clamped(
        state: ViewportState,
        viewSizePx: CGSize,
        imageSizePx: CGSize,
        integerSnap: Bool
    ) -> ViewportState {
        let minZ = minAllowedZoom(viewSizePx: viewSizePx, imageSizePx: imageSizePx)
        let rawZ = min(maxZoom, max(minZ, state.zoom))
        let zoom = (integerSnap && rawZ >= 1.0) ? snappedIntegerZoom(rawZ) : rawZ

        let renderedW = Double(imageSizePx.width) * zoom
        let renderedH = Double(imageSizePx.height) * zoom
        let viewW = Double(viewSizePx.width)
        let viewH = Double(viewSizePx.height)

        let maxOffsetX: Double
        if renderedW <= viewW {
            maxOffsetX = max(0, (viewW - renderedW) * 0.25)
        } else {
            maxOffsetX = (renderedW - viewW) * 0.5 + viewW * 0.15
        }

        let maxOffsetY: Double
        if renderedH <= viewH {
            maxOffsetY = max(0, (viewH - renderedH) * 0.25)
        } else {
            maxOffsetY = (renderedH - viewH) * 0.5 + viewH * 0.15
        }

        var ox = min(maxOffsetX, max(-maxOffsetX, state.offsetX))
        var oy = min(maxOffsetY, max(-maxOffsetY, state.offsetY))

        if integerSnap && zoom >= 1.0 {
            ox = ox.rounded()
            oy = oy.rounded()
        }

        return ViewportState(zoom: zoom, offsetX: ox, offsetY: oy)
    }

    public static func imagePixelCoordinate(
        atViewPointPx point: CGPoint,
        state: ViewportState,
        viewSizePx: CGSize,
        imageSizePx: CGSize
    ) -> (x: Int, y: Int)? {
        guard state.zoom > 0,
              imageSizePx.width > 0,
              imageSizePx.height > 0 else {
            return nil
        }
        let viewCenterX = Double(viewSizePx.width) * 0.5
        let viewCenterY = Double(viewSizePx.height) * 0.5
        let imgCenterX = Double(imageSizePx.width) * 0.5
        let imgCenterY = Double(imageSizePx.height) * 0.5

        let imgX = imgCenterX + (Double(point.x) - viewCenterX - state.offsetX) / state.zoom
        let imgY = imgCenterY + (Double(point.y) - viewCenterY - state.offsetY) / state.zoom

        let px = Int(floor(imgX))
        let py = Int(floor(imgY))
        let imgW = Int(imageSizePx.width)
        let imgH = Int(imageSizePx.height)

        guard px >= 0, py >= 0, px < imgW, py < imgH else {
            return nil
        }
        return (px, py)
    }

    public static func visibleImageRect(
        state: ViewportState,
        viewSizePx: CGSize,
        imageSizePx: CGSize
    ) -> CGRect {
        guard state.zoom > 0, imageSizePx.width > 0, imageSizePx.height > 0 else {
            return CGRect(origin: .zero, size: imageSizePx)
        }
        let viewCenterX = Double(viewSizePx.width) * 0.5
        let viewCenterY = Double(viewSizePx.height) * 0.5
        let imgCenterX = Double(imageSizePx.width) * 0.5
        let imgCenterY = Double(imageSizePx.height) * 0.5

        let minX = imgCenterX + (0.0 - viewCenterX - state.offsetX) / state.zoom
        let maxX = imgCenterX + (Double(viewSizePx.width) - viewCenterX - state.offsetX) / state.zoom
        let minY = imgCenterY + (0.0 - viewCenterY - state.offsetY) / state.zoom
        let maxY = imgCenterY + (Double(viewSizePx.height) - viewCenterY - state.offsetY) / state.zoom

        let x0 = max(0, Int(floor(minX)))
        let y0 = max(0, Int(floor(minY)))
        let x1 = min(Int(imageSizePx.width), Int(ceil(maxX)))
        let y1 = min(Int(imageSizePx.height), Int(ceil(maxY)))

        let w = max(1, x1 - x0)
        let h = max(1, y1 - y0)
        return CGRect(x: x0, y: y0, width: w, height: h)
    }

    public static func doubleTapTargetZoom(currentZoom: Double, fitZoom: Double, imageSizePx: CGSize) -> Double {
        let maxDim = max(imageSizePx.width, imageSizePx.height)
        let detailZoom: Double = maxDim > 1500 ? 4.0 : 8.0
        if currentZoom >= detailZoom * 0.85 {
            return fitZoom
        }
        return max(detailZoom, fitZoom * 2.0)
    }

    public static func formattedZoom(_ zoom: Double) -> String {
        if abs(zoom - zoom.rounded()) < 0.05 {
            return "\(Int(zoom.rounded()))×"
        }
        if zoom >= 10 {
            return String(format: "%.1f×", zoom)
        }
        return String(format: "%.2f×", zoom)
    }
}
