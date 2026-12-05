import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ViewerLaunchContext: Identifiable {
    let id = UUID()
    let image: LoadedImage
    let albumAssets: [PHAsset]
    let currentIndex: Int?
}

struct LibraryView: View {
    @Bindable var store: PhotoLibraryStore
    @Binding var incomingURL: URL?

    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var isLoadingImage = false
    @State private var errorMessage: String?
    @State private var viewerContext: ViewerLaunchContext?

    private let gridColumns = [
        GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 4)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    quickImportSection
                    testPatternsSection
                    if !store.recentImported.isEmpty {
                        recentImportedSection
                    }
                    photoLibrarySection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(Color(red: 0.065, green: 0.07, blue: 0.09).ignoresSafeArea())
            .navigationTitle("RasterScope")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isLoadingImage {
                        ProgressView()
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        openFileURL(first)
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .onChange(of: pickedPhotoItem) { _, newItem in
                guard let newItem else { return }
                openPickedPhotoItem(newItem)
            }
            .onChange(of: incomingURL) { _, newURL in
                guard let newURL else { return }
                openFileURL(newURL)
                incomingURL = nil
            }
            .fullScreenCover(item: $viewerContext) { context in
                ViewerScreen(
                    initialImage: context.image,
                    albumAssets: context.albumAssets,
                    initialIndex: context.currentIndex
                )
            }
            .alert("打开图片失败", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("确定", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Sections

    private var quickImportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("零插值 · 纯正最近邻像素查看器")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                PhotosPicker(selection: $pickedPhotoItem, matching: .images, photoLibrary: .shared()) {
                    ActionTileLabel(title: "相册挑选", systemImage: "photo.on.rectangle.angled", tint: .cyan)
                }

                Button {
                    showFileImporter = true
                } label: {
                    ActionTileLabel(title: "打开文件", systemImage: "folder", tint: .indigo)
                }

                Button {
                    openClipboardImage()
                } label: {
                    ActionTileLabel(title: "粘贴剪贴板", systemImage: "doc.on.clipboard", tint: .mint)
                }
            }
        }
    }

