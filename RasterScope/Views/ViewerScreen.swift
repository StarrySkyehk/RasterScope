import Photos
import SwiftUI
import UIKit

struct ViewerScreen: View {
    @Environment(\.dismiss) private var dismiss

    @State private var image: LoadedImage
    let albumAssets: [PHAsset]
    @State private var currentAssetIndex: Int?

    @State private var viewport = ViewportState(zoom: 1.0, offsetX: 0, offsetY: 0)
    @State private var viewSizePx: CGSize = .zero
    @State private var hasAppliedInitialFit = false

    @State private var samplingMode: SamplingMode = .nearest
    @State private var backdrop: CanvasBackdrop = .darkroom
    @State private var showPixelGrid = true
    @State private var integerScaleLock = false
    @State private var splitRatio: Double = 0.5
    @State private var inspectorMode = false
    @State private var inspectedPixel: InspectedPixelInfo?

    @State private var showHUD = true
    @State private var showInfoSheet = false
    @State private var showExportSheet = false
    @State private var isSwitchingAsset = false
    @State private var copiedHexToast = false

    @State private var currentFrameIndex = 0
    @State private var isPlayingAnimation = true

    init(
        initialImage: LoadedImage,
        albumAssets: [PHAsset],
        initialIndex: Int?
    ) {
        _image = State(initialValue: initialImage)
        self.albumAssets = albumAssets
        _currentAssetIndex = State(initialValue: initialIndex)
    }

    private var activeFrame: PixelFrame {
        guard !image.frames.isEmpty else {
            return PixelFrame(width: 1, height: 1, rgbaBytes: Data([0, 0, 0, 255]))
        }
        let idx = min(max(0, currentFrameIndex), image.frames.count - 1)
        return image.frames[idx]
    }

    var body: some View {
        ZStack {
            PixelCanvasRepresentable(
                frame: activeFrame,
                imageID: image.id,
                viewport: $viewport,
                samplingMode: samplingMode,
                backdrop: backdrop,
                showPixelGrid: showPixelGrid,
                integerScaleLock: integerScaleLock,
                splitRatio: $splitRatio,
                inspectorMode: inspectorMode,
                onViewportBoundsReady: { sizePx in
                    viewSizePx = sizePx
                    if !hasAppliedInitialFit {
                        hasAppliedInitialFit = true
                        applyInitialZoom(for: image, viewSizePx: sizePx)
                    }
                },
                onInspectedPixelChanged: { info in
                    inspectedPixel = info
                },
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showHUD.toggle()
                    }
                }
            )
            .ignoresSafeArea()

            if samplingMode == .splitCompare {
                splitCompareLabels
            }

            if inspectorMode {
                inspectorCrosshair
            }

