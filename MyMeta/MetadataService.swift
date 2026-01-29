import Foundation
import ImageIO
import CoreLocation
import UniformTypeIdentifiers
import CoreServices
import Darwin

/// Reads and writes image metadata (keywords, creation date, GPS) via ImageIO.
final class MetadataService {

    // EXIF dates are stored as local time (no timezone info in the string)
    // We use local timezone so the time the user enters matches what's stored
    private static let exifDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current  // Use local timezone, not UTC
        return f
    }()
    
    // IPTC date format: YYYYMMDD (also local time)
    private static let iptcDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current  // Use local timezone
        return f
    }()
    
    // IPTC time format: HHMMSS (24-hour, local time)
    private static let iptcTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current  // Use local timezone
        return f
    }()

    /// Supported image types for metadata editing.
    static let supportedTypes: [UTType] = [.jpeg, .png, .heic, .tiff]

    static func isSupported(url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return supportedTypes.contains(where: { type.conforms(to: $0) })
    }

    /// Load metadata from an image file.
    static func loadMetadata(from url: URL) -> ImageMetadata? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }

        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }

        var keywords: [String] = []
        if let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any],
           let kw = iptc[kCGImagePropertyIPTCKeywords] as? [String] {
            keywords = kw
        } else if let kw = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any],
                  let single = kw[kCGImagePropertyIPTCKeywords] as? String {
            keywords = [single]
        }

        var creationDate: Date?
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                creationDate = exifDateFormatter.date(from: s)
            }
            if creationDate == nil, let s = exif[kCGImagePropertyExifDateTimeDigitized] as? String {
                creationDate = exifDateFormatter.date(from: s)
            }
        }
        if creationDate == nil, let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let s = tiff[kCGImagePropertyTIFFDateTime] as? String {
            creationDate = exifDateFormatter.date(from: s)
        }

        var coordinate: CLLocationCoordinate2D?
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let latNum = gps[kCGImagePropertyGPSLatitude] as? Double,
           let lonNum = gps[kCGImagePropertyGPSLongitude] as? Double {
            let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
            let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            var lat = latNum
            var lon = lonNum
            if latRef == "S" { lat = -lat }
            if lonRef == "W" { lon = -lon }
            coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }

        // Load Finder tags
        var finderTags: [String] = []
        do {
            // Clear cache to get fresh values
            var mutableURL = url
            mutableURL.removeAllCachedResourceValues()
            let resourceValues = try mutableURL.resourceValues(forKeys: [.tagNamesKey])
            if let tags = resourceValues.tagNames {
                finderTags = tags
            }
        } catch {
            // Ignore errors reading tags
        }

        return ImageMetadata(keywords: keywords, finderTags: finderTags, creationDate: creationDate, coordinate: coordinate)
    }

    /// Write metadata back to an image file. Preserves existing metadata, updating only the fields we manage.
    static func writeMetadata(_ meta: ImageMetadata, to url: URL) -> Bool {
        // Debug: Log what we're writing
        print("Writing metadata to \(url.lastPathComponent):")
        print("  Keywords: \(meta.keywords.isEmpty ? "EMPTY" : meta.keywords.joined(separator: ", "))")
        print("  Finder Tags: \(meta.finderTags.isEmpty ? "EMPTY" : meta.finderTags.joined(separator: ", "))")
        print("  Creation Date: \(meta.creationDate?.description ?? "nil")")
        print("  Coordinate: \(meta.coordinate != nil ? "\(meta.coordinate!.latitude), \(meta.coordinate!.longitude)" : "nil")")
        
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return false }

        let uti = CGImageSourceGetType(source) ?? UTType.jpeg.identifier as CFString
        
        // CRITICAL: CGImageDestinationAddImageFromSource merges metadata and cannot remove fields
        // To properly remove metadata fields, we must write to a temporary file first, then replace the original
        // This ensures a clean write without preserving unwanted metadata
        let tempURL = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(url.pathExtension)")
        
        guard let dest = CGImageDestinationCreateWithURL(tempURL as CFURL, uti, 1, nil) else { 
            print("Failed to create image destination")
            return false 
        }

        // Get original properties to preserve unchanged metadata
        let originalProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        
        // Create mutable copies of nested dictionaries, preserving all fields EXCEPT the ones we manage
        var exif: [CFString: Any] = [:]
        if let origExif = originalProps[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            for (key, value) in origExif {
                // Don't copy date fields - we'll set them explicitly below
                if key != kCGImagePropertyExifDateTimeOriginal && 
                   key != kCGImagePropertyExifDateTimeDigitized {
                    exif[key] = value
                }
            }
        }
        var tiff: [CFString: Any] = [:]
        if let origTiff = originalProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            for (key, value) in origTiff {
                // Don't copy date field - we'll set it explicitly below
                if key != kCGImagePropertyTIFFDateTime {
                    tiff[key] = value
                }
            }
        }
        var iptc: [CFString: Any] = [:]
        if let origIptc = originalProps[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            for (key, value) in origIptc {
                // Don't copy keywords or date fields - we'll set them explicitly below
                if key != kCGImagePropertyIPTCKeywords &&
                   key != kCGImagePropertyIPTCDateCreated &&
                   key != kCGImagePropertyIPTCTimeCreated &&
                   key != kCGImagePropertyIPTCDigitalCreationDate &&
                   key != kCGImagePropertyIPTCDigitalCreationTime {
                    iptc[key] = value
                }
            }
        }
        // For GPS, we don't preserve anything - we'll set it fresh based on coordinate
        var gps: [CFString: Any] = [:]

        // Handle creation date
        if let d = meta.creationDate {
            // User explicitly set a date - use it
            let exifDateString = exifDateFormatter.string(from: d)
            // Set EXIF dates
            exif[kCGImagePropertyExifDateTimeOriginal] = exifDateString
            exif[kCGImagePropertyExifDateTimeDigitized] = exifDateString
            // Set TIFF date
            tiff[kCGImagePropertyTIFFDateTime] = exifDateString
            // Set IPTC dates (format: YYYYMMDD for date, HHMMSS for time)
            iptc[kCGImagePropertyIPTCDateCreated] = iptcDateFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCTimeCreated] = iptcTimeFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCDigitalCreationDate] = iptcDateFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCDigitalCreationTime] = iptcTimeFormatter.string(from: d)
        } else {
            // If meta.creationDate is nil, remove date fields to clear them
            // This ensures that when user clears metadata, dates are removed
            exif.removeValue(forKey: kCGImagePropertyExifDateTimeOriginal)
            exif.removeValue(forKey: kCGImagePropertyExifDateTimeDigitized)
            tiff.removeValue(forKey: kCGImagePropertyTIFFDateTime)
            iptc.removeValue(forKey: kCGImagePropertyIPTCDateCreated)
            iptc.removeValue(forKey: kCGImagePropertyIPTCTimeCreated)
            iptc.removeValue(forKey: kCGImagePropertyIPTCDigitalCreationDate)
            iptc.removeValue(forKey: kCGImagePropertyIPTCDigitalCreationTime)
        }

        // Update keywords
        if !meta.keywords.isEmpty {
            iptc[kCGImagePropertyIPTCKeywords] = meta.keywords
        } else {
            // If keywords are explicitly empty, remove them from IPTC
            iptc.removeValue(forKey: kCGImagePropertyIPTCKeywords)
            // Also check if IPTC dictionary becomes empty and should be removed entirely
            // But we keep it if there are other IPTC fields (like dates)
        }

        // Update GPS
        if let c = meta.coordinate {
            gps[kCGImagePropertyGPSLatitude] = abs(c.latitude)
            gps[kCGImagePropertyGPSLongitude] = abs(c.longitude)
            gps[kCGImagePropertyGPSLatitudeRef] = c.latitude >= 0 ? "N" : "S"
            gps[kCGImagePropertyGPSLongitudeRef] = c.longitude >= 0 ? "E" : "W"
        } else {
            // If coordinate is explicitly nil (cleared), remove GPS data
            // Clear all GPS keys to ensure removal
            gps.removeAll()
        }

        // Build props dictionary - we need to explicitly control what gets written
        // Start with original props to preserve other metadata we don't manage
        var props = originalProps
        
        // Check what existed originally to know if we need to clear it
        let hadDateOriginally = {
            if let origExif = originalProps[kCGImagePropertyExifDictionary] as? [CFString: Any],
               origExif[kCGImagePropertyExifDateTimeOriginal] != nil {
                return true
            }
            if let origTiff = originalProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               origTiff[kCGImagePropertyTIFFDateTime] != nil {
                return true
            }
            return false
        }()
        
        let hadKeywordsOriginally = {
            if let origIptc = originalProps[kCGImagePropertyIPTCDictionary] as? [CFString: Any],
               origIptc[kCGImagePropertyIPTCKeywords] != nil {
                return true
            }
            return false
        }()
        
        let hadGPSOriginally = originalProps[kCGImagePropertyGPSDictionary] != nil
        
        // Always update EXIF - we need to include it to write our changes
        // If we cleared the date and it existed, we need to include empty exif to remove date fields
        if meta.creationDate != nil || (meta.creationDate == nil && hadDateOriginally) || !exif.isEmpty {
            props[kCGImagePropertyExifDictionary] = exif
        }
        
        // Always update TIFF - we need to include it to write our changes
        if meta.creationDate != nil || (meta.creationDate == nil && hadDateOriginally) || !tiff.isEmpty {
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        
        // Always update IPTC if we modified date or keywords
        // This is critical - we MUST include IPTC to write keyword changes (add or remove)
        let modifiedDate = meta.creationDate != nil || (meta.creationDate == nil && hadDateOriginally)
        let modifiedKeywords = !meta.keywords.isEmpty || (meta.keywords.isEmpty && hadKeywordsOriginally)
        
        // CRITICAL: Always include IPTC if we're modifying keywords or date
        // This ensures that removed keywords are actually removed from the file
        // Even if IPTC is empty, we include it to ensure keywords are removed
        if modifiedDate || modifiedKeywords || !iptc.isEmpty {
            props[kCGImagePropertyIPTCDictionary] = iptc
        } else if hadKeywordsOriginally && meta.keywords.isEmpty {
            // If keywords existed and are now empty, we MUST include IPTC (even if empty) to remove them
            props[kCGImagePropertyIPTCDictionary] = iptc
        }
        
        // For GPS: remove if coordinate is nil (if it existed), or set if coordinate exists
        if meta.coordinate == nil {
            if hadGPSOriginally {
                // Remove GPS dictionary if it existed and we're clearing it
                props.removeValue(forKey: kCGImagePropertyGPSDictionary)
            }
        } else {
            // Coordinate is set, include GPS dictionary
            props[kCGImagePropertyGPSDictionary] = gps
        }
        
        // Debug: Log what we're about to write
        print("Final props dictionary:")
        if let exifDict = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            print("  EXIF: \(exifDict.keys.count) keys")
            if let date = exifDict[kCGImagePropertyExifDateTimeOriginal] {
                print("    Date: \(date)")
            } else {
                print("    Date: REMOVED")
            }
        }
        if let iptcDict = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
            print("  IPTC: \(iptcDict.keys.count) keys")
            if let keywords = iptcDict[kCGImagePropertyIPTCKeywords] as? [String] {
                print("    Keywords: \(keywords)")
            } else {
                print("    Keywords: REMOVED")
            }
        } else {
            print("  IPTC: NOT INCLUDED")
        }
        if props[kCGImagePropertyGPSDictionary] != nil {
            print("  GPS: INCLUDED")
        } else {
            print("  GPS: REMOVED")
        }

            // CRITICAL: Use CGImageDestinationAddImage instead of AddImageFromSource
            // AddImageFromSource merges metadata and cannot remove fields
            // AddImage writes the image fresh with only the metadata we specify
            // Use options to apply orientation transform so image is correctly oriented
            let imageOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceCreateThumbnailFromImageIfAbsent: false
            ]
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, imageOptions as CFDictionary) else {
                print("Failed to create CGImage from source")
                try? FileManager.default.removeItem(at: tempURL)
                return false
            }
            
            // Set orientation to 1 (normal) since we've applied the transform
            if var tiffDict = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiffDict[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiffDict
            } else if !tiff.isEmpty {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
            
            // Add image with our metadata dictionary (this replaces, not merges)
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        let imageWriteSuccess = CGImageDestinationFinalize(dest)
        
        guard imageWriteSuccess else {
            print("Failed to finalize image destination")
            // Clean up temp file
            try? FileManager.default.removeItem(at: tempURL)
            return false
        }
        
        // Replace original file with the new one that has updated metadata
        // Use replaceItemAt to keep iCloud file identity and avoid resync overrides
        let fileManager = FileManager.default
        do {
            _ = try fileManager.replaceItemAt(url, withItemAt: tempURL, backupItemName: nil, options: [])
        } catch {
            print("Error replacing file: \(error)")
            // Clean up temp file
            try? fileManager.removeItem(at: tempURL)
            return false
        }
        
        // Update Finder file system dates
        do {
            let nsURL = NSURL(fileURLWithPath: url.path)
            // Set Finder "Content created" date to capture date if available
            if let captureDate = meta.creationDate {
                try nsURL.setResourceValue(captureDate, forKey: URLResourceKey.creationDateKey)
            }
            // Always set Finder "Content modified" date to current time (when metadata was updated)
            try nsURL.setResourceValue(Date(), forKey: URLResourceKey.contentModificationDateKey)
            
            // Note: Finder's "Content created" date for images typically comes from EXIF metadata
            // which we've already written above. The kMDItemContentCreationDate is read-only
            // and managed by Spotlight, but it should update automatically from the EXIF data.
        } catch {
            // If date writing fails, log but don't fail the whole operation
            print("Warning: Could not set Finder dates: \(error)")
        }
        
        // Write Finder tags separately
        // CRITICAL: Must invalidate URL resource cache first, then use fresh URL

        // Step 1: Remove cached resource values so we get fresh state
        var mutableURL = url
        mutableURL.removeAllCachedResourceValues()

        if !meta.finderTags.isEmpty {
            // Set tags - convert Swift Array to NSArray
            do {
                let nsTags = meta.finderTags as NSArray
                try (mutableURL as NSURL).setResourceValue(nsTags, forKey: .tagNamesKey)
                print("Successfully set Finder tags: \(meta.finderTags)")
            } catch {
                print("Warning: Could not set Finder tags: \(error)")
            }
        } else {
            // Clear tags whenever metadata says empty (regardless of original state)
            // Force-remove extended attribute FIRST (most reliable method)
            MetadataService.removeFinderTagsExtendedAttribute(at: url)

            // Also try the system xattr tool as a fallback
            MetadataService.removeFinderTagsWithXattrTool(at: url)

            // Invalidate cache again after removing xattr
            mutableURL.removeAllCachedResourceValues()

            // Now set empty array via URL API (belt and suspenders)
            do {
                // Use nil to clear - this is more reliable than empty array for the last tag
                try (mutableURL as NSURL).setResourceValue(nil, forKey: .tagNamesKey)
                print("Successfully cleared Finder tags (nil)")
            } catch {
                print("Warning: Could not clear Finder tags with nil: \(error)")
                // Try empty array as fallback
                do {
                    try (mutableURL as NSURL).setResourceValue([] as NSArray, forKey: .tagNamesKey)
                    print("Successfully cleared Finder tags (empty NSArray)")
                } catch {
                    print("Warning: Could not clear Finder tags with empty NSArray: \(error)")
                }
            }

            // Refresh Spotlight metadata so Finder stops showing stale tags
            MetadataService.refreshSpotlightMetadata(at: url)

            // Invalidate cache one more time after all operations
            mutableURL.removeAllCachedResourceValues()

            // Verify they were actually removed (using fresh URL to avoid cache)
            do {
                var freshURL = url
                freshURL.removeAllCachedResourceValues()
                let resourceValues = try freshURL.resourceValues(forKeys: [.tagNamesKey])
                if let remainingTags = resourceValues.tagNames, !remainingTags.isEmpty {
                    print("Warning: Tags still exist after clearing: \(remainingTags)")
                } else {
                    print("Confirmed: Finder tags successfully removed")
                }
            } catch {
                print("Warning: Could not verify Finder tags after clearing: \(error)")
            }
        }
        
        return true
    }
    
    /// Load Finder tags from a file
    static func loadFinderTags(from url: URL) -> [String] {
        do {
            // Clear cache to get fresh values
            var mutableURL = url
            mutableURL.removeAllCachedResourceValues()
            let resourceValues = try mutableURL.resourceValues(forKeys: [.tagNamesKey])
            return resourceValues.tagNames ?? []
        } catch {
            return []
        }
    }
    
    /// Remove Finder tags by deleting the extended attribute directly.
    private static func removeFinderTagsExtendedAttribute(at url: URL) {
        let attrs = ["com.apple.metadata:_kMDItemUserTags", "com.apple.metadata:kMDItemUserTags"]
        url.withUnsafeFileSystemRepresentation { fsPath in
            guard let fsPath else {
                print("Warning: Could not get file system path for \(url.path)")
                return
            }
            for attr in attrs {
                let result = removexattr(fsPath, attr, 0)
                if result == 0 {
                    print("Successfully removed Finder tags via removexattr (\(attr))")
                } else {
                    let err = errno
                    let message = String(cString: strerror(err))
                    print("Warning: removexattr failed for \(attr) (\(err)): \(message)")
                }
            }
        }
    }

    /// Fallback: use /usr/bin/xattr to remove Finder tag attributes.
    private static func removeFinderTagsWithXattrTool(at url: URL) {
        let attrs = ["com.apple.metadata:_kMDItemUserTags", "com.apple.metadata:kMDItemUserTags"]
        for attr in attrs {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            process.arguments = ["-d", attr, url.path]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    print("Successfully removed Finder tags via xattr (\(attr))")
                } else {
                    print("Warning: xattr -d \(attr) failed with status \(process.terminationStatus)")
                }
            } catch {
                print("Warning: xattr -d \(attr) failed: \(error)")
            }
        }
    }

    /// Refresh Spotlight metadata for a file so Finder updates tags.
    private static func refreshSpotlightMetadata(at url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdimport")
        process.arguments = [url.path]
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                print("Successfully refreshed Spotlight metadata via mdimport")
            } else {
                print("Warning: mdimport failed with status: \(process.terminationStatus)")
            }
        } catch {
            print("Warning: mdimport failed: \(error)")
        }
    }

    /// Write Finder tags to a file
    static func writeFinderTags(_ tags: [String], to url: URL) -> Bool {
        do {
            try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
            return true
        } catch {
            return false
        }
    }
    
    /// Convert an image to a different format and write metadata. Used for export format conversion.
    /// Format should be one of: .jpg, .png, .heic (not .original)
    static func convertImage(from sourceURL: URL, to destURL: URL, format: ExportFormat, metadata: ImageMetadata) -> Bool {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            print("Failed to create image source for conversion")
            return false
        }
        
        // Create image with orientation transform applied
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            print("Failed to create CGImage from source")
            return false
        }
        
        // Determine destination UTI
        let destUTI: CFString
        switch format {
        case .original:
            // Shouldn't happen, but fallback to source type
            destUTI = CGImageSourceGetType(source) ?? UTType.jpeg.identifier as CFString
        case .jpg:
            destUTI = UTType.jpeg.identifier as CFString
        case .png:
            destUTI = UTType.png.identifier as CFString
        case .heic:
            destUTI = UTType.heic.identifier as CFString
        }
        
        guard let dest = CGImageDestinationCreateWithURL(destURL as CFURL, destUTI, 1, nil) else {
            print("Failed to create image destination for \(format.rawValue)")
            return false
        }
        
        // Build metadata dictionary (same as writeMetadata)
        var props: [CFString: Any] = [:]
        
        var exif: [CFString: Any] = [:]
        var tiff: [CFString: Any] = [:]
        var iptc: [CFString: Any] = [:]
        var gps: [CFString: Any] = [:]
        
        // Handle creation date
        if let d = metadata.creationDate {
            let exifDateString = exifDateFormatter.string(from: d)
            exif[kCGImagePropertyExifDateTimeOriginal] = exifDateString
            exif[kCGImagePropertyExifDateTimeDigitized] = exifDateString
            tiff[kCGImagePropertyTIFFDateTime] = exifDateString
            iptc[kCGImagePropertyIPTCDateCreated] = iptcDateFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCTimeCreated] = iptcTimeFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCDigitalCreationDate] = iptcDateFormatter.string(from: d)
            iptc[kCGImagePropertyIPTCDigitalCreationTime] = iptcTimeFormatter.string(from: d)
        }
        
        // Handle keywords
        if !metadata.keywords.isEmpty {
            iptc[kCGImagePropertyIPTCKeywords] = metadata.keywords
        }
        
        // Handle GPS
        if let c = metadata.coordinate {
            gps[kCGImagePropertyGPSLatitude] = abs(c.latitude)
            gps[kCGImagePropertyGPSLongitude] = abs(c.longitude)
            gps[kCGImagePropertyGPSLatitudeRef] = c.latitude >= 0 ? "N" : "S"
            gps[kCGImagePropertyGPSLongitudeRef] = c.longitude >= 0 ? "E" : "W"
        }
        
        // Preserve orientation in TIFF (normal orientation = 1 means no rotation needed)
        // Since we're applying the transform when creating the image, set orientation to 1
        tiff[kCGImagePropertyTIFFOrientation] = 1
        
        // Add dictionaries to props
        if !exif.isEmpty {
            props[kCGImagePropertyExifDictionary] = exif
        }
        if !tiff.isEmpty {
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        if !iptc.isEmpty {
            props[kCGImagePropertyIPTCDictionary] = iptc
        }
        if !gps.isEmpty {
            props[kCGImagePropertyGPSDictionary] = gps
        }
        
        // Add image with metadata (image is already correctly oriented from options)
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        
        guard CGImageDestinationFinalize(dest) else {
            print("Failed to finalize image destination")
            return false
        }
        
        // Write Finder tags
        if !metadata.finderTags.isEmpty {
            let nsURL = destURL as NSURL
            let nsTags = metadata.finderTags as NSArray
            try? nsURL.setResourceValue(nsTags, forKey: .tagNamesKey)
        }
        
        // Set Finder dates
        do {
            let nsURL = NSURL(fileURLWithPath: destURL.path)
            if let captureDate = metadata.creationDate {
                try nsURL.setResourceValue(captureDate, forKey: URLResourceKey.creationDateKey)
            }
            try nsURL.setResourceValue(Date(), forKey: URLResourceKey.contentModificationDateKey)
        } catch {
            print("Warning: Could not set Finder dates: \(error)")
        }
        
        return true
    }
}
