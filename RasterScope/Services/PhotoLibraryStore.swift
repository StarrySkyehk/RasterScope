import CoreGraphics
import Foundation
import Observation
import Photos
import UIKit

public enum ThumbnailCropper {
    public static func centerSquare(cgImage: CGImage) -> CGImage {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0, width != height else {
            return cgImage
        }
        let side = min(width, height)
        let originX = (width - side) / 2
        let originY = (height - side) / 2
        let rect = CGRect(x: originX, y: originY, width: side, height: side)
        return cgImage.cropping(to: rect) ?? cgImage
    }

    public static func centerSquare(image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else {
            return image
        }
        let cropped = centerSquare(cgImage: cgImage)
        guard cropped !== cgImage else {
            return image
        }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }
}

public struct AlbumSummary: Identifiable, Hashable {
    public let id: String
    public let title: String
    public let count: Int
    public let collection: PHAssetCollection?

    public init(id: String, title: String, count: Int, collection: PHAssetCollection?) {
        self.id = id
        self.title = title
        self.count = count
        self.collection = collection
    }

    public static func == (lhs: AlbumSummary, rhs: AlbumSummary) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.count == rhs.count
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

@Observable
@MainActor
public final class PhotoLibraryStore {
    public var authorizationStatus: PHAuthorizationStatus
    public var albums: [AlbumSummary] = []
    public var selectedAlbumID: String = "__all__"
    public var assets: [PHAsset] = []
    public var recentImported: [LoadedImage] = []

    private let cachingManager = PHCachingImageManager()

    public init() {
        self.authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if hasLibraryAccess {
            reloadAlbumsAndAssets()
        }
    }

    public var hasLibraryAccess: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    public func requestAuthorizationIfNeeded() async {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        authorizationStatus = current
        if current == .notDetermined {
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            authorizationStatus = status
        }
        if hasLibraryAccess {
            reloadAlbumsAndAssets()
        }
    }

    public func reloadAlbumsAndAssets() {
        guard hasLibraryAccess else {
            albums = []
            assets = []
            return
        }

        var loadedAlbums: [AlbumSummary] = []
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let allAssetsResult = PHAsset.fetchAssets(with: fetchOptions)
        loadedAlbums.append(
            AlbumSummary(
                id: "__all__",
                title: "全部照片",
                count: allAssetsResult.count,
                collection: nil
            )
        )

        let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
            (.smartAlbumScreenshots, "屏幕快照"),
            (.smartAlbumFavorites, "个人收藏"),
            (.smartAlbumRecentlyAdded, "最近项目")
        ]

        for (subtype, fallbackTitle) in smartSubtypes {
            let collections = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            collections.enumerateObjects { collection, _, _ in
                let countResult = PHAsset.fetchAssets(in: collection, options: fetchOptions)
                if countResult.count > 0 {
                    loadedAlbums.append(
                        AlbumSummary(
                            id: collection.localIdentifier,
                            title: collection.localizedTitle ?? fallbackTitle,
                            count: countResult.count,
                            collection: collection
                        )
                    )
                }
            }
        }

        let userCollections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userCollections.enumerateObjects { collection, _, _ in
            let countResult = PHAsset.fetchAssets(in: collection, options: fetchOptions)
            if countResult.count > 0 {
                loadedAlbums.append(
                    AlbumSummary(
                        id: collection.localIdentifier,
                        title: collection.localizedTitle ?? "相簿",
                        count: countResult.count,
                        collection: collection
                    )
                )
            }
        }

        albums = loadedAlbums
        if !albums.contains(where: { $0.id == selectedAlbumID }) {
            selectedAlbumID = "__all__"
        }
        loadAssets(forAlbumID: selectedAlbumID)
    }

    public func selectAlbum(_ id: String) {
        selectedAlbumID = id
        loadAssets(forAlbumID: id)
    }

    public func loadAssets(forAlbumID albumID: String) {
        guard hasLibraryAccess else {
            assets = []
            return
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let result: PHFetchResult<PHAsset>
        if let selected = albums.first(where: { $0.id == albumID }),
           let collection = selected.collection {
            result = PHAsset.fetchAssets(in: collection, options: fetchOptions)
        } else {
            result = PHAsset.fetchAssets(with: fetchOptions)
        }

        var list: [PHAsset] = []
        list.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            list.append(asset)
        }
        assets = list
    }

    public func requestGridThumbnail(
        for asset: PHAsset,
        targetSize: CGSize,
        completion: @escaping @MainActor (UIImage?) -> Void
    ) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        cachingManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { image, _ in
            let cropped = image.map { ThumbnailCropper.centerSquare(image: $0) }
            Task { @MainActor in
                completion(cropped)
            }
        }
    }

    public func addRecentImported(_ image: LoadedImage) {
        recentImported.removeAll { $0.metadata.displayName == image.metadata.displayName && $0.source == image.source }
        recentImported.insert(image, at: 0)
        if recentImported.count > 16 {
            recentImported = Array(recentImported.prefix(16))
        }
    }
}
