# MyMeta

A modern macOS app to **review and set metadata** on images: keywords, creation date, and GPS location. View locations on Apple Maps, search for a new location to overwrite or set GPS, and edit metadata for a single image or batch-apply to multiple selections.

## Features

- **Metadata view & edit**: Keywords (IPTC), creation date (EXIF/TIFF), and GPS location
- **Apple Map**: Shows image location; search for a place and set/overwrite GPS
- **Location search**: Search for a location, pick a result, then “Use this location” to set or overwrite GPS for the current selection
- **Single & batch editing**: Select one image for per-image edits, or multiple images to set shared metadata (keywords, date, location) on all
- **Supported formats**: JPEG, PNG, HEIC, TIFF

## Requirements

- macOS 14.0+
- Xcode 15+ (for building)

## Build & Run

1. Open `MyMeta.xcodeproj` in Xcode.
2. Choose the **MyMeta** scheme and **My Mac** as destination.
3. Press **⌘R** to build and run.

Or from the terminal:

```bash
cd /path/to/MyMeta
xcodebuild -scheme MyMeta -configuration Debug -destination 'platform=macOS' -derivedDataPath ./DerivedData build
open ./DerivedData/Build/Products/Debug/MyMeta.app
```

## Usage

1. **Add images**: Click “Add images” (or **File → Add images**), then choose image files or a folder. Images are listed in the sidebar.
2. **Select images**: Click to toggle selection; double-click to select only that image. Use “Select all” / “Clear” in the toolbar.
3. **Edit metadata**: In the detail panel, edit **Keywords** (add/remove), **Creation date**, and **Location**. Use the map search to find a place and **Use this location** to set or overwrite GPS.
4. **Save**: Click “Save metadata” to write changes to the selected image(s) on disk.

## Project Structure

```
MyMeta/
├── MyMeta.xcodeproj
├── MyMeta/
│   ├── MyMetaApp.swift       # App entry
│   ├── ContentView.swift     # Main NavigationSplitView
│   ├── ImageListView.swift   # Sidebar image list
│   ├── MetadataDetailView.swift # Metadata form + map section
│   ├── MapLocationView.swift # Map + location search
│   ├── AppState.swift        # App state & selection
│   ├── ImageItem.swift       # Image + metadata model
│   ├── ImageMetadata.swift   # Metadata model
│   ├── MetadataService.swift # ImageIO read/write
│   ├── LocationSearchService.swift # MKLocalSearch
│   └── Assets.xcassets
└── README.md
```

## License

Use and modify as you like.
