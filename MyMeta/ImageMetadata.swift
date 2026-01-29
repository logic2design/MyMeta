import Foundation
import ImageIO
import CoreLocation

/// Model for display/editing of image metadata.
struct ImageMetadata: Identifiable, Equatable {
    let id: UUID
    var keywords: [String]  // IPTC keywords
    var finderTags: [String]  // Apple Finder tags
    var creationDate: Date?
    var coordinate: CLLocationCoordinate2D?
    var markedForDeletion: Bool = false  // Tagged with 'z' key

    init(id: UUID = UUID(), keywords: [String] = [], finderTags: [String] = [], creationDate: Date? = nil, coordinate: CLLocationCoordinate2D? = nil, markedForDeletion: Bool = false) {
        self.id = id
        self.keywords = keywords
        self.finderTags = finderTags
        self.creationDate = creationDate
        self.coordinate = coordinate
        self.markedForDeletion = markedForDeletion
    }

    static func == (lhs: ImageMetadata, rhs: ImageMetadata) -> Bool {
        // Compare only the actual metadata values, not the id
        // This allows detecting unsaved changes even when editedMetadata has a different id
        lhs.keywords == rhs.keywords
            && lhs.finderTags == rhs.finderTags
            && lhs.creationDate == rhs.creationDate
            && coordsEqual(lhs.coordinate, rhs.coordinate)
            && lhs.markedForDeletion == rhs.markedForDeletion
    }

    /// String representation of coordinate for use with onChange (since CLLocationCoordinate2D isn't Equatable)
    var coordinateString: String {
        guard let coord = coordinate else { return "" }
        return "\(coord.latitude),\(coord.longitude)"
    }
}

private func coordsEqual(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (c?, d?): return c.latitude == d.latitude && c.longitude == d.longitude
    default: return false
    }
}
