import SwiftUI
import AppKit

/// A toolbar share button using NSSharingServicePicker anchored to its view.
struct ShareButton: View {
    let items: [URL]
    @State private var buttonFrame: CGRect = .zero

    var body: some View {
        Button {
            shareItems()
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .help("Share")
        .disabled(items.isEmpty)
        .background(GeometryReader { geometry in
            Color.clear
                .preference(key: FramePreferenceKey.self, value: geometry.frame(in: .global))
        })
        .onPreferenceChange(FramePreferenceKey.self) { frame in
            buttonFrame = frame
        }
    }
    
    private func shareItems() {
        guard !items.isEmpty else { return }
        let picker = NSSharingServicePicker(items: items)
        
        // Find the main window
        guard let window = NSApplication.shared.windows.first(where: { $0.isKeyWindow || $0.isMainWindow }),
              let contentView = window.contentView else {
            return
        }
        
        // Convert button frame to window coordinates
        let windowFrame = window.frame
        let buttonRect = NSRect(
            x: buttonFrame.origin.x - windowFrame.origin.x,
            y: windowFrame.height - buttonFrame.origin.y - buttonFrame.height,
            width: buttonFrame.width,
            height: buttonFrame.height
        )
        
        picker.show(relativeTo: buttonRect, of: contentView, preferredEdge: .minY)
    }
}

private struct FramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}
