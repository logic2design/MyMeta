import SwiftUI
import AppKit

struct TermsView: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    
    init(state: AppState) {
        self.state = state
    }
    
    var body: some View {
        VStack(spacing: 20) {
            // Title
            Text("Terms and Disclaimer")
                .font(.largeTitle)
                .fontWeight(.bold)
                .padding(.top, 30)
            
            // Disclaimer content
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Disclaimer")
                        .font(.title2)
                        .fontWeight(.semibold)
                    
                    Text("""
                    MyMeta is a metadata editing application for images. By using this application, you acknowledge and agree to the following:
                    
                    • This application modifies image metadata including EXIF, IPTC, and GPS data
                    • Always backup your images before making changes
                    • The developers are not responsible for any data loss or corruption
                    • Use this application at your own risk
                    • This application may access your photo library with your permission
                    • Location data and other metadata changes are permanent once saved
                    """)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    
                    // Only show acceptance date when opened from Help menu
                    if state.showingTermsFromHelp, let acceptanceDate = state.termsAcceptanceDate {
                        Divider()
                            .padding(.vertical, 8)
                        
                        HStack {
                            Text("Terms accepted on:")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(formatDate(acceptanceDate))
                                .font(.subheadline)
                                .fontWeight(.medium)
                        }
                    }
                }
                .padding(24)
            }
            .frame(maxHeight: 400)
            
            // Buttons
            HStack(spacing: 16) {
                if state.termsAcceptanceDate == nil {
                    Button("Decline") {
                        NSApplication.shared.terminate(nil)
                    }
                    .keyboardShortcut(.cancelAction)
                }
                
                Spacer()
                
                if state.termsAcceptanceDate == nil {
                    Button("Accept") {
                        state.acceptTerms()
                        state.showingTerms = false
                        state.showingTermsFromHelp = false
                        // Close the terms window
                        closeTermsWindow()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Close") {
                        state.showingTerms = false
                        state.showingTermsFromHelp = false
                        closeTermsWindow()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
        }
        .frame(width: 600, height: 550)
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    
    private func closeTermsWindow() {
        // Try using dismissWindow (SwiftUI way)
        dismissWindow(id: "terms-window")
        
        // Also try AppKit way - find window by title
        DispatchQueue.main.async {
            let windows = NSApplication.shared.windows
            for window in windows {
                // Check by window title (most reliable)
                if window.title == "Terms and Disclaimer" {
                    window.performClose(nil)
                    return
                }
            }
            
            // Fallback: try by identifier
            for window in windows {
                if let identifier = window.identifier?.rawValue,
                   identifier.contains("terms") {
                    window.performClose(nil)
                    return
                }
            }
            
            // Last resort: close key window if it's the terms window
            if let keyWindow = NSApplication.shared.keyWindow,
               keyWindow.title == "Terms and Disclaimer" {
                keyWindow.performClose(nil)
            }
        }
    }
}
