import Foundation
import Vision
import AppKit
import ImageIO

/// Uses Apple Vision framework to analyze images and suggest tags/keywords.
@MainActor
final class VisionTagService: ObservableObject {
    @Published var isAnalyzing = false
    @Published var suggestedTags: [String] = []
    @Published var errorMessage: String?
    
    private var collectedTags: Set<String> = []

    /// Analyze an image and suggest tags based on content.
    func suggestTags(for url: URL) async {
        isAnalyzing = true
        errorMessage = nil
        suggestedTags = []
        defer { isAnalyzing = false }

        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            errorMessage = "Could not load image"
            return
        }

        collectedTags.removeAll()

        // Use Vision to classify the image
        let classificationRequest = VNClassifyImageRequest { [weak self] (request: VNRequest, error: Error?) in
            guard let self = self else { return }
            if let error = error {
                Task { @MainActor in
                    self.errorMessage = error.localizedDescription
                }
                return
            }
            guard let observations = request.results as? [VNClassificationObservation] else { return }
            
            // Get top classifications with confidence > 0.3
            let topObservations = observations.prefix(10).filter { $0.confidence > 0.3 }
            for observation in topObservations {
                // Format: "category, item" -> extract meaningful parts
                let identifier = observation.identifier
                let parts = identifier.split(separator: ",")
                if let firstPart = parts.first {
                    let tag = String(firstPart).trimmingCharacters(in: .whitespaces)
                    if !tag.isEmpty && tag.count > 2 {
                        self.collectedTags.insert(tag.capitalized)
                    }
                }
                // Also add the full identifier if it's short enough
                if identifier.count < 30 && !identifier.contains(",") {
                    self.collectedTags.insert(identifier.capitalized)
                }
            }
        }

        // Detect text in the image
        let textRequest = VNRecognizeTextRequest { [weak self] (request: VNRequest, error: Error?) in
            guard let self = self else { return }
            if error != nil {
                return
            }
            guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
            for observation in observations {
                guard let topCandidate = observation.topCandidates(1).first else { continue }
                let text = topCandidate.string.trimmingCharacters(in: .whitespaces)
                // Add short text snippets as tags
                if text.count > 2 && text.count < 20 && !text.contains(" ") {
                    self.collectedTags.insert(text)
                }
            }
        }
        textRequest.recognitionLevel = .accurate

        // Perform all requests
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([classificationRequest, textRequest])
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        // Convert to sorted array
        suggestedTags = Array(collectedTags).sorted()
    }

    func clearSuggestions() {
        suggestedTags = []
        errorMessage = nil
    }
}
