import Foundation
import SwiftUI
import AppKit
import CoreLocation
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    // Defer mutations to avoid publishing during view update cycles, always on main actor
    private func deferMutation(_ work: @escaping () -> Void) {
        Task { @MainActor in
            work()
        }
    }

    @Published var images: [ImageItem] = []
    @Published var selectedIDs: Set<UUID> = []
    @Published var editedMetadata: ImageMetadata = ImageMetadata()
    @Published var isBatchMode: Bool = false
    @Published var errorMessage: String?
    @Published var showingError = false
    @Published var saveInProgress = false
    @Published var showingDeleteConfirmation = false
    @Published var showingUnsavedChangesWarning = false
    @Published var focusedImageIndex: Int? = nil
    @Published var dirtyImageIDs: Set<UUID> = []  // Images with unsaved changes to disk
    @Published var showingPhotosAlbumPicker = false
    @Published var showingExportNaming = false
    @Published var exportNamingOptions = ExportNamingOptions()
    @Published var showingTerms = false
    @Published var showingTermsFromHelp = false // Track if opened from Help menu
    
    // Terms acceptance
    @Published var termsAcceptanceDate: Date? = nil {
        didSet {
            saveTermsAcceptance()
        }
    }
    
    private let termsAcceptanceKey = "MyMetaTermsAcceptanceDate"
    
    // Saved locations (5 slots)
    @Published var savedLocations: [SavedLocation?] = Array(repeating: nil, count: 5) {
        didSet {
            if !isLoadingLocations {
                saveSavedLocations()
            }
        }
    }
    
    struct SavedLocation: Identifiable, Codable {
        let id: UUID
        var latitude: Double
        var longitude: Double
        var name: String?
        
        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        
        init(id: UUID = UUID(), coordinate: CLLocationCoordinate2D, name: String?) {
            self.id = id
            self.latitude = coordinate.latitude
            self.longitude = coordinate.longitude
            self.name = name
        }
    }
    
    private let savedLocationsKey = "MyMetaSavedLocations"
    private var isLoadingLocations = false
    
    init() {
        isLoadingLocations = true
        loadSavedLocations()
        isLoadingLocations = false
        loadTermsAcceptance()
        
        // Show terms on first launch if not accepted
        if termsAcceptanceDate == nil {
            showingTerms = true
        }
    }
    
    func acceptTerms() {
        termsAcceptanceDate = Date()
    }
    
    func clearTermsAcceptance() {
        termsAcceptanceDate = nil
        showingTermsFromHelp = false
        // Delay slightly to ensure window state updates
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.showingTerms = true
        }
    }
    
    private func saveTermsAcceptance() {
        if let date = termsAcceptanceDate {
            UserDefaults.standard.set(date, forKey: termsAcceptanceKey)
        } else {
            UserDefaults.standard.removeObject(forKey: termsAcceptanceKey)
        }
    }
    
    private func loadTermsAcceptance() {
        if let date = UserDefaults.standard.object(forKey: termsAcceptanceKey) as? Date {
            termsAcceptanceDate = date
        }
    }
    
    private func saveSavedLocations() {
        // Convert to a codable format: array of dictionaries
        var locationsToSave: [[String: Any]] = []
        for location in savedLocations {
            if let loc = location {
                locationsToSave.append([
                    "id": loc.id.uuidString,
                    "latitude": loc.latitude,
                    "longitude": loc.longitude,
                    "name": loc.name ?? ""
                ])
            } else {
                locationsToSave.append([:]) // Empty dict for nil
            }
        }
        UserDefaults.standard.set(locationsToSave, forKey: savedLocationsKey)
    }
    
    private func loadSavedLocations() {
        guard let locationsArray = UserDefaults.standard.array(forKey: savedLocationsKey) as? [[String: Any]] else {
            return
        }
        
        var loaded: [SavedLocation?] = []
        for (index, dict) in locationsArray.enumerated() {
            if index >= 5 { break } // Only load 5 slots
            if dict.isEmpty {
                loaded.append(nil)
            } else if let idString = dict["id"] as? String,
                      let id = UUID(uuidString: idString),
                      let lat = dict["latitude"] as? Double,
                      let lon = dict["longitude"] as? Double {
                let name = dict["name"] as? String
                let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                loaded.append(SavedLocation(id: id, coordinate: coord, name: name?.isEmpty == false ? name : nil))
            } else {
                loaded.append(nil)
            }
        }
        
        // Ensure we have exactly 5 slots
        while loaded.count < 5 {
            loaded.append(nil)
        }
        savedLocations = Array(loaded.prefix(5))
    }

    var selectedItems: [ImageItem] {
        images.filter { selectedIDs.contains($0.id) }
    }

    var singleSelection: ImageItem? {
        selectedItems.count == 1 ? selectedItems.first : nil
    }

    var hasSelection: Bool { !selectedIDs.isEmpty }

    /// True when editedMetadata differs from current selection OR there are dirty images waiting to be saved.
    var hasUnsavedChanges: Bool {
        // Check if any selected images have pending changes to disk
        let selectedHasDirty = !selectedIDs.intersection(dirtyImageIDs).isEmpty
        if selectedHasDirty {
            return true
        }
        // Also check if current edits differ from in-memory state
        if let one = singleSelection {
            return editedMetadata != one.metadata
        }
        if !selectedItems.isEmpty {
            return editedMetadata != batchTemplate()
        }
        return false
    }
    
    // Coalesce and defer sync to avoid publishing during view updates
    private var isSyncScheduled = false
    func scheduleSyncEditedFromSelection() {
        guard !isSyncScheduled else { return }
        isSyncScheduled = true
        Task { @MainActor in
            // first hop already ensured by Task; perform a slight yield to let current publishes settle
            await Task.yield()
            self.isSyncScheduled = false
            self.syncEditedFromSelection()
        }
    }

    /// Update edited metadata from current selection (single → use that item; multi → batch template). Callers should defer invocation via DispatchQueue.main.async when invoked from selection changes.
    private func syncEditedFromSelection() {
        if let one = self.singleSelection {
            self.isBatchMode = false
            self.editedMetadata = one.metadata
        } else if !self.selectedItems.isEmpty {
            self.isBatchMode = true
            self.editedMetadata = self.batchTemplate()
        } else {
            self.isBatchMode = false
            self.editedMetadata = ImageMetadata()
        }
    }

    /// Load images from chosen folder/file(s).
    func addImages(from urls: [URL]) {
        for url in urls {
            guard MetadataService.isSupported(url: url) else { continue }
            if images.contains(where: { $0.url == url }) { continue }
            if let meta = MetadataService.loadMetadata(from: url) {
                images.append(ImageItem(url: url, metadata: meta))
            } else {
                images.append(ImageItem(url: url, metadata: ImageMetadata()))
            }
        }
    }

    /// Add images imported from Apple Photos. Stores asset identifiers so we can sync changes/deletes back to the library.
    func addImagesFromPhotos(urls: [URL], phAssetLocalIdentifiers: [String]) {
        let ids = phAssetLocalIdentifiers
        for (i, url) in urls.enumerated() {
            guard MetadataService.isSupported(url: url) else { continue }
            if images.contains(where: { $0.url == url }) { continue }
            let phId = i < ids.count ? ids[i] : nil
            if let meta = MetadataService.loadMetadata(from: url) {
                images.append(ImageItem(url: url, metadata: meta, phAssetLocalIdentifier: phId))
            } else {
                images.append(ImageItem(url: url, metadata: ImageMetadata(), phAssetLocalIdentifier: phId))
            }
        }
    }

    func removeImages(at indices: IndexSet) {
        let toRemove = indices.map { images[$0].id }
        selectedIDs.subtract(toRemove)
        dirtyImageIDs.subtract(toRemove)
        images.remove(atOffsets: indices)
    }

    /// Clear all images from the list
    func clearAllImages() {
        images.removeAll()
        selectedIDs.removeAll()
        dirtyImageIDs.removeAll()
        focusedImageIndex = nil
        scheduleSyncEditedFromSelection()
    }

    func selectAll() {
        deferMutation { [weak self] in
            guard let self = self else { return }
            self.selectedIDs = Set(self.images.map { $0.id })
            self.scheduleSyncEditedFromSelection()
        }
    }

    func clearSelection() {
        deferMutation { [weak self] in
            guard let self = self else { return }
            self.selectedIDs = []
            self.scheduleSyncEditedFromSelection()
        }
    }

    func toggleSelection(_ id: UUID) {
        deferMutation { [weak self] in
            guard let self = self else { return }
            if self.selectedIDs.contains(id) {
                self.selectedIDs.remove(id)
            } else {
                self.selectedIDs.insert(id)
            }
            self.scheduleSyncEditedFromSelection()
        }
    }

    func selectOnly(_ id: UUID) {
        deferMutation { [weak self] in
            guard let self = self else { return }
            self.selectedIDs = [id]
            if let idx = self.images.firstIndex(where: { $0.id == id }) {
                self.focusedImageIndex = idx
            }
            self.scheduleSyncEditedFromSelection()
        }
    }

    /// For batch: keywords union, finder tags union, earliest capture date, first coordinate (or nil if mixed).
    private func batchTemplate() -> ImageMetadata {
        let items = selectedItems
        guard !items.isEmpty else { return ImageMetadata() }
        var kw = Set<String>()
        var ft = Set<String>()
        var date: Date?
        var coord: CLLocationCoordinate2D?
        for i in items {
            kw.formUnion(i.metadata.keywords)
            ft.formUnion(i.metadata.finderTags)
            // Use earliest capture date if multiple images have dates
            if let d = i.metadata.creationDate {
                if date == nil || d < date! { date = d }
            }
            if coord == nil, let c = i.metadata.coordinate { coord = c }
        }
        return ImageMetadata(
            keywords: Array(kw).sorted(),
            finderTags: Array(ft).sorted(),
            creationDate: date,
            coordinate: coord
        )
    }

    /// Apply current edited metadata to selection. Single → that item; batch → all selected.
    func applyEditedMetadata() {
        let meta = editedMetadata
        for i in selectedItems {
            guard let idx = images.firstIndex(where: { $0.id == i.id }) else { continue }
            if isBatchMode {
                // In batch mode, use the edited values directly (including nil for cleared values)
                images[idx].metadata = ImageMetadata(
                    keywords: meta.keywords,
                    finderTags: meta.finderTags,
                    creationDate: meta.creationDate,  // Use edited date (can be nil if cleared)
                    coordinate: meta.coordinate      // Use edited coordinate (can be nil if cleared)
                )
            } else {
                // For single selection, use the edited metadata directly
                // If creationDate is nil in editedMetadata, it means it was cleared, so use nil
                images[idx].metadata = ImageMetadata(
                    keywords: meta.keywords,
                    finderTags: meta.finderTags,
                    creationDate: meta.creationDate,  // Use edited date (can be nil if cleared)
                    coordinate: meta.coordinate        // Use edited coordinate (can be nil if cleared)
                )
            }
            // Mark this image as having unsaved changes to disk
            dirtyImageIDs.insert(i.id)
        }
    }

    /// Write metadata to disk for all selected images. Also updates Apple Photos assets when those images were imported from Photos.
    func saveMetadata() async {
        saveInProgress = true
        errorMessage = nil
        var failed: [String] = []

        let itemsToSave = selectedItems

        for item in itemsToSave {
            guard let idx = images.firstIndex(where: { $0.id == item.id }) else {
                failed.append(item.filename)
                continue
            }
            let currentMetadata = images[idx].metadata
            if !MetadataService.writeMetadata(currentMetadata, to: item.url) {
                failed.append(item.filename)
                continue
            }
            dirtyImageIDs.remove(item.id)

            if let phId = item.phAssetLocalIdentifier {
                print("Updating Photos asset \(phId) for \(item.filename):")
                print("  Creation Date: \(currentMetadata.creationDate?.description ?? "nil")")
                print("  Location: \(currentMetadata.coordinate != nil ? "\(currentMetadata.coordinate!.latitude), \(currentMetadata.coordinate!.longitude)" : "nil")")
                
                let ok = await PhotosAlbumService.updateAssetInPhotos(
                    localIdentifier: phId,
                    creationDate: currentMetadata.creationDate,
                    coordinate: currentMetadata.coordinate
                )
                if !ok {
                    print("  ❌ Photos update FAILED for \(item.filename)")
                    failed.append("\(item.filename) (Photos)")
                } else {
                    print("  ✅ Photos update succeeded for \(item.filename)")
                }
            }
        }

        saveInProgress = false
        if !failed.isEmpty {
            errorMessage = "Failed to save: " + failed.joined(separator: ", ")
            showingError = true
        }
    }

    /// Set location for current selection (from search or map). Overwrites or sets if none.
    func setLocation(_ coordinate: CLLocationCoordinate2D) {
        editedMetadata.coordinate = coordinate
        applyEditedMetadata()
    }
    
    /// Save current location to a button slot (0-4)
    func saveLocationToSlot(_ slot: Int, coordinate: CLLocationCoordinate2D, name: String? = nil) {
        guard slot >= 0 && slot < 5 else { return }
        savedLocations[slot] = SavedLocation(coordinate: coordinate, name: name)
    }
    
    /// Apply a saved location to the highlighted images
    func applySavedLocation(_ slot: Int) {
        guard slot >= 0 && slot < 5,
              let saved = savedLocations[slot] else { return }
        setLocation(saved.coordinate)
    }
    
    /// Clear a saved location slot
    func clearSavedLocation(_ slot: Int) {
        guard slot >= 0 && slot < 5 else { return }
        savedLocations[slot] = nil
    }
    
    /// Save current edited location to a slot
    func saveCurrentLocationToSlot(_ slot: Int) async {
        guard slot >= 0 && slot < 5,
              let coord = editedMetadata.coordinate else { return }
        // Get location name if possible
        let searchService = LocationSearchService()
        let name = await searchService.reverseGeocode(coord)
        saveLocationToSlot(slot, coordinate: coord, name: name)
    }

    /// Open file/folder picker and add chosen images.
    func chooseAndAddImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .folder]
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            var urls: [URL] = []
            for url in panel.urls {
                if url.hasDirectoryPath {
                    if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) {
                        for case let f as URL in enumerator {
                            if f.hasDirectoryPath { continue }
                            if MetadataService.isSupported(url: f) { urls.append(f) }
                        }
                    }
                } else {
                    urls.append(url)
                }
            }
            self?.addImages(from: urls)
        }
    }

    /// Show export naming dialog, then export selected images to a chosen folder with updated metadata.
    func exportImages() {
        applyEditedMetadata()
        let items = selectedItems
        guard !items.isEmpty else { return }
        showingExportNaming = true
    }
    
    /// Show folder picker for export (called after naming dialog is confirmed).
    func showFolderPickerForExport() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder to export \(items.count) image(s) with updated metadata."
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url, let self = self else { return }
            self.performExport(to: folder)
        }
    }
    
    /// Perform the actual export after naming options are confirmed.
    func performExport(to folder: URL) {
        let items = selectedItems
        guard !items.isEmpty else { return }
        
        var failed: [String] = []
        let fm = FileManager.default
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        
        // Get folder name for useFolderName option
        let folderName = folder.lastPathComponent
        
        // Group items by generated name for numbering
        var nameGroups: [String: [ImageItem]] = [:]
        for item in items {
            // Generate a key based on the naming options (without numbering)
            let nameKey: String
            if exportNamingOptions.keepCurrentName {
                nameKey = item.url.deletingPathExtension().lastPathComponent
            } else if exportNamingOptions.useFolderName {
                nameKey = folderName
            } else if !exportNamingOptions.customNamePrefix.isEmpty {
                nameKey = exportNamingOptions.customNamePrefix
            } else {
                // Use date as key if date is selected, otherwise use a unique key per item
                if exportNamingOptions.useCustomDate {
                    nameKey = dateFormatter.string(from: exportNamingOptions.customDate)
                } else if exportNamingOptions.useCurrentDate {
                    nameKey = dateFormatter.string(from: Date())
                } else if let date = item.metadata.creationDate, exportNamingOptions.useCaptureDate {
                    nameKey = dateFormatter.string(from: date)
                } else {
                    // No base name or date, each item is unique
                    nameKey = item.url.deletingPathExtension().lastPathComponent
                }
            }
            nameGroups[nameKey, default: []].append(item)
        }
        
        // Export each item with naming convention
        for (_, groupItems) in nameGroups {
            for (index, item) in groupItems.enumerated() {
                guard let idx = images.firstIndex(where: { $0.id == item.id }) else {
                    failed.append(item.filename)
                    continue
                }
                let meta = images[idx].metadata
                
                // Generate filename based on naming options
                let baseName = exportNamingOptions.generateFilename(
                    for: item,
                    folderName: folderName,
                    dateFormatter: dateFormatter,
                    index: index + 1,
                    totalForName: groupItems.count
                )
                
                // Determine file extension based on export format
                let ext: String
                if exportNamingOptions.exportFormat == .original {
                    ext = item.url.pathExtension
                } else {
                    ext = exportNamingOptions.exportFormat.fileExtension
                }
                
                var dest = folder.appendingPathComponent("\(baseName).\(ext)")
                
                // Handle duplicates (if filename already exists, add number)
                var n = 1
                while fm.fileExists(atPath: dest.path) {
                    dest = folder.appendingPathComponent("\(baseName)_\(n).\(ext)")
                    n += 1
                }
                
                do {
                    // If format conversion needed, convert; otherwise copy
                    if exportNamingOptions.exportFormat != .original {
                        if !MetadataService.convertImage(from: item.url, to: dest, format: exportNamingOptions.exportFormat, metadata: meta) {
                            failed.append(item.filename)
                            continue
                        }
                    } else {
                        // Copy original file
                        try fm.copyItem(at: item.url, to: dest)
                        // Write metadata to copied file
                        if !MetadataService.writeMetadata(meta, to: dest) {
                            failed.append(item.filename)
                        }
                    }
                } catch {
                    failed.append(item.filename)
                }
            }
        }
        
        if !failed.isEmpty {
            errorMessage = "Export failed for: " + failed.joined(separator: ", ")
            showingError = true
        }
    }
    
    /// Clear all metadata (keywords, tags, location) from selected images - preserves capture date
    func clearAllMetadata() {
        // Preserve the current capture date - only manual changes allowed
        let currentDate = editedMetadata.creationDate
        // Update editedMetadata to cleared values, keeping the capture date
        editedMetadata = ImageMetadata(
            keywords: [],
            finderTags: [],
            creationDate: currentDate,
            coordinate: nil
        )
        // Then apply the cleared metadata to all selected images
        applyEditedMetadata()
    }
    
    /// Navigate to next image
    func selectNext() {
        deferMutation { [weak self] in
            guard let self = self else { return }
            if let current = self.focusedImageIndex, current < self.images.count - 1 {
                let nextId = self.images[current + 1].id
                self.selectedIDs = [nextId]
                self.focusedImageIndex = current + 1
            } else if self.images.isEmpty == false {
                let firstId = self.images[0].id
                self.selectedIDs = [firstId]
                self.focusedImageIndex = 0
            }
            self.scheduleSyncEditedFromSelection()
        }
    }
    
    /// Navigate to previous image
    func selectPrevious() {
        deferMutation { [weak self] in
            guard let self = self else { return }
            if let current = self.focusedImageIndex, current > 0 {
                let prevId = self.images[current - 1].id
                self.selectedIDs = [prevId]
                self.focusedImageIndex = current - 1
            } else if !self.images.isEmpty {
                let last = self.images.count - 1
                let lastId = self.images[last].id
                self.selectedIDs = [lastId]
                self.focusedImageIndex = last
            }
            self.scheduleSyncEditedFromSelection()
        }
    }
    
    /// Toggle deletion mark (z key) - flags current focused image and moves to next
    func toggleDeletionMark() {
        deferMutation { [weak self] in
            guard let self = self else { return }
            if let currentIndex = self.focusedImageIndex, currentIndex < self.images.count {
                self.images[currentIndex].metadata.markedForDeletion.toggle()
                if currentIndex < self.images.count - 1 {
                    let nextId = self.images[currentIndex + 1].id
                    self.selectedIDs = [nextId]
                    self.focusedImageIndex = currentIndex + 1
                }
            } else if let firstItem = self.images.first {
                self.selectedIDs = [firstItem.id]
                self.focusedImageIndex = 0
                if let idx = self.images.firstIndex(where: { $0.id == firstItem.id }) {
                    self.images[idx].metadata.markedForDeletion.toggle()
                }
            }
            self.scheduleSyncEditedFromSelection()
        }
    }
    
    /// Get count of images marked for deletion
    var deletionMarkedCount: Int {
        images.filter { $0.metadata.markedForDeletion }.count
    }
    
    /// Delete all images marked for deletion. Removes from Apple Photos when applicable, then moves files to trash.
    func deleteMarkedImages() async {
        let toDelete = images.filter { $0.metadata.markedForDeletion }
        var failed: [String] = []
        var idsToRemove: Set<UUID> = []
        let phIds = toDelete.compactMap(\.phAssetLocalIdentifier)
        let photosFailed = Set(phIds.isEmpty ? [] : await PhotosAlbumService.deleteAssetsFromPhotos(localIdentifiers: phIds))

        for item in toDelete {
            if let phId = item.phAssetLocalIdentifier, photosFailed.contains(phId) {
                failed.append(item.filename)
                continue
            }
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                idsToRemove.insert(item.id)
            } catch {
                failed.append(item.filename)
            }
        }

        for id in idsToRemove {
            images.removeAll { $0.id == id }
            selectedIDs.remove(id)
            dirtyImageIDs.remove(id)
        }

        if !failed.isEmpty {
            errorMessage = "Failed to delete: " + failed.joined(separator: ", ")
            showingError = true
        }

        scheduleSyncEditedFromSelection()
    }
    
    /// Select images from a folder
    func selectImagesByFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Select Folder"
        panel.begin { [weak self] response in
            guard response == .OK, let folderURL = panel.url else { return }
            guard let self = self else { return }
            let folderImages = self.images.filter { $0.url.deletingLastPathComponent() == folderURL }
            self.deferMutation { [weak self] in
                guard let self = self else { return }
                self.selectedIDs = Set(folderImages.map { $0.id })
                self.scheduleSyncEditedFromSelection()
            }
        }
    }
}

