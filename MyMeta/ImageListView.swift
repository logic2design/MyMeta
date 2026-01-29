import SwiftUI
import AppKit
import ImageIO

/// Sidebar list of loaded images with multi-selection.
struct ImageListView: View {
    @ObservedObject var state: AppState

    var body: some View {
        Group {
            if state.images.isEmpty {
                emptyStateView
            } else {
                KeyboardHandlingList(state: state)
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 280, max: 400)
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No images loaded")
                .font(.headline)
                .foregroundStyle(.secondary)
            Button {
                state.chooseAndAddImages()
            } label: {
                Label("Add Images", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("Or drag and drop images here")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleEmptyStateDrop(providers: providers)
        }
    }
    
    private func handleEmptyStateDrop(providers: [NSItemProvider]) -> Bool {
        var urls: [URL] = []
        let group = DispatchGroup()
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier("public.file-url") {
                group.enter()
                provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, error in
                    defer { group.leave() }
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    }
                }
            }
        }
        
        group.notify(queue: .main) {
            if !urls.isEmpty {
                state.addImages(from: urls)
            }
        }
        
        return !providers.isEmpty
    }
}

struct KeyboardHandlingList: View {
    @ObservedObject var state: AppState
    @FocusState private var isFocused: Bool
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var urls: [URL] = []
        let group = DispatchGroup()
        
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier("public.file-url") {
                group.enter()
                provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, error in
                    defer { group.leave() }
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    }
                }
            }
        }
        
        group.notify(queue: .main) {
            if !urls.isEmpty {
                state.addImages(from: urls)
            }
        }
        
        return !providers.isEmpty
    }
    
    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(state.images.enumerated()), id: \.element.id) { index, item in
                    ImageListRow(
                        item: item,
                        isSelected: state.selectedIDs.contains(item.id),
                        onSelect: {
                            state.toggleSelection(item.id)
                            if let idx = state.images.firstIndex(where: { $0.id == item.id }) {
                                state.focusedImageIndex = idx
                            }
                            // Ensure focus when selecting
                            isFocused = true
                        },
                        onSelectOnly: {
                            state.selectOnly(item.id)
                            if let idx = state.images.firstIndex(where: { $0.id == item.id }) {
                                state.focusedImageIndex = idx
                            }
                            // Ensure focus when selecting
                            isFocused = true
                        }
                    )
                    .id(item.id)
                }
                .onDelete(perform: state.removeImages(at:))
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                handleDrop(providers: providers)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .padding(.top, 1) // Small padding to prevent sliding under toolbar
            .focusable()
            .focused($isFocused)
            .onAppear {
                // Set focus when view appears
                DispatchQueue.main.async {
                    isFocused = true
                }
            }
            .onChange(of: state.focusedImageIndex) { _, newIndex in
                // Scroll to focused item when it changes
                if let index = newIndex, index < state.images.count {
                    let item = state.images[index]
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(item.id, anchor: .center)
                    }
                }
            }
            .onChange(of: state.selectedIDs) { _, _ in
                // Ensure focus is maintained when selection changes
                if !isFocused {
                    DispatchQueue.main.async {
                        isFocused = true
                    }
                }
                // Scroll to first selected item when selection changes
                if let selectedID = state.selectedIDs.first,
                   let item = state.images.first(where: { $0.id == selectedID }) {
                    // Use a slight delay to ensure the list has updated
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            proxy.scrollTo(item.id, anchor: .center)
                        }
                    }
                }
            }
            .onKeyPress(.upArrow) {
                state.selectPrevious()
                return .handled
            }
            .onKeyPress(.downArrow) {
                state.selectNext()
                return .handled
            }
            .onKeyPress(KeyEquivalent("z")) {
                state.toggleDeletionMark()
                return .handled
            }
        }
    }
}


struct ImageListRow: View {
    let item: ImageItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onSelectOnly: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if item.metadata.markedForDeletion {
                Image(systemName: "z.circle.fill")
                    .foregroundStyle(.red)
                    .font(.title3)
            }
            thumbnailView
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(item.filename)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if item.metadata.coordinate != nil {
                        Image(systemName: "location.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if item.metadata.creationDate != nil {
                        Image(systemName: "calendar")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if item.metadata.markedForDeletion {
                        Text("(Delete)")
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }
                }
                metadataSummary
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(isSelected ? Color.accentColor.opacity(0.15) : (item.metadata.markedForDeletion ? Color.red.opacity(0.1) : Color.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onSelectOnly() }
        .onTapGesture(count: 1) { onSelect() }
        .draggable(item.url)
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let thumb = loadThumbnail(for: item.url) {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.2))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
        }
    }

    private var metadataSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Keywords
            if !item.metadata.keywords.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(item.metadata.keywords.prefix(3), id: \.self) { kw in
                            Text(kw)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.2), in: Capsule())
                        }
                        if item.metadata.keywords.count > 3 {
                            Text("+\(item.metadata.keywords.count - 3)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            // Finder tags (orange like in metadata pane)
            if !item.metadata.finderTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(item.metadata.finderTags.prefix(4), id: \.self) { tag in
                            HStack(spacing: 3) {
                                Image(systemName: "tag.circle.fill")
                                    .font(.caption2)
                                Text(tag)
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                        }
                        if item.metadata.finderTags.count > 4 {
                            Text("+\(item.metadata.finderTags.count - 4)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func loadThumbnail(for url: URL) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 88
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}
