import SwiftUI
import UniformTypeIdentifiers

/// Export format options
enum ExportFormat: String, CaseIterable {
    case original = "Keep Original"
    case jpg = "JPEG"
    case png = "PNG"
    case heic = "HEIC"
    
    var fileExtension: String {
        switch self {
        case .original: return ""
        case .jpg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        }
    }
    
    var utType: UTType? {
        switch self {
        case .original: return nil
        case .jpg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        }
    }
}

/// Naming convention options for exported images
struct ExportNamingOptions {
    var keepCurrentName: Bool = false
    var customNamePrefix: String = ""
    var useFolderName: Bool = false
    var useCaptureDate: Bool = false
    var useCurrentDate: Bool = false
    var useCustomDate: Bool = false
    var customDate: Date = Date()
    var datePosition: DatePosition = .prepend  // prepend or append
    var appendKeywords: Bool = false
    var appendTags: Bool = false
    var exportFormat: ExportFormat = .original
    
    enum DatePosition {
        case prepend  // Date comes first
        case append   // Date comes last
    }
    
    /// Generate filename for an image based on these options
    func generateFilename(for item: ImageItem, folderName: String, dateFormatter: DateFormatter, index: Int, totalForName: Int) -> String {
        var parts: [String] = []
        var datePart: String? = nil
        
        // Get date part (can be used with or without a base name)
        if useCustomDate {
            datePart = dateFormatter.string(from: customDate)
        } else if useCurrentDate {
            datePart = dateFormatter.string(from: Date())
        } else if useCaptureDate, let date = item.metadata.creationDate {
            datePart = dateFormatter.string(from: date)
        }
        
        // Determine base name (optional - can be empty)
        var baseName: String = ""
        if keepCurrentName {
            baseName = item.url.deletingPathExtension().lastPathComponent
        } else if useFolderName {
            baseName = folderName
        } else if !customNamePrefix.isEmpty {
            baseName = customNamePrefix
        }
        
        // Build parts based on date position
        if datePosition == .prepend {
            // Date comes first
            if let date = datePart {
                parts.append(date)
            }
            // Base name (if specified)
            if !baseName.isEmpty {
                parts.append(baseName)
            }
        } else {
            // Base name comes first (if specified)
            if !baseName.isEmpty {
                parts.append(baseName)
            }
        }
        
        // Keywords
        if appendKeywords && !item.metadata.keywords.isEmpty {
            let keywords = item.metadata.keywords.joined(separator: "_")
            parts.append(keywords)
        }
        
        // Tags
        if appendTags && !item.metadata.finderTags.isEmpty {
            let tags = item.metadata.finderTags.joined(separator: "_")
            parts.append(tags)
        }
        
        // Date comes last if append position
        if datePosition == .append, let date = datePart {
            parts.append(date)
        }
        
        // Numbering always comes last (if multiple images share the same name)
        if totalForName > 1 {
            parts.append(String(format: "%03d", index))
        }
        
        // If no parts, use original filename (without extension)
        if parts.isEmpty {
            return item.url.deletingPathExtension().lastPathComponent
        }
        
        return parts.joined(separator: "_")
    }
}

/// Sheet view for selecting export naming convention
struct ExportNamingView: View {
    @Binding var options: ExportNamingOptions
    @Binding var isPresented: Bool
    let imageCount: Int
    var onContinue: () -> Void = {}
    
    @State private var dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        return f
    }()
    
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
                .frame(height: 20)
            
            Text("Export Naming Convention")
                .font(.headline)
                .padding(.top, 10)
            
            Text("Exporting \(imageCount) image(s)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            
            ScrollView {
                Form {
                    Section("Name Options") {
                        Toggle("Keep Current Name", isOn: $options.keepCurrentName)
                            .onChange(of: options.keepCurrentName) { _, newValue in
                                if newValue {
                                    // Clear other name options when keeping current name
                                    options.useFolderName = false
                                    options.customNamePrefix = ""
                                }
                            }
                        
                        Toggle("Use Folder Name", isOn: $options.useFolderName)
                            .onChange(of: options.useFolderName) { _, newValue in
                                if newValue {
                                    options.keepCurrentName = false
                                    options.customNamePrefix = ""
                                }
                            }
                        
                        Toggle("Custom Name", isOn: Binding(
                            get: { !options.customNamePrefix.isEmpty },
                            set: { isOn in
                                if isOn {
                                    options.keepCurrentName = false
                                    options.useFolderName = false
                                    if options.customNamePrefix.isEmpty {
                                        options.customNamePrefix = "Custom"
                                    }
                                } else {
                                    options.customNamePrefix = ""
                                }
                            }
                        ))
                        
                        if !options.customNamePrefix.isEmpty {
                            TextField("", text: $options.customNamePrefix)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: options.customNamePrefix) { _, newValue in
                                    if !newValue.isEmpty {
                                        options.keepCurrentName = false
                                        options.useFolderName = false
                                    }
                                }
                        }
                    }
                    
                    Section("Date Options") {
                        Toggle("Use Capture Date (yyyyMMdd)", isOn: $options.useCaptureDate)
                            .onChange(of: options.useCaptureDate) { _, newValue in
                                if newValue {
                                    options.useCurrentDate = false
                                    options.useCustomDate = false
                                }
                            }
                        
                        Toggle("Use Current Date (yyyyMMdd)", isOn: $options.useCurrentDate)
                            .onChange(of: options.useCurrentDate) { _, newValue in
                                if newValue {
                                    options.useCaptureDate = false
                                    options.useCustomDate = false
                                }
                            }
                        
                        Toggle("Use Custom Date", isOn: $options.useCustomDate)
                            .onChange(of: options.useCustomDate) { _, newValue in
                                if newValue {
                                    options.useCaptureDate = false
                                    options.useCurrentDate = false
                                }
                            }
                        
                        if options.useCustomDate {
                            DatePicker("Custom Date", selection: $options.customDate, displayedComponents: [.date])
                                .datePickerStyle(.compact)
                        }
                        
                        if options.useCaptureDate || options.useCurrentDate || options.useCustomDate {
                            Picker("Date Position", selection: $options.datePosition) {
                                Text("Prepend (Date First)").tag(ExportNamingOptions.DatePosition.prepend)
                                Text("Append (Date Last)").tag(ExportNamingOptions.DatePosition.append)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                    
                    Section("Append Options") {
                        Toggle("Keywords", isOn: $options.appendKeywords)
                        Toggle("Finder Tags", isOn: $options.appendTags)
                    }
                    
                    Section("Export Format") {
                        Picker("Format", selection: $options.exportFormat) {
                            ForEach(ExportFormat.allCases, id: \.self) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    
                    Section {
                        Text("Note: If multiple images share the same name, they will be numbered (001, 002, etc.)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 450)
            }
            .frame(height: 400)
            
            Divider()
            
            HStack {
                Button("Cancel") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                
                Spacer()
                
                Button("Select Folder") {
                    onContinue()
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .help("Accept naming options and choose export folder")
            }
            .padding()
            
            Spacer()
                .frame(height: 20)
        }
        .frame(width: 500, height: 580)
    }
}