            if showHUD {
                VStack(spacing: 0) {
                    topBar
                    if inspectorMode {
                        inspectorHUD
                            .padding(.top, 8)
                    }
                    Spacer()
                    if image.frames.count > 1 {
                        animationBar
                            .padding(.bottom, 10)
                    }
                    bottomControlDock
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .transition(.opacity)
            }

            if isSwitchingAsset {
                ProgressView()
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }

            if copiedHexToast {
                VStack {
                    Spacer()
                    Text("已复制色值")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 140)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showHUD)
        .sheet(isPresented: $showInfoSheet) {
            ImageInfoSheet(
                metadata: image.metadata,
                currentZoom: viewport.zoom,
                samplingMode: samplingMode
            )
        }
        .sheet(isPresented: $showExportSheet) {
            CrispExportSheet(
                frame: activeFrame,
                displayName: image.metadata.displayName,
                visibleRect: ViewportMath.visibleImageRect(
                    state: viewport,
                    viewSizePx: viewSizePx,
                    imageSizePx: CGSize(width: activeFrame.width, height: activeFrame.height)
                )
            )
        }
        .task(id: "\(image.id.uuidString)-\(isPlayingAnimation)-\(image.frames.count)") {
            guard image.frames.count > 1, isPlayingAnimation else { return }
            while !Task.isCancelled {
                let frame = activeFrame
                let nanos = UInt64(max(0.02, frame.duration) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                if Task.isCancelled { break }
                currentFrameIndex = (currentFrameIndex + 1) % image.frames.count
            }
        }
    }

    // MARK: - Overlays

    private var splitCompareLabels: some View {
        GeometryReader { geo in
            let dividerX = geo.size.width * splitRatio
            ZStack(alignment: .topLeading) {
                Text("无插值 Nearest")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .position(x: max(62, dividerX - 66), y: geo.safeAreaInsets.top + 74)

                Text("线性插值 Linear")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.65), in: Capsule())
                    .position(x: min(geo.size.width - 66, dividerX + 66), y: geo.safeAreaInsets.top + 74)
            }
        }
        .allowsHitTesting(false)
    }

    private var inspectorCrosshair: some View {
        ZStack {
            Circle()
                .stroke(Color.cyan, lineWidth: 1.5)
                .frame(width: 24, height: 24)
            Rectangle()
                .fill(Color.cyan)
                .frame(width: 34, height: 1)
            Rectangle()
                .fill(Color.cyan)
                .frame(width: 1, height: 34)
        }
        .shadow(color: .black.opacity(0.8), radius: 1)
        .allowsHitTesting(false)
    }

    private var inspectorHUD: some View {
        HStack(spacing: 10) {
            if let info = inspectedPixel {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(
                        red: Double(info.color.r) / 255.0,
                        green: Double(info.color.g) / 255.0,
                        blue: Double(info.color.b) / 255.0,
                        opacity: Double(info.color.a) / 255.0
                    ))
                    .frame(width: 26, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.4), lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    Text("(\(info.x), \(info.y)) · \(info.color.hexRGB)")
                        .font(.caption.weight(.semibold).monospaced())
                    Text(info.color.rgbText)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                Button {
                    UIPasteboard.general.string = info.color.hexRGB
                    withAnimation { copiedHexToast = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        withAnimation { copiedHexToast = false }
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            } else {
                Text("移动画面将中心十字对准像素")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .background(.ultraThinMaterial, in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(image.metadata.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(image.metadata.width) × \(image.metadata.height) px · \(image.metadata.formatName)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let idx = currentAssetIndex, !albumAssets.isEmpty {
                HStack(spacing: 4) {
                    Button {
                        switchToAlbumAsset(at: idx - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .frame(width: 30, height: 30)
                    }
                    .disabled(idx <= 0)

                    Button {
                        switchToAlbumAsset(at: idx + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 30, height: 30)
                    }
                    .disabled(idx >= albumAssets.count - 1)
                }
                .background(.ultraThinMaterial, in: Capsule())
            }

            Button {
                showInfoSheet = true
            } label: {
                Image(systemName: "info.circle")
                    .frame(width: 34, height: 34)
            }
            .background(.ultraThinMaterial, in: Circle())

            Button {
                showExportSheet = true
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 34, height: 34)
            }
            .background(.ultraThinMaterial, in: Circle())
        }
    }

    private var animationBar: some View {
        HStack(spacing: 14) {
            Button {
                isPlayingAnimation.toggle()
            } label: {
                Image(systemName: isPlayingAnimation ? "pause.fill" : "play.fill")
            }

            Button {
                isPlayingAnimation = false
                currentFrameIndex = (currentFrameIndex - 1 + image.frames.count) % image.frames.count
            } label: {
                Image(systemName: "backward.frame.fill")
            }

            Text("帧 \(currentFrameIndex + 1) / \(image.frames.count)")
                .font(.caption.monospacedDigit())

            Button {
                isPlayingAnimation = false
                currentFrameIndex = (currentFrameIndex + 1) % image.frames.count
            } label: {
                Image(systemName: "forward.frame.fill")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var bottomControlDock: some View {
        VStack(spacing: 10) {
            // Zoom presets + physical zoom indicator
            HStack(spacing: 8) {
                Text("\(ViewportMath.formattedZoom(viewport.zoom)) 物理像素")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.cyan.opacity(0.18), in: Capsule())
                    .foregroundStyle(.cyan)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button("适应") {
                            let imgSize = CGSize(width: activeFrame.width, height: activeFrame.height)
                            let fit = ViewportMath.fitZoom(viewSizePx: viewSizePx, imageSizePx: imgSize)
                            viewport = ViewportState(zoom: fit, offsetX: 0, offsetY: 0)
                        }
                        .buttonStyle(ZoomChipStyle(isSelected: false))

                        ForEach([1.0, 2.0, 4.0, 8.0, 16.0, 32.0], id: \.self) { level in
                            let isActive = abs(viewport.zoom - level) < 0.05
                            Button(level == 1.0 ? "1:1" : "\(Int(level))×") {
                                setZoomKeepingCenter(level)
                            }
                            .buttonStyle(ZoomChipStyle(isSelected: isActive))
                        }
                    }
                }
            }

            // Sampling mode + tool toggles
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SamplingMode.allCases) { mode in
                        Button {
                            samplingMode = mode
                        } label: {
                            Label(mode.title, systemImage: mode.systemImage)
                        }
                        .buttonStyle(ToolChipStyle(isSelected: samplingMode == mode))
                    }

                    Divider()
                        .frame(height: 18)

                    Button {
                        showPixelGrid.toggle()
                    } label: {
                        Label("网格", systemImage: "grid")
                    }
                    .buttonStyle(ToolChipStyle(isSelected: showPixelGrid))

                    Button {
                        integerScaleLock.toggle()
                        if integerScaleLock {
                            let imgSize = CGSize(width: activeFrame.width, height: activeFrame.height)
                            viewport = ViewportMath.clamped(
                                state: viewport,
                                viewSizePx: viewSizePx,
                                imageSizePx: imgSize,
                                integerSnap: true
                            )
                        }
                    } label: {
                        Label("整数倍", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(ToolChipStyle(isSelected: integerScaleLock))

                    Button {
                        inspectorMode.toggle()
                    } label: {
                        Label("取色", systemImage: "eyedropper")
                    }
                    .buttonStyle(ToolChipStyle(isSelected: inspectorMode))

                    Button {
                        backdrop = backdrop.next()
                    } label: {
                        Label(backdrop.title, systemImage: "checkerboard.rectangle")
                    }
                    .buttonStyle(ToolChipStyle(isSelected: false))
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Actions

    private func applyInitialZoom(for loaded: LoadedImage, viewSizePx: CGSize) {
        let imgSize = CGSize(width: loaded.metadata.width, height: loaded.metadata.height)
        let fit = ViewportMath.fitZoom(viewSizePx: viewSizePx, imageSizePx: imgSize)
        let initialZoom: Double
        if loaded.metadata.width <= 128 && loaded.metadata.height <= 128 {
            initialZoom = integerScaleLock ? ViewportMath.snappedIntegerZoom(fit) : floor(max(1.0, fit))
        } else {
            initialZoom = fit
        }
        viewport = ViewportState(zoom: initialZoom, offsetX: 0, offsetY: 0)
    }

    private func setZoomKeepingCenter(_ targetZoom: Double) {
        let imgSize = CGSize(width: activeFrame.width, height: activeFrame.height)
        let center = CGPoint(x: viewSizePx.width * 0.5, y: viewSizePx.height * 0.5)
        viewport = ViewportMath.zoomedAroundPoint(
            state: viewport,
            newZoom: targetZoom,
            anchorViewPx: center,
            viewSizePx: viewSizePx,
            imageSizePx: imgSize,
            integerSnap: integerScaleLock
        )
    }

    private func switchToAlbumAsset(at index: Int) {
        guard index >= 0, index < albumAssets.count else { return }
        let asset = albumAssets[index]
        isSwitchingAsset = true
        Task {
            defer { isSwitchingAsset = false }
            if let loaded = try? await ImageLoader.loadFromPHAsset(asset) {
                currentAssetIndex = index
                currentFrameIndex = 0
                image = loaded
                applyInitialZoom(for: loaded, viewSizePx: viewSizePx)
            }
        }
    }
}

private struct ZoomChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.cyan : Color.white.opacity(0.1),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.black : Color.primary)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}

private struct ToolChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.cyan.opacity(0.24) : Color.white.opacity(0.08),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? Color.cyan.opacity(0.8) : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isSelected ? Color.cyan : Color.primary)
            .opacity(configuration.isPressed ? 0.7 : 1.0)
    }
}
