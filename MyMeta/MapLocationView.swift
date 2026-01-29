import SwiftUI
import MapKit
import CoreLocation

/// Map view showing image GPS location with optional search and set-location.
struct MapLocationView: View {
    @Binding var coordinate: CLLocationCoordinate2D?
    @ObservedObject var searchService: LocationSearchService
    var onSetLocation: (CLLocationCoordinate2D) -> Void

    @State private var position: MapCameraPosition = .automatic
    @State private var selectedResult: MKMapItem?
    @State private var searchText = ""

    private let defaultCoordinate = CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)
    private let span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    
    // Helper to make coordinate comparable for onChange
    private var coordinateKey: String {
        guard let c = coordinate else { return "" }
        return "\(c.latitude),\(c.longitude)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search for location…", text: $searchText)
                    .textFieldStyle(.plain)
                    .onSubmit { runSearch() }
                Button("Search", action: runSearch)
                    .buttonStyle(.borderedProminent)
                    .disabled(searchService.isSearching || searchText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.top, 0)
            .padding(.bottom, 8)

            if searchService.isSearching {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Searching...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
            } else if let err = searchService.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
            } else if !searchService.results.isEmpty {
                Text("Found \(searchService.results.count) result\(searchService.results.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

            if coordinate == nil && selectedResult == nil && searchService.results.isEmpty {
                // Show "No Location" when there's no location data and no search results
                VStack(spacing: 12) {
                    Image(systemName: "mappin.slash")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("No Location")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("Search for a location to add GPS data to this image")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 300)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
            } else {
                ZStack(alignment: .bottom) {
                    MapReader { proxy in
                        Map(position: $position) {
                            if let c = coordinate {
                                Annotation("Location", coordinate: c) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.title)
                                        .foregroundStyle(.red)
                                }
                            }
                            if let item = selectedResult {
                                Annotation(item.name ?? "Result", coordinate: item.placemark.coordinate) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                        .mapStyle(.standard(elevation: .realistic))
                        .mapControls {
                            MapCompass()
                            MapScaleView()
                        }
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.2)
                                .sequenced(before: DragGesture(minimumDistance: 0))
                                .onEnded { value in
                                    guard case .second(true, let drag?) = value else { return }
                                    guard let newCoord = proxy.convert(drag.location, from: .local) else { return }
                                    coordinate = newCoord
                                    onSetLocation(newCoord)
                                }
                        )
                    }

                    if !searchService.results.isEmpty {
                        searchResultsOverlay
                    }
                }
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: coordinateKey) { _, newKey in
            if let c = coordinate {
                position = .region(MKCoordinateRegion(center: c, span: span))
            }
        }
        .onAppear {
            if let c = coordinate {
                position = .region(MKCoordinateRegion(center: c, span: span))
            } else {
                position = .region(MKCoordinateRegion(center: defaultCoordinate, span: MKCoordinateSpan(latitudeDelta: 10, longitudeDelta: 10)))
            }
        }
    }

    private var searchResultsOverlay: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Search results")
                        .font(.headline)
                    if !searchService.results.isEmpty {
                        Text("(\(searchService.results.count))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Clear") {
                        searchService.clearResults()
                        searchText = ""
                    }
                    .buttonStyle(.borderless)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        // Show count of results
                        if !searchService.results.isEmpty {
                            Text("\(searchService.results.count) result\(searchService.results.count == 1 ? "" : "s") found")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 4)
                        }
                        
                        ForEach(Array(searchService.results.enumerated()), id: \.offset) { index, item in
                            ResultRowView(
                                index: index,
                                item: item,
                                isSelected: isResultSelected(item),
                                onSelect: {
                                    selectedResult = item
                                    let c = item.placemark.coordinate
                                    position = .region(MKCoordinateRegion(center: c, span: span))
                                },
                                formattedAddress: formattedAddress(for: item.placemark)
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 500)

                if selectedResult != nil {
                    Button("Use this location") {
                        guard let item = selectedResult else { return }
                        let c = item.placemark.coordinate
                        coordinate = c
                        onSetLocation(c)
                        searchService.clearResults()
                        searchText = ""
                        selectedResult = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(16)
        }
    }

    private func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searchService.query = q
        selectedResult = nil // Clear previous selection
        Task {
            await searchService.search()
        }
    }
    
    private func isResultSelected(_ item: MKMapItem) -> Bool {
        guard let selected = selectedResult else { return false }
        return selected.placemark.coordinate.latitude == item.placemark.coordinate.latitude &&
               selected.placemark.coordinate.longitude == item.placemark.coordinate.longitude
    }
    
    private func formattedAddress(for placemark: MKPlacemark) -> String? {
        var components: [String] = []
        
        if let thoroughfare = placemark.thoroughfare {
            components.append(thoroughfare)
        }
        if let subThoroughfare = placemark.subThoroughfare {
            components.insert(subThoroughfare, at: 0)
        }
        if let locality = placemark.locality {
            components.append(locality)
        }
        if let administrativeArea = placemark.administrativeArea {
            components.append(administrativeArea)
        }
        if let postalCode = placemark.postalCode {
            components.append(postalCode)
        }
        if let country = placemark.country {
            components.append(country)
        }
        
        return components.isEmpty ? nil : components.joined(separator: ", ")
    }
}

// Separate view to avoid type-checking issues
private struct ResultRowView: View {
    let index: Int
    let item: MKMapItem
    let isSelected: Bool
    let onSelect: () -> Void
    let formattedAddress: String?
    
    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                // Result number
                Text("\(index + 1)")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.secondary.opacity(0.2), in: Circle())
                
                Image(systemName: "mappin.circle.fill")
                    .foregroundStyle(.blue)
                    .font(.title3)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name ?? "Unnamed")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(2)
                    
                    // Show full address if available
                    if let address = formattedAddress {
                        Text(address)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else if let sub = item.placemark.title, sub != item.name {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                
                Spacer()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.2) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isSelected ? Color.accentColor : Color.clear,
                        lineWidth: 2
                    )
            )
        }
        .buttonStyle(.plain)
    }
}
