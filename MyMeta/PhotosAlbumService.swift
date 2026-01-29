import Foundation
import Photos
import AppKit
import CoreLocation

/// Service for accessing Apple Photos library albums and importing images.
@MainActor
final class PhotosAlbumService: ObservableObject {
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var albums: [PHAssetCollection] = []
    @Published var albumPhotoCounts: [String: Int] = [:]
    @Published var isLoading = false
    @Published var errorMessage: String?

    init() {
        checkAuthorizationStatus()
    }

    /// Check current authorization status
    func checkAuthorizationStatus() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// Request access to the Photos library
    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        if status == .authorized || status == .limited {
            await loadAlbums()
        }
    }

    /// Load all albums from Photos library. Runs on background thread to avoid blocking UI.
    func loadAlbums() async {
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }

        // Do heavy work off the main thread
        let (loadedAlbums, counts) = await Task.detached(priority: .userInitiated) {
            var allAlbums: [PHAssetCollection] = []
            var photoCounts: [String: Int] = [:]

            // Fetch user albums
            let userAlbums = PHAssetCollection.fetchAssetCollections(
                with: .album,
                subtype: .any,
                options: nil
            )
            userAlbums.enumerateObjects { collection, _, _ in
                // Only include albums that have photos
                let fetchOptions = PHFetchOptions()
                fetchOptions.predicate = NSPredicate(format: "mediaType = %d", PHAssetMediaType.image.rawValue)
                fetchOptions.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
                let assets = PHAsset.fetchAssets(in: collection, options: fetchOptions)
                let count = assets.count
                if count > 0 {
                    allAlbums.append(collection)
                    photoCounts[collection.localIdentifier] = count
                }
            }

            // Fetch smart albums (Favorites, Recently Added, etc.)
            let smartAlbums = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum,
                subtype: .any,
                options: nil
            )
            smartAlbums.enumerateObjects { collection, _, _ in
                // Only include smart albums that have photos and are useful
                let validSubtypes: [PHAssetCollectionSubtype] = [
                    .smartAlbumFavorites,
                    .smartAlbumRecentlyAdded,
                    .smartAlbumUserLibrary,
                    .smartAlbumScreenshots,
                    .smartAlbumSelfPortraits,
                    .smartAlbumPanoramas,
                    .smartAlbumBursts,
                    .smartAlbumLivePhotos
                ]
                if validSubtypes.contains(collection.assetCollectionSubtype) {
                    let fetchOptions = PHFetchOptions()
                    fetchOptions.predicate = NSPredicate(format: "mediaType = %d", PHAssetMediaType.image.rawValue)
                    fetchOptions.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
                    let assets = PHAsset.fetchAssets(in: collection, options: fetchOptions)
                    let count = assets.count
                    if count > 0 {
                        allAlbums.append(collection)
                        photoCounts[collection.localIdentifier] = count
                    }
                }
            }

            // Sort albums: smart albums first, then user albums alphabetically
            allAlbums.sort { a, b in
                let aIsSmart = a.assetCollectionType == .smartAlbum
                let bIsSmart = b.assetCollectionType == .smartAlbum
                if aIsSmart != bIsSmart {
                    return aIsSmart
                }
                return (a.localizedTitle ?? "") < (b.localizedTitle ?? "")
            }

            return (allAlbums, photoCounts)
        }.value

        await MainActor.run {
            albums = loadedAlbums
            albumPhotoCounts = counts
            isLoading = false
        }
    }

    /// Get the count of photos in an album. Uses cached count if available.
    func photoCount(for album: PHAssetCollection) -> Int {
        if let cached = albumPhotoCounts[album.localIdentifier] {
            return cached
        }
        // Fallback: fetch if not cached (shouldn't happen after loadAlbums completes)
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType = %d", PHAssetMediaType.image.rawValue)
        fetchOptions.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        let assets = PHAsset.fetchAssets(in: album, options: fetchOptions)
        let count = assets.count
        albumPhotoCounts[album.localIdentifier] = count
        return count
    }

    /// Export photos from an album to a temporary directory. Returns (file URL, PHAsset localIdentifier) for each;
    /// identifiers are used to sync metadata changes and deletes back to Apple Photos.
    func exportPhotos(from album: PHAssetCollection, progressHandler: @escaping (Int, Int) -> Void) async -> [(URL, String)] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType = %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let assets = PHAsset.fetchAssets(in: album, options: fetchOptions)
        var results: [(URL, String)] = []
        let total = assets.count

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MyMeta-Photos-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let imageManager = PHImageManager.default()
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = false
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.isNetworkAccessAllowed = true

        var processed = 0

        await withTaskGroup(of: (URL?, String).self) { group in
            var assetArray: [PHAsset] = []
            assetArray.reserveCapacity(total)
            assets.enumerateObjects { asset, _, _ in
                assetArray.append(asset)
            }

            for asset in assetArray {
                group.addTask { [directory = tempDir, imageManager, requestOptions] in
                    await self.exportSingleAsset(asset, to: directory, imageManager: imageManager, options: requestOptions)
                }
            }

            for await pair in group {
                processed += 1
                await MainActor.run {
                    progressHandler(processed, total)
                }
                if let url = pair.0 {
                    results.append((url, pair.1))
                }
            }
        }

        return results
    }

    /// Export a single asset to a file URL. Returns (url, localIdentifier); identifier is always the asset's.
    private func exportSingleAsset(_ asset: PHAsset, to directory: URL, imageManager: PHImageManager, options: PHImageRequestOptions) async -> (URL?, String) {
        let id = asset.localIdentifier
        return await withCheckedContinuation { continuation in
            // Try to get the original file data
            let resourceOptions = PHAssetResourceRequestOptions()
            resourceOptions.isNetworkAccessAllowed = true

            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = resources.first(where: { $0.type == .photo }) ?? resources.first else {
                continuation.resume(returning: (nil, id))
                return
            }

            // Generate filename from original or create one
            var filename = resource.originalFilename
            if filename.isEmpty {
                let dateFormatter = DateFormatter()
                dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
                let dateString = dateFormatter.string(from: asset.creationDate ?? Date())
                filename = "IMG_\(dateString).jpg"
            }

            let fileURL = directory.appendingPathComponent(filename)

            // If file already exists, add a unique suffix
            var finalURL = fileURL
            var counter = 1
            while FileManager.default.fileExists(atPath: finalURL.path) {
                let name = fileURL.deletingPathExtension().lastPathComponent
                let ext = fileURL.pathExtension
                finalURL = directory.appendingPathComponent("\(name)_\(counter).\(ext)")
                counter += 1
            }

            var data = Data()
            PHAssetResourceManager.default().requestData(for: resource, options: resourceOptions, dataReceivedHandler: { chunk in
                data.append(chunk)
            }, completionHandler: { error in
                if let error = error {
                    print("Error exporting asset: \(error.localizedDescription)")
                    continuation.resume(returning: (nil, id))
                    return
                }

                do {
                    try data.write(to: finalURL)
                    continuation.resume(returning: (finalURL, id))
                } catch {
                    print("Error writing file: \(error.localizedDescription)")
                    continuation.resume(returning: (nil, id))
                }
            })
        }
    }

    /// Get thumbnail for an album. Uses .fastFormat so the handler runs once; .opportunistic runs multiple times and would double-resume the continuation.
    func albumThumbnail(for album: PHAssetCollection) async -> NSImage? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType = %d", PHAssetMediaType.image.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1
        fetchOptions.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]

        let assets = PHAsset.fetchAssets(in: album, options: fetchOptions)
        guard let asset = assets.firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.isSynchronous = false
            options.isNetworkAccessAllowed = true

            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 80, height: 80),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                #if os(macOS)
                if let nsImage = image, let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    continuation.resume(returning: NSImage(cgImage: cgImage, size: NSSize(width: 40, height: 40)))
                } else {
                    continuation.resume(returning: nil)
                }
                #else
                if let uiImage = image, let cgImage = uiImage.cgImage {
                    continuation.resume(returning: UIImage(cgImage: cgImage))
                } else {
                    continuation.resume(returning: nil)
                }
                #endif
            }
        }
    }

    // MARK: - Syncing changes back to Apple Photos

    /// Update a Photos asset's creation date and/or location. Call after saving metadata to disk for imported Photos images.
    /// Note: Keywords cannot be updated via Photos API - they are only written to the exported file.
    static func updateAssetInPhotos(localIdentifier: String, creationDate: Date?, coordinate: CLLocationCoordinate2D?) async -> Bool {
        await withCheckedContinuation { continuation in
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            guard let asset = fetch.firstObject else {
                print("Photos update failed: Asset not found for identifier \(localIdentifier)")
                continuation.resume(returning: false)
                return
            }
            
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetChangeRequest(for: asset)
                
                // Set creationDate if provided (Photos API doesn't support clearing dates, so we only set if non-nil)
                if let d = creationDate {
                    req.creationDate = d
                    print("  Setting creationDate to \(d)")
                }
                
                // Set location if provided (Photos API doesn't support clearing location, so we only set if non-nil)
                if let c = coordinate {
                    let location = CLLocation(latitude: c.latitude, longitude: c.longitude)
                    req.location = location
                    print("  Setting location to \(c.latitude), \(c.longitude)")
                }
            } completionHandler: { success, error in
                if let error = error {
                    print("Photos update error for \(localIdentifier): \(error.localizedDescription)")
                    if let nsError = error as NSError? {
                        print("  Error domain: \(nsError.domain), code: \(nsError.code)")
                        print("  User info: \(nsError.userInfo)")
                    }
                } else if success {
                    print("Photos update succeeded for \(localIdentifier)")
                } else {
                    print("Photos update failed (unknown reason) for \(localIdentifier)")
                }
                continuation.resume(returning: success)
            }
        }
    }

    /// Delete Photos assets by local identifier. Returns identifiers that failed to delete.
    static func deleteAssetsFromPhotos(localIdentifiers: [String]) async -> [String] {
        guard !localIdentifiers.isEmpty else { return [] }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
        var toDelete: [PHAsset] = []
        fetch.enumerateObjects { asset, _, _ in toDelete.append(asset) }
        let notFound = Set(localIdentifiers).subtracting(toDelete.map(\.localIdentifier))

        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(toDelete as NSArray)
            } completionHandler: { success, _ in
                cont.resume(returning: success)
            }
        }

        if ok { return Array(notFound) }
        return localIdentifiers
    }
}
