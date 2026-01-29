import SwiftUI

@main
struct MyMetaApp: App {
    @StateObject private var appState = AppState()
    
    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                if appState.termsAcceptanceDate != nil {
                    // Show main UI only if terms are accepted
                    ContentView()
                        .environmentObject(appState)
                        .frame(minWidth: 900, minHeight: 600)
                } else {
                    // Show placeholder until terms are accepted
                    PlaceholderView(appState: appState)
                        .frame(minWidth: 900, minHeight: 600)
                }
            }
            .onChange(of: appState.termsAcceptanceDate) { _, newDate in
                // When terms are accepted, the view will update to show ContentView
                // When terms are cleared, the placeholder view will handle opening terms window
            }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1200, height: 800)
        .defaultPosition(.center)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button("Open Images...") {
                    NotificationCenter.default.post(name: NSNotification.Name("OpenImages"), object: nil)
                }
                .keyboardShortcut("o", modifiers: .command)
                Button("Select Images by Folder...") {
                    NotificationCenter.default.post(name: NSNotification.Name("SelectByFolder"), object: nil)
                }
            }
            CommandGroup(replacing: .sidebar) {
                Button("Hide") {
                    NSApp.keyWindow?.firstResponder?.tryToPerform(#selector(NSSplitViewController.toggleSidebar(_:)), with: nil)
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
            CommandGroup(after: .help) {
                Button("Terms and Disclaimer...") {
                    appState.showingTermsFromHelp = true
                    appState.showingTerms = true
                }
                Divider()
                Button("Clear Terms Acceptance (Testing)") {
                    appState.clearTermsAcceptance()
                }
            }
        }
        
        // Terms/Disclaimer window
        WindowGroup("Terms and Disclaimer", id: "terms-window") {
            TermsView(state: appState)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 600, height: 550)
        .commandsRemoved()
        
        // Separate window for image preview (opens only when explicitly requested via Preview button)
        WindowGroup("Image Preview", id: "image-preview") {
            ImagePreviewWindowView()
                .environmentObject(appState)
                .frame(minWidth: 800, minHeight: 600)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1000, height: 800)
        .commandsRemoved()
    }
}

struct PlaceholderView: View {
    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow
    
    var body: some View {
        VStack {
            Text("Please accept the terms to continue")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            // Show terms window automatically on first appearance
            if appState.termsAcceptanceDate == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    appState.showingTermsFromHelp = false
                    appState.showingTerms = true
                    openWindow(id: "terms-window")
                }
            }
        }
        .onChange(of: appState.showingTerms) { _, show in
            if show {
                // Open terms window when showingTerms becomes true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    openWindow(id: "terms-window")
                }
            }
        }
        .onChange(of: appState.termsAcceptanceDate) { _, newDate in
            // When terms are cleared (newDate becomes nil), open terms window
            if newDate == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    appState.showingTermsFromHelp = false
                    appState.showingTerms = true
                }
            }
        }
    }
}
