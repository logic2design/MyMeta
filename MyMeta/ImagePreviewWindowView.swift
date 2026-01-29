import SwiftUI
import AppKit

/// Separate window view for displaying large image preview
struct ImagePreviewWindowView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismissWindow) private var dismissWindow
    
    var body: some View {
        Group {
            if let imageItem = state.singleSelection {
                ImagePreviewView(imageURL: imageItem.url)
            } else if let firstItem = state.selectedItems.first {
                ImagePreviewView(imageURL: firstItem.url)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "photo")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("No image selected")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("Select an image in the main window to view it here")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            // Open the preview window when an image is selected
            if state.hasSelection {
                // Window is already open
            }
        }
    }
}

/// Large image preview view that fills available space
struct ImagePreviewView: View {
    let imageURL: URL
    @State private var nsImage: NSImage?
    @State private var errorMessage: String?
    @State private var isLoading = true
    
    var body: some View {
        GeometryReader { geometry in
            Group {
                if let img = nsImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: geometry.size.width, maxHeight: geometry.size.height)
                        .clipped()
                } else if let error = errorMessage {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 48))
                            .foregroundStyle(.orange)
                        Text("Failed to load image")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Loading image...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .task {
            await loadImage()
        }
        .onChange(of: imageURL) { _, _ in
            nsImage = nil
            errorMessage = nil
            isLoading = true
            Task {
                await loadImage()
            }
        }
    }
    
    private func loadImage() async {
        isLoading = true
        errorMessage = nil
        
        // Check if file exists
        guard FileManager.default.fileExists(atPath: imageURL.path) else {
            await MainActor.run {
                errorMessage = "File not found: \(imageURL.lastPathComponent)"
                isLoading = false
            }
            return
        }
        
        // Load image asynchronously
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: true
        ]
        
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil) else {
            await MainActor.run {
                errorMessage = "Could not create image source"
                isLoading = false
            }
            return
        }
        
        guard CGImageSourceGetCount(source) > 0 else {
            await MainActor.run {
                errorMessage = "Image source is empty"
                isLoading = false
            }
            return
        }
        
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            await MainActor.run {
                errorMessage = "Could not create image from source"
                isLoading = false
            }
            return
        }
        
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        await MainActor.run {
            self.nsImage = image
            self.isLoading = false
        }
    }
}
