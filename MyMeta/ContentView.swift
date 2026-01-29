import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var keyMonitor: Any?

    var body: some View {
        NavigationSplitView {
            ImageListView(state: state)
                .navigationTitle("Images")
                .navigationSplitViewColumnWidth(min: 250, ideal: 350, max: 500)
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        Button {
                            NSApp.keyWindow?.firstResponder?.tryToPerform(#selector(NSSplitViewController.toggleSidebar(_:)), with: nil)
                        } label: {
                            Label("Hide", systemImage: "sidebar.left")
                        }
                        .help("Toggle sidebar")
                    }
                    
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            state.chooseAndAddImages()
                        } label: {
                            Label("Add", systemImage: "folder.badge.plus")
                        }
                        .help("Add images")
                        .keyboardShortcut("o", modifiers: .command)
                        
                        Button {
                            state.showingPhotosAlbumPicker = true
                        } label: {
                            Label("Photos", systemImage: "photo.on.rectangle")
                        }
                        .help("Import from Photos album")
                        .keyboardShortcut("i", modifiers: [.command, .shift])

                        Button {
                            state.selectAll()
                        } label: {
                            Label("Select All", systemImage: "checkmark.circle")
                        }
                        .help("Select All")
                        .keyboardShortcut("a", modifiers: .command)

                        Button {
                            state.clearSelection()
                        } label: {
                            Label("Unselect", systemImage: "xmark.circle")
                        }
                        .help("Unselect")

                    }

                    if state.deletionMarkedCount > 0 {
                        ToolbarItem(placement: .destructiveAction) {
                            Button {
                                state.showingDeleteConfirmation = true
                            } label: {
                                Label("Delete Marked (\(state.deletionMarkedCount))", systemImage: "trash")
                            }
                            .help("Delete images marked for deletion")
                        }
                    }
                }
        } detail: {
            MetadataDetailView(state: state)
                .navigationTitle("")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Text("MyMeta")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.blue)
                    }
                    
                    ToolbarItemGroup(placement: .primaryAction) {
                        PreviewWindowButton()
                            .environmentObject(state)

                        Button {
                            if state.hasUnsavedChanges {
                                state.showingUnsavedChangesWarning = true
                            } else {
                                state.clearAllImages()
                            }
                        } label: {
                            Label("Clear", systemImage: "square.stack.3d.up.slash")
                        }
                        .help("Clear")
                        .disabled(state.images.isEmpty)

                        Button {
                            state.applyEditedMetadata()
                            Task { await state.saveMetadata() }
                        } label: {
                            Label("Save", systemImage: "square.and.arrow.down.on.square")
                        }
                        .help("Save")
                        .disabled(!state.hasSelection || state.saveInProgress)
                        
                        ShareButton(items: state.hasSelection ? state.selectedItems.map { $0.url } : [])

                        Button {
                            state.exportImages()
                        } label: {
                            Label("Export", systemImage: "photo.badge.arrow.down")
                        }
                        .help("Export images to folder with updated metadata")
                        .disabled(!state.hasSelection)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .alert("Error", isPresented: $state.showingError) {
            Button("OK", role: .cancel) {
                state.showingError = false
                state.errorMessage = nil
            }
        } message: {
            if let msg = state.errorMessage {
                Text(msg)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenImages"))) { _ in
            state.chooseAndAddImages()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("SelectByFolder"))) { _ in
            state.selectImagesByFolder()
        }
        .onAppear {
            if !state.images.isEmpty && state.focusedImageIndex == nil {
                state.focusedImageIndex = 0
            }
            setupKeyMonitor()
        }
        .onDisappear {
            // Clean up key monitor
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
        .focusable()
        .onKeyPress(.upArrow) {
            // Allow arrow keys to work at window level too
            if state.hasSelection {
                state.selectPrevious()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.downArrow) {
            // Allow arrow keys to work at window level too
            if state.hasSelection {
                state.selectNext()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(KeyEquivalent("z")) {
            // Handle 'z' key at the window level as fallback
            if state.hasSelection {
                state.toggleDeletionMark()
                return .handled
            }
            return .ignored
        }
        .alert("Delete Images", isPresented: $state.showingDeleteConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                Task { await state.deleteMarkedImages() }
            }
        } message: {
            Text("Are you sure you want to move \(state.deletionMarkedCount) image(s) to Trash? This action cannot be undone.")
        }
        .alert("Unsaved Changes", isPresented: $state.showingUnsavedChangesWarning) {
            Button("Cancel", role: .cancel) { }
            Button("Clear Without Saving", role: .destructive) {
                state.clearAllImages()
            }
            Button("Save and Clear") {
                state.applyEditedMetadata()
                Task {
                    await state.saveMetadata()
                    state.clearAllImages()
                }
            }
        } message: {
            Text("You have unsaved metadata changes. Save before removing images from the list?")
        }
        .sheet(isPresented: $state.showingPhotosAlbumPicker) {
            PhotosAlbumPicker(state: state)
        }
        .sheet(isPresented: $state.showingExportNaming) {
            ExportNamingView(
                options: $state.exportNamingOptions,
                isPresented: $state.showingExportNaming,
                imageCount: state.selectedItems.count,
                onContinue: {
                    state.showFolderPickerForExport()
                }
            )
        }
        .onChange(of: state.showingTerms) { _, show in
            if show {
                openWindow(id: "terms-window")
            }
        }
    }
    
    private func setupKeyMonitor() {
        // Monitor for 'z' key press globally when window has focus
        // Don't interfere with arrow keys - let them pass through to the List
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only handle 'z' key (not command+z or other modifiers)
            // Let arrow keys pass through so they can be handled by the List
            let characters = event.charactersIgnoringModifiers ?? ""
            if characters.lowercased() == "z" && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                // Check if we have a selection
                if state.hasSelection {
                    state.toggleDeletionMark()
                    return nil // Consume the event
                }
            }
            // Pass through arrow keys and other events
            return event
        }
    }
    
}

/// Button to open the image preview window
struct PreviewWindowButton: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    
    var body: some View {
        Button {
            openWindow(id: "image-preview")
        } label: {
            Label("Preview", systemImage: "photo")
        }
        .help("Open image preview window")
        .disabled(!state.hasSelection)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(AppState())
    }
}
