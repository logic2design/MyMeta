import Foundation
import AppKit
import CoreLocation

/// A loaded image file with its metadata.
struct ImageItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var metadata: ImageMetadata
    /// When present, this image was imported from Apple Photos; we use it to sync changes/deletes back to the library.
    let phAssetLocalIdentifier: String?

    var filename: String { url.lastPathComponent }

    init(id: UUID = UUID(), url: URL, metadata: ImageMetadata, phAssetLocalIdentifier: String? = nil) {
        self.id = id
        self.url = url
        self.metadata = metadata
        self.phAssetLocalIdentifier = phAssetLocalIdentifier
    }
}
