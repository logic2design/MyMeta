import SwiftUI
import Photos

/// View for selecting an album from Apple Photos
struct PhotosAlbumPicker: View {
    @ObservedObject var state: AppState
    @StateObject private var photosService = PhotosAlbumService()
    @Environment(\.dismiss) private var dismiss

    @State private var selectedAlbum: PHAssetCollection?
    @State private var isExporting = false
    @State private var exportProgress: (current: Int, total: Int) = (0, 0)
    @State private var albumThumbnails: [String: NSImage] = [:]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Select Photos Album")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding()
            .background(.bar)

            Divider()

            // Content
            Group {
                switch photosService.authorizationStatus {
                case .notDetermined:
                    requestAccessView
                case .restricted, .denied:
                    deniedAccessView
                case .authorized, .limited:
                    albumListView
                @unknown default:
                    requestAccessView
                }
            }
        }
        .frame(width: 400, height: 500)
        .onAppear {
            photosService.checkAuthorizationStatus()
            if photosService.authorizationStatus == .authorized || photosService.authorizationStatus == .limited {
                Task {
                    await photosService.loadAlbums()
                }
            }
        }
    }

    private var requestAccessView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Photos Access Required")
                .font(.headline)
            Text("MyMeta needs access to your Photos library to import images from albums.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Grant Access") {
                Task {
                    await photosService.requestAccess()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var deniedAccessView: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
            Text("Photos Access Denied")
                .font(.headline)
            Text("To import images from Photos, please grant access in System Settings > Privacy & Security > Photos.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var albumListView: some View {
        VStack(spacing: 0) {
            if photosService.isLoading {
                ProgressView("Loading albums...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if photosService.albums.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("No Albums Found")
                        .font(.headline)
                    Text("Your Photos library doesn't have any albums with images.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                List(photosService.albums, id: \.localIdentifier, selection: $selectedAlbum) { album in
                    AlbumRow(
                        album: album,
                        photoCount: photosService.photoCount(for: album),
                        thumbnail: albumThumbnails[album.localIdentifier]
                    )
                    .tag(album)
                    .task(id: album.localIdentifier) {
                        // Only load thumbnail if not already loaded
                        guard albumThumbnails[album.localIdentifier] == nil else { return }
                        // Add small delay to avoid overwhelming the system with concurrent requests
                        try? await Task.sleep(nanoseconds: 10_000_000) // 10ms delay per item
                        if let thumb = await photosService.albumThumbnail(for: album) {
                            albumThumbnails[album.localIdentifier] = thumb
                        }
                    }
                }
                .listStyle(.inset)

                Divider()

                // Footer with import button
                HStack {
                    if isExporting {
                        ProgressView(value: Double(exportProgress.current), total: Double(max(1, exportProgress.total)))
                            .frame(maxWidth: 200)
                        Text("\(exportProgress.current)/\(exportProgress.total)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Import") {
                        importSelectedAlbum()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedAlbum == nil || isExporting)
                }
                .padding()
                .background(.bar)
            }
        }
    }

    private func importSelectedAlbum() {
        guard let album = selectedAlbum else { return }

        isExporting = true
        exportProgress = (0, photosService.photoCount(for: album))

        Task {
            let urlAndIDs = await photosService.exportPhotos(from: album) { current, total in
                exportProgress = (current, total)
            }

            state.addImagesFromPhotos(urls: urlAndIDs.map(\.0), phAssetLocalIdentifiers: urlAndIDs.map(\.1))

            isExporting = false
            dismiss()
        }
    }
}

struct AlbumRow: View {
    let album: PHAssetCollection
    let photoCount: Int
    let thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            // Thumbnail
            Group {
                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.2))
                        .overlay {
                            Image(systemName: albumIcon)
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(album.localizedTitle ?? "Untitled Album")
                    .font(.body)
                    .lineLimit(1)
                Text("\(photoCount) photos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if album.assetCollectionType == .smartAlbum {
                Image(systemName: "gearshape")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private var albumIcon: String {
        switch album.assetCollectionSubtype {
        case .smartAlbumFavorites:
            return "heart.fill"
        case .smartAlbumRecentlyAdded:
            return "clock"
        case .smartAlbumScreenshots:
            return "camera.viewfinder"
        case .smartAlbumSelfPortraits:
            return "person.fill"
        case .smartAlbumPanoramas:
            return "pano"
        case .smartAlbumBursts:
            return "square.stack.3d.down.right"
        case .smartAlbumLivePhotos:
            return "livephoto"
        case .smartAlbumUserLibrary:
            return "photo.on.rectangle"
        default:
            return "photo.stack"
        }
    }
}