    private var testPatternsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("内置像素测试卡")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(TestPatternKind.allCases) { kind in
                        let sample = TestPatternGenerator.makeLoadedImage(for: kind)
                        Button {
                            viewerContext = ViewerLaunchContext(
                                image: sample,
                                albumAssets: [],
                                currentIndex: nil
                            )
                        } label: {
                            HStack(spacing: 10) {
                                if let cgImage = sample.primaryFrame.makeCGImage() {
                                    Image(decorative: cgImage, scale: 1.0)
                                        .interpolation(.none)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 48, height: 48)
                                        .background(Color.black.opacity(0.4))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(kind.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(kind.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                .frame(width: 150, alignment: .leading)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recentImportedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近导入")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.recentImported) { item in
                        Button {
                            viewerContext = ViewerLaunchContext(
                                image: item,
                                albumAssets: [],
                                currentIndex: nil
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.black.opacity(0.3)
                                    .frame(width: 92, height: 92)
                                    .overlay {
                                        if let cgImage = item.primaryFrame.makeCGImage() {
                                            Image(decorative: cgImage, scale: 1.0)
                                                .interpolation(.none)
                                                .resizable()
                                                .scaledToFill()
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .contentShape(RoundedRectangle(cornerRadius: 10))

                                Text(item.metadata.displayName)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                    .frame(width: 92, alignment: .leading)
                                Text("\(item.metadata.width)×\(item.metadata.height)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var photoLibrarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("系统相册")
                    .font(.headline)

                Spacer()

                if store.hasLibraryAccess, !store.albums.isEmpty {
                    Menu {
                        ForEach(store.albums) { album in
                            Button {
                                store.selectAlbum(album.id)
                            } label: {
                                HStack {
                                    Text("\(album.title) (\(album.count))")
                                    if album.id == store.selectedAlbumID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(currentAlbumTitle)
                                .font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }
            }

            if store.hasLibraryAccess {
                if store.assets.isEmpty {
                    ContentUnavailableView(
                        "相簿为空",
                        systemImage: "photo",
                        description: Text("当前相簿中没有可显示的图片")
                    )
                    .padding(.vertical, 24)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 4) {
                        ForEach(Array(store.assets.enumerated()), id: \.element.localIdentifier) { index, asset in
                            Button {
                                openPHAsset(asset, index: index)
                            } label: {
                                PhotoGridCell(asset: asset, store: store)
                            }
                            .buttonStyle(.plain)
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("授权访问系统相册以直接浏览原图")
                        .font(.subheadline.weight(.semibold))
                    Text("RasterScope 会直接读取您的未压缩原始像素数据，不进行缩略图插值或平滑重采样。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        if store.authorizationStatus == .notDetermined {
                            Button("允许访问相册") {
                                Task {
                                    await store.requestAuthorizationIfNeeded()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button("前往系统设置开启") {
                                if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(settingsURL)
                                }
                            }
                            .buttonStyle(.bordered)
                        }

                        PhotosPicker(selection: $pickedPhotoItem, matching: .images, photoLibrary: .shared()) {
                            Text("仅挑选单张照片")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var currentAlbumTitle: String {
        store.albums.first(where: { $0.id == store.selectedAlbumID })?.title ?? "全部照片"
    }

    // MARK: - Loaders

    private func openPHAsset(_ asset: PHAsset, index: Int) {
        guard !isLoadingImage else { return }
        isLoadingImage = true
        Task {
            defer { isLoadingImage = false }
            do {
                let loaded = try await ImageLoader.loadFromPHAsset(asset)
                viewerContext = ViewerLaunchContext(
                    image: loaded,
                    albumAssets: store.assets,
                    currentIndex: index
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openPickedPhotoItem(_ item: PhotosPickerItem) {
        isLoadingImage = true
        Task {
            defer {
                isLoadingImage = false
                pickedPhotoItem = nil
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ImageLoaderError.unreadableSource
                }
                let name = item.itemIdentifier ?? "相册图片"
                let loaded = try ImageLoader.decode(
                    data: data,
                    displayName: name,
                    source: .importedData(name: name)
                )
                store.addRecentImported(loaded)
                viewerContext = ViewerLaunchContext(image: loaded, albumAssets: [], currentIndex: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openFileURL(_ url: URL) {
        isLoadingImage = true
        Task {
            defer { isLoadingImage = false }
            do {
                let loaded = try await ImageLoader.loadFromURL(url)
                store.addRecentImported(loaded)
                viewerContext = ViewerLaunchContext(image: loaded, albumAssets: [], currentIndex: nil)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openClipboardImage() {
        let pasteboard = UIPasteboard.general
        let candidateTypes: [String] = [
            UTType.png.identifier,
            UTType.tiff.identifier,
            UTType.heic.identifier,
            UTType.jpeg.identifier,
            UTType.gif.identifier,
            UTType.webP.identifier,
            UTType.image.identifier
        ]

        for typeID in candidateTypes {
            if let data = pasteboard.data(forPasteboardType: typeID), !data.isEmpty {
                do {
                    let loaded = try ImageLoader.decode(
                        data: data,
                        displayName: "剪贴板图片",
                        source: .clipboard
                    )
                    store.addRecentImported(loaded)
                    viewerContext = ViewerLaunchContext(image: loaded, albumAssets: [], currentIndex: nil)
                    return
                } catch {
                    continue
                }
            }
        }

        if let uiImage = pasteboard.image, let cgImage = uiImage.cgImage {
            do {
                let rgba = try ImageLoader.extractStraightRGBA8(from: cgImage)
                let frame = PixelFrame(width: cgImage.width, height: cgImage.height, rgbaBytes: rgba)
                let metadata = ImageMetadata(
                    displayName: "剪贴板图片",
                    width: frame.width,
                    height: frame.height,
                    fileSizeBytes: rgba.count,
                    formatName: "剪贴板位图",
                    colorSpaceName: "sRGB",
                    bitsPerComponent: 8,
                    hasAlpha: true,
                    orientationRaw: 1,
                    frameCount: 1
                )
                let loaded = LoadedImage(source: .clipboard, frames: [frame], metadata: metadata)
                store.addRecentImported(loaded)
                viewerContext = ViewerLaunchContext(image: loaded, albumAssets: [], currentIndex: nil)
                return
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        errorMessage = "剪贴板中未检测到图片数据。"
    }
}

private struct ActionTileLabel: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        )
    }
}

private struct PhotoGridCell: View {
    let asset: PHAsset
    let store: PhotoLibraryStore
    @State private var thumbnail: UIImage?

    var body: some View {
        Color.white.opacity(0.06)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Text("\(asset.pixelWidth)×\(asset.pixelHeight)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
                    .allowsHitTesting(false)
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .task(id: asset.localIdentifier) {
                store.requestGridThumbnail(for: asset, targetSize: CGSize(width: 280, height: 280)) { image in
                    self.thumbnail = image
                }
            }
    }
}
