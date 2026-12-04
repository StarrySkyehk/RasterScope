import Foundation
import Metal
import MetalKit
import SwiftUI
import UIKit

public struct CanvasUniforms {
    public var viewportAndImage: SIMD4<Float>
    public var transform: SIMD4<Float>
    public var options: SIMD4<Float>
    public var reserved: SIMD4<Float>

    public init(
        viewportAndImage: SIMD4<Float>,
        transform: SIMD4<Float>,
        options: SIMD4<Float>,
        reserved: SIMD4<Float>
    ) {
        self.viewportAndImage = viewportAndImage
        self.transform = transform
        self.options = options
        self.reserved = reserved
    }
}

public struct InspectedPixelInfo: Equatable, Sendable {
    public let x: Int
    public let y: Int
    public let color: PixelColor
}

public struct PixelCanvasRepresentable: UIViewRepresentable {
    public let frame: PixelFrame
    public let imageID: UUID
    @Binding public var viewport: ViewportState
    public let samplingMode: SamplingMode
    public let backdrop: CanvasBackdrop
    public let showPixelGrid: Bool
    public let integerScaleLock: Bool
    @Binding public var splitRatio: Double
    public let inspectorMode: Bool
    public let onViewportBoundsReady: (CGSize) -> Void
    public let onInspectedPixelChanged: (InspectedPixelInfo?) -> Void
    public let onSingleTap: () -> Void

    public init(
        frame: PixelFrame,
        imageID: UUID,
        viewport: Binding<ViewportState>,
        samplingMode: SamplingMode,
        backdrop: CanvasBackdrop,
        showPixelGrid: Bool,
        integerScaleLock: Bool,
        splitRatio: Binding<Double>,
        inspectorMode: Bool,
        onViewportBoundsReady: @escaping (CGSize) -> Void,
        onInspectedPixelChanged: @escaping (InspectedPixelInfo?) -> Void,
        onSingleTap: @escaping () -> Void
    ) {
        self.frame = frame
        self.imageID = imageID
        self._viewport = viewport
        self.samplingMode = samplingMode
        self.backdrop = backdrop
        self.showPixelGrid = showPixelGrid
        self.integerScaleLock = integerScaleLock
        self._splitRatio = splitRatio
        self.inspectorMode = inspectorMode
        self.onViewportBoundsReady = onViewportBoundsReady
        self.onInspectedPixelChanged = onInspectedPixelChanged
        self.onSingleTap = onSingleTap
    }

    public func makeUIView(context: Context) -> MetalPixelCanvasView {
        let view = MetalPixelCanvasView(frame: .zero)
        view.coordinator = context.coordinator
        return view
    }

    public func updateUIView(_ uiView: MetalPixelCanvasView, context: Context) {
        context.coordinator.parent = self
        uiView.applyConfiguration(
            frame: frame,
            imageID: imageID,
            viewport: viewport,
            samplingMode: samplingMode,
            backdrop: backdrop,
            showPixelGrid: showPixelGrid,
            integerScaleLock: integerScaleLock,
            splitRatio: splitRatio,
            inspectorMode: inspectorMode
        )
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    public final class Coordinator {
        var parent: PixelCanvasRepresentable

        init(parent: PixelCanvasRepresentable) {
            self.parent = parent
        }

        func commitViewport(_ state: ViewportState) {
            if parent.viewport != state {
                parent.viewport = state
            }
        }

        func commitSplitRatio(_ ratio: Double) {
            let clamped = min(0.95, max(0.05, ratio))
            if abs(parent.splitRatio - clamped) > 0.0005 {
                parent.splitRatio = clamped
            }
        }

        func notifyViewportSize(_ sizePx: CGSize) {
            parent.onViewportBoundsReady(sizePx)
        }

        func notifyInspectedPixel(_ info: InspectedPixelInfo?) {
            parent.onInspectedPixelChanged(info)
        }

        func handleSingleTap() {
            parent.onSingleTap()
        }
    }
}

public final class MetalPixelCanvasView: UIView, MTKViewDelegate {
    weak var coordinator: PixelCanvasRepresentable.Coordinator?

