import SwiftUI
import MapKit
import Vision

/// Metadata editor: keywords, creation date, GPS, map, and location search.
struct MetadataDetailView: View {
    @ObservedObject var state: AppState
    @StateObject private var locationSearch = LocationSearchService()
    @StateObject private var visionService = VisionTagService()

    var body: some View {
        ScrollView {
            if state.hasSelection {
                VStack(alignment: .leading, spacing: 24) {
                    if state.isBatchMode {
                        batchHeader
                    }
                    metadataForm
                    
                    // Action buttons: Save and Clear on same line
                    HStack {
                        Spacer()
                        Menu {
                            Button("Clear All Keywords") {
                                state.editedMetadata.keywords = []
                                state.applyEditedMetadata()
                            }
                            Button("Clear All Finder Tags") {
                                state.editedMetadata.finderTags = []
                                state.applyEditedMetadata()
                            }
                            Button("Clear Location") {
                                state.editedMetadata.coordinate = nil
                                state.applyEditedMetadata()
                            }
                            Divider()
                            Button("Clear All Metadata", role: .destructive) {
                                state.clearAllMetadata()
                            }
                        } label: {
                            Label("Clear metadata", systemImage: "trash")
                        }
                        .help("Clear metadata fields")
                        
                        Button("Save metadata") {
                            state.applyEditedMetadata()
                            Task { await state.saveMetadata() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(state.saveInProgress)
                        .help("Write metadata to selected images")
                    }
                    
                    mapSection
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                emptySelectionView
            }
        }
        .scrollIndicators(.hidden)
    }

    private var batchHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Editing \(state.selectedItems.count) images")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var metadataForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Metadata")
                .font(.title2)
                .fontWeight(.semibold)

            VStack(alignment: .leading, spacing: 12) {
                keywordsSection
                finderTagsSection
                creationDateSection
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var keywordsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Keywords", systemImage: "tag.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Spacer()
                if let item = state.singleSelection {
                    Button {
                        Task {
                            await visionService.suggestTags(for: item.url)
                        }
                    } label: {
                        Label("Suggest Keywords / Tags", systemImage: "sparkles")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .disabled(visionService.isAnalyzing)
                    .help("Use AI to suggest keywords and tags based on image content")
                }
                AddKeywordButton(keywords: $state.editedMetadata.keywords)
            }
            
            // Current tags
            if state.editedMetadata.keywords.isEmpty {
                Text("No keywords")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(state.editedMetadata.keywords, id: \.self) { kw in
                        HStack(spacing: 4) {
                            Image(systemName: "tag.fill")
                                .font(.caption2)
                            Text(kw)
                                .font(.subheadline)
                            Button {
                                state.editedMetadata.keywords.removeAll { $0 == kw }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                }
            }
            
            // Suggested tags from Vision
            if visionService.isAnalyzing {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Analyzing image...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            } else if !visionService.suggestedTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Suggested tags:")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(visionService.suggestedTags, id: \.self) { tag in
                            Menu {
                                Button {
                                    if !state.editedMetadata.keywords.contains(tag) {
                                        state.editedMetadata.keywords = state.editedMetadata.keywords + [tag]
                                    }
                                } label: {
                                    Label("Add as Keyword", systemImage: "tag.fill")
                                }
                                Button {
                                    if !state.editedMetadata.finderTags.contains(tag) {
                                        state.editedMetadata.finderTags = state.editedMetadata.finderTags + [tag]
                                    }
                                } label: {
                                    Label("Add as Finder Tag", systemImage: "tag.circle.fill")
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.caption2)
                                    Text(tag)
                                        .font(.caption)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.blue.opacity(0.15), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Button("Clear suggestions") {
                        visionService.clearSuggestions()
                    }
                    .font(.caption2)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
                .background(Color.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            
            if let error = visionService.errorMessage {
                Text("Error: \(error)")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.top, 4)
            }
        }
    }
    
    private var finderTagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Finder Tags", systemImage: "tag.circle.fill")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Spacer()
                AddKeywordButton(keywords: $state.editedMetadata.finderTags)
            }
            if state.editedMetadata.finderTags.isEmpty {
                Text("No Finder tags")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(state.editedMetadata.finderTags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Image(systemName: "tag.circle.fill")
                                .font(.caption2)
                            Text(tag)
                                .font(.subheadline)
                            Button {
                                state.editedMetadata.finderTags.removeAll { $0 == tag }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
    }

    private var creationDateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Capture date", systemImage: "camera")
                .font(.subheadline)
                .fontWeight(.medium)
            
            // Get the date to display (edited or original from image)
            let displayDate: Date = {
                if let edited = state.editedMetadata.creationDate {
                    return edited
                } else if let original = state.singleSelection?.metadata.creationDate {
                    return original
                } else {
                    return Date()
                }
            }()
            
            let isOriginalDate = state.editedMetadata.creationDate == nil && state.singleSelection?.metadata.creationDate != nil
            
            HStack(spacing: 12) {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { displayDate },
                        set: { newDate in
                            // User changed the date - save it
                            state.editedMetadata.creationDate = newDate
                        }
                    ),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                if state.editedMetadata.creationDate != nil {
                    Button("Clear") {
                        state.editedMetadata.creationDate = nil
                    }
                    .buttonStyle(.borderless)
                    .help("Revert to original capture date")
                }
            }
            
            if isOriginalDate {
                Text("Original capture date (change to edit)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let date = state.editedMetadata.creationDate {
                Text("Modified: \(formatDate(date))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private var mapSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("Location", systemImage: "location")
                .font(.title2)
                .fontWeight(.semibold)
                .padding(.bottom, 12)

            // Display location name if available
            if let locationName = locationSearch.locationName {
                HStack(spacing: 6) {
                    Image(systemName: "mappin.circle.fill")
                        .foregroundStyle(.secondary)
                    Text(locationName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 12)
            } else if state.editedMetadata.coordinate != nil {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Loading location name...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 12)
            }
            
            // 5 saved location buttons (moved here, under the address text)
            VStack(alignment: .leading, spacing: 8) {
                Text("Saved Locations")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                
                HStack(spacing: 8) {
                    ForEach(0..<5, id: \.self) { index in
                        SavedLocationButton(
                            slot: index,
                            savedLocation: state.savedLocations[index],
                            state: state,
                            locationSearch: locationSearch
                        )
                    }
                }
            }
            .padding(.bottom, 12)

            MapLocationView(
                coordinate: Binding(
                    get: { state.editedMetadata.coordinate },
                    set: { state.editedMetadata.coordinate = $0 }
                ),
                searchService: locationSearch,
                onSetLocation: { state.setLocation($0) }
            )
        }
        .onChange(of: state.editedMetadata.coordinateString) { _, _ in
            Task {
                await locationSearch.updateLocationName(for: state.editedMetadata.coordinate)
            }
        }
        .task {
            // Load location name on initial appearance
            await locationSearch.updateLocationName(for: state.editedMetadata.coordinate)
        }
    }
    

    private var emptySelectionView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Select images from the list")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Select one or more images to view and edit metadata, including keywords, creation date, and GPS location.")
                .font(.body)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 80)
    }
}

/// Button for a saved location slot
struct SavedLocationButton: View {
    let slot: Int
    let savedLocation: AppState.SavedLocation?
    @ObservedObject var state: AppState
    @ObservedObject var locationSearch: LocationSearchService
    
    var body: some View {
        Button(action: {
            // Apply saved location to images
            if savedLocation != nil {
                state.applySavedLocation(slot)
            }
        }) {
            VStack(spacing: 4) {
                if let saved = savedLocation {
                    Image(systemName: "mappin.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.blue)
                    if let name = saved.name {
                        Text(name)
                            .font(.caption)
                            .lineLimit(1)
                    } else {
                        Text("\(saved.coordinate.latitude, specifier: "%.4f"), \(saved.coordinate.longitude, specifier: "%.4f")")
                            .font(.caption2)
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: "mappin.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("Slot \(slot + 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(
                savedLocation != nil ? Color.blue.opacity(0.1) : Color.secondary.opacity(0.1),
                in: RoundedRectangle(cornerRadius: 8)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if savedLocation != nil {
                Button("Apply to Images") {
                    state.applySavedLocation(slot)
                }
                Button("Update from Current Location") {
                    Task {
                        await state.saveCurrentLocationToSlot(slot)
                    }
                }
                .disabled(state.editedMetadata.coordinate == nil)
                Divider()
                Button("Clear", role: .destructive) {
                    state.clearSavedLocation(slot)
                }
            } else {
                Button("Save Current Location") {
                    Task {
                        await state.saveCurrentLocationToSlot(slot)
                    }
                }
                .disabled(state.editedMetadata.coordinate == nil)
            }
        }
    }
}

/// Button that adds a new keyword via a small popover/text field.
struct AddKeywordButton: View {
    @Binding var keywords: [String]
    @State private var isAdding = false
    @State private var newKeyword = ""

    var body: some View {
        Button {
            isAdding = true
        } label: {
            Label("Add", systemImage: "plus.circle.fill")
                .font(.subheadline)
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isAdding, arrowEdge: .top) {
            HStack(spacing: 8) {
                TextField("Keyword", text: $newKeyword)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
                    .onSubmit { submitKeyword() }
                Button("Add") { submitKeyword() }
                    .buttonStyle(.borderedProminent)
                    .disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
        }
        .onChange(of: isAdding) { _, showing in
            if !showing { newKeyword = "" }
        }
    }

    private func submitKeyword() {
        let k = newKeyword.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty, !keywords.contains(k) else { return }
        keywords = keywords + [k]
        newKeyword = ""
        isAdding = false
    }
}

/// Simple flow layout for keyword chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (idx, origin) in result.origins.enumerated() {
            subviews[idx].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var origins: [CGPoint] = []

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }

        let width = min(maxWidth == .infinity ? x : maxWidth, x)
        let height = y + rowHeight
        return (CGSize(width: width, height: height), origins)
    }
}