    private var mtkView: MTKView?
    private var fallbackLayer: CALayer?
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var texture: MTLTexture?

    private var currentFrame: PixelFrame?
    private var currentImageID: UUID?
    private var uploadedFrameSignature: (UUID, Int, Int, Int)?

    private var viewport = ViewportState()
    private var samplingMode: SamplingMode = .nearest
    private var backdrop: CanvasBackdrop = .darkroom
    private var showPixelGrid = true
    private var integerScaleLock = false
    private var splitRatio: Double = 0.5
    private var inspectorMode = false

    private var lastReportedSizePx: CGSize = .zero
    private var isDraggingSplitDivider = false
    private var panStartOffset: CGPoint = .zero
    private var pinchStartState: ViewportState = ViewportState()
    private var pinchAnchorPx: CGPoint = .zero

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(red: 0.071, green: 0.071, blue: 0.086, alpha: 1.0)

        if let mtlDevice = MTLCreateSystemDefaultDevice(),
           let queue = mtlDevice.makeCommandQueue(),
           let library = mtlDevice.makeDefaultLibrary(),
           let vertexFn = library.makeFunction(name: "rasterVertex"),
           let fragmentFn = library.makeFunction(name: "rasterFragment") {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertexFn
            desc.fragmentFunction = fragmentFn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm

            if let pso = try? mtlDevice.makeRenderPipelineState(descriptor: desc) {
                self.device = mtlDevice
                self.commandQueue = queue
                self.pipelineState = pso

                let view = MTKView(frame: bounds, device: mtlDevice)
                view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.colorPixelFormat = .bgra8Unorm
                view.framebufferOnly = true
                view.enableSetNeedsDisplay = true
                view.isPaused = true
                view.autoResizeDrawable = true
                view.delegate = self
                addSubview(view)
                self.mtkView = view
            } else {
                setupFallbackLayer()
            }
        } else {
            setupFallbackLayer()
        }

        setupGestures()
    }

    private func setupFallbackLayer() {
        let imageLayer = CALayer()
        imageLayer.magnificationFilter = .nearest
        imageLayer.minificationFilter = .nearest
        imageLayer.contentsGravity = .resize
        layer.addSublayer(imageLayer)
        self.fallbackLayer = imageLayer
    }

    private func setupGestures() {
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 2
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)

        addGestureRecognizer(pinch)
        addGestureRecognizer(pan)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(singleTap)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let scale = resolvedScale()
        if let mtkView {
            mtkView.contentScaleFactor = scale
            mtkView.frame = bounds
        }
        let sizePx = currentViewSizePx()
        if sizePx != lastReportedSizePx && sizePx.width > 0 && sizePx.height > 0 {
            lastReportedSizePx = sizePx
            coordinator?.notifyViewportSize(sizePx)
        }
        updateFallbackLayout()
        triggerRedraw()
    }

    private func resolvedScale() -> CGFloat {
        window?.screen.scale ?? traitCollection.displayScale.nonZeroOrDefault
    }

    private func currentViewSizePx() -> CGSize {
        let scale = resolvedScale()
        return CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    private func currentImageSizePx() -> CGSize {
        guard let frame = currentFrame else { return CGSize(width: 1, height: 1) }
        return CGSize(width: frame.width, height: frame.height)
    }

    func applyConfiguration(
        frame: PixelFrame,
        imageID: UUID,
        viewport: ViewportState,
        samplingMode: SamplingMode,
        backdrop: CanvasBackdrop,
        showPixelGrid: Bool,
        integerScaleLock: Bool,
        splitRatio: Double,
        inspectorMode: Bool
    ) {
        let frameBytesHash = frame.rgbaBytes.count ^ (frame.width << 16) ^ frame.height
        let sig = (imageID, frame.width, frame.height, frameBytesHash)
        let needsUpload = uploadedFrameSignature == nil
            || uploadedFrameSignature?.0 != sig.0
            || uploadedFrameSignature?.1 != sig.1
            || uploadedFrameSignature?.2 != sig.2
            || uploadedFrameSignature?.3 != sig.3

        self.currentFrame = frame
        self.currentImageID = imageID
        self.viewport = viewport
        self.samplingMode = samplingMode
        self.backdrop = backdrop
        self.showPixelGrid = showPixelGrid
        self.integerScaleLock = integerScaleLock
        self.splitRatio = splitRatio
        self.inspectorMode = inspectorMode

        if needsUpload {
            uploadTexture(frame: frame)
            uploadedFrameSignature = sig
        }

        updateFallbackLayout()
        reportCenterPixelIfInspecting()
        triggerRedraw()
    }

    private func uploadTexture(frame: PixelFrame) {
        if let device {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: frame.width,
                height: frame.height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            if let tex = device.makeTexture(descriptor: desc) {
                let region = MTLRegionMake2D(0, 0, frame.width, frame.height)
                frame.rgbaBytes.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        tex.replace(region: region, mipmapLevel: 0, withBytes: base, bytesPerRow: frame.width * 4)
                    }
                }
                self.texture = tex
            }
        } else if let fallbackLayer {
            fallbackLayer.contents = frame.makeCGImage()
        }
    }

    private func updateFallbackLayout() {
        guard let fallbackLayer, let frame = currentFrame else { return }
        let scale = max(1.0, resolvedScale())
        let viewPx = currentViewSizePx()
        let imgW = CGFloat(frame.width) * CGFloat(viewport.zoom)
        let imgH = CGFloat(frame.height) * CGFloat(viewport.zoom)
        let originX = (viewPx.width * 0.5 + CGFloat(viewport.offsetX) - imgW * 0.5) / scale
        let originY = (viewPx.height * 0.5 + CGFloat(viewport.offsetY) - imgH * 0.5) / scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackLayer.frame = CGRect(x: originX, y: originY, width: imgW / scale, height: imgH / scale)
        CATransaction.commit()
    }

    private func triggerRedraw() {
        mtkView?.setNeedsDisplay()
    }

    private func reportCenterPixelIfInspecting() {
        guard inspectorMode, let frame = currentFrame else {
            coordinator?.notifyInspectedPixel(nil)
            return
        }
        let viewPx = currentViewSizePx()
        let centerPt = CGPoint(x: viewPx.width * 0.5, y: viewPx.height * 0.5)
        if let coord = ViewportMath.imagePixelCoordinate(
            atViewPointPx: centerPt,
            state: viewport,
            viewSizePx: viewPx,
            imageSizePx: CGSize(width: frame.width, height: frame.height)
        ), let color = frame.pixelColor(x: coord.x, y: coord.y) {
            coordinator?.notifyInspectedPixel(InspectedPixelInfo(x: coord.x, y: coord.y, color: color))
        } else {
            coordinator?.notifyInspectedPixel(nil)
        }
    }

    // MARK: - Gestures

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        let scale = resolvedScale()
        let viewPx = currentViewSizePx()
        let imgPx = currentImageSizePx()
        let locationPt = recognizer.location(in: self)
        let anchorPx = CGPoint(x: locationPt.x * scale, y: locationPt.y * scale)

        switch recognizer.state {
        case .began:
            pinchStartState = viewport
            pinchAnchorPx = anchorPx
        case .changed:
            let desiredZoom = pinchStartState.zoom * Double(recognizer.scale)
            let updated = ViewportMath.zoomedAroundPoint(
                state: pinchStartState,
                newZoom: desiredZoom,
                anchorViewPx: pinchAnchorPx,
                viewSizePx: viewPx,
                imageSizePx: imgPx,
                integerSnap: integerScaleLock
            )
            viewport = updated
            coordinator?.commitViewport(updated)
            updateFallbackLayout()
            reportCenterPixelIfInspecting()
            triggerRedraw()
        default:
            break
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let scale = resolvedScale()
        let viewPx = currentViewSizePx()
        let imgPx = currentImageSizePx()

        switch recognizer.state {
        case .began:
            if samplingMode == .splitCompare, recognizer.numberOfTouches == 1 {
                let touchPt = recognizer.location(in: self)
                let dividerPtX = CGFloat(splitRatio) * bounds.width
                if abs(touchPt.x - dividerPtX) <= 30.0 {
                    isDraggingSplitDivider = true
                    return
                }
            }
            isDraggingSplitDivider = false
            panStartOffset = CGPoint(x: viewport.offsetX, y: viewport.offsetY)

        case .changed:
            if isDraggingSplitDivider {
                let touchPt = recognizer.location(in: self)
                let ratio = Double(touchPt.x / max(1.0, bounds.width))
                let clamped = min(0.95, max(0.05, ratio))
                splitRatio = clamped
                coordinator?.commitSplitRatio(clamped)
                triggerRedraw()
                return
            }

            let translationPt = recognizer.translation(in: self)
            let candidate = ViewportState(
                zoom: viewport.zoom,
                offsetX: Double(panStartOffset.x + translationPt.x * scale),
                offsetY: Double(panStartOffset.y + translationPt.y * scale)
            )
            let clamped = ViewportMath.clamped(
                state: candidate,
                viewSizePx: viewPx,
                imageSizePx: imgPx,
                integerSnap: integerScaleLock
            )
            viewport = clamped
            coordinator?.commitViewport(clamped)
            updateFallbackLayout()
            reportCenterPixelIfInspecting()
            triggerRedraw()

        case .ended, .cancelled:
            isDraggingSplitDivider = false
        default:
            break
        }
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        let scale = resolvedScale()
        let viewPx = currentViewSizePx()
        let imgPx = currentImageSizePx()
        let tapPt = recognizer.location(in: self)
        let anchorPx = CGPoint(x: tapPt.x * scale, y: tapPt.y * scale)

        let fit = ViewportMath.fitZoom(viewSizePx: viewPx, imageSizePx: imgPx)
        let targetZoom = ViewportMath.doubleTapTargetZoom(
            currentZoom: viewport.zoom,
            fitZoom: fit,
            imageSizePx: imgPx
        )

        let updated: ViewportState
        if abs(targetZoom - fit) < 0.001 {
            updated = ViewportState(zoom: targetZoom, offsetX: 0, offsetY: 0)
        } else {
            updated = ViewportMath.zoomedAroundPoint(
                state: viewport,
                newZoom: targetZoom,
                anchorViewPx: anchorPx,
                viewSizePx: viewPx,
                imageSizePx: imgPx,
                integerSnap: integerScaleLock
            )
        }

        viewport = updated
        coordinator?.commitViewport(updated)
        updateFallbackLayout()
        reportCenterPixelIfInspecting()
        triggerRedraw()
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        coordinator?.handleSingleTap()
    }

    // MARK: - MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if size.width > 0 && size.height > 0 && size != lastReportedSizePx {
            lastReportedSizePx = size
            coordinator?.notifyViewportSize(size)
        }
        triggerRedraw()
    }

    public func draw(in view: MTKView) {
        guard let pipelineState,
              let commandQueue,
              let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let texture else {
            return
        }

        let drawableW = Float(max(1.0, view.drawableSize.width))
        let drawableH = Float(max(1.0, view.drawableSize.height))
        let scale = Float(resolvedScale())

        var uniforms = CanvasUniforms(
            viewportAndImage: SIMD4<Float>(
                drawableW,
                drawableH,
                Float(texture.width),
                Float(texture.height)
            ),
            transform: SIMD4<Float>(
                Float(viewport.offsetX),
                Float(viewport.offsetY),
                Float(viewport.zoom),
                Float(splitRatio)
            ),
            options: SIMD4<Float>(
                Float(samplingMode.rawValue),
                showPixelGrid ? 1.0 : 0.0,
                Float(backdrop.rawValue),
                16.0 * scale
            ),
            reserved: SIMD4<Float>(0.24, scale, 0.0, 0.0)
        )

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<CanvasUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

private extension CGFloat {
    var nonZeroOrDefault: CGFloat {
        self > 0 ? self : 3.0
    }
}
