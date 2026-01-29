import Foundation
import CoreLocation
import MapKit

/// Geocoding and local search for setting image GPS metadata.
@MainActor
final class LocationSearchService: NSObject, ObservableObject {
    @Published var query: String = ""
    @Published var results: [MKMapItem] = []
    @Published var isSearching = false
    @Published var errorMessage: String?
    @Published var locationName: String?

    private var searchTask: Task<Void, Never>?
    // Use nonisolated(unsafe) because MKLocalSearchCompleter delegate callbacks come from arbitrary threads
    private nonisolated(unsafe) let searchCompleter = MKLocalSearchCompleter()
    private var completionContinuation: CheckedContinuation<[MKLocalSearchCompletion], Never>?
    private let geocoder = CLGeocoder()

    override init() {
        super.init()
        searchCompleter.resultTypes = [.address, .pointOfInterest]
        searchCompleter.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194),
            span: MKCoordinateSpan(latitudeDelta: 50, longitudeDelta: 50)
        )
        searchCompleter.delegate = self
    }

    /// Search for a location by address/place name and return the first result's coordinate.
    func searchAndSelectFirst() async -> CLLocationCoordinate2D? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            errorMessage = "Enter a location to search."
            return nil
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        request.resultTypes = [.pointOfInterest, .address]

        do {
            let search = MKLocalSearch(request: request)
            let response = try await search.start()
            guard let item = response.mapItems.first else {
                errorMessage = "No location found for \"\(q)\"."
                return nil
            }
            results = response.mapItems
            return item.placemark.coordinate
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Run search and store results (for UI list).
    func search() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            results = []
            return
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        // First, use the completer to get multiple matching places
        let completions = await fetchCompletions(for: q)
        if !completions.isEmpty {
            let limited = Array(completions.prefix(10))
            var items: [MKMapItem] = []
            var seen = Set<String>()

            await withTaskGroup(of: MKMapItem?.self) { group in
                for completion in limited {
                    group.addTask {
                        let request = MKLocalSearch.Request(completion: completion)
                        request.resultTypes = [.pointOfInterest, .address]
                        do {
                            let response = try await MKLocalSearch(request: request).start()
                            return response.mapItems.first
                        } catch {
                            return nil
                        }
                    }
                }

                for await item in group {
                    guard let item else { continue }
                    let coord = item.placemark.coordinate
                    let key = "\(item.name ?? "Unnamed")|\(coord.latitude),\(coord.longitude)"
                    if !seen.contains(key) {
                        seen.insert(key)
                        items.append(item)
                    }
                }
            }

            self.results = items
            if items.isEmpty {
                self.errorMessage = "No locations found for \"\(q)\"."
            }
            return
        }

        // Fallback to direct search if completer returns nothing
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        request.resultTypes = [.pointOfInterest, .address]

        do {
            let response = try await MKLocalSearch(request: request).start()
            let allResults = Array(response.mapItems)
            self.results = allResults
            if allResults.isEmpty {
                self.errorMessage = "No locations found for \"\(q)\"."
            }
        } catch {
            self.errorMessage = error.localizedDescription
            self.results = []
            print("Location search error: \(error.localizedDescription)")
        }
    }

    func clearResults() {
        results = []
        errorMessage = nil
    }

    func selectResult(_ item: MKMapItem) -> CLLocationCoordinate2D {
        item.placemark.coordinate
    }

    /// Reverse geocode a coordinate to get a human-readable location name
    func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            if let placemark = placemarks.first {
                return formatPlacemark(placemark)
            }
        } catch {
            print("Reverse geocoding error: \(error.localizedDescription)")
        }
        return nil
    }

    /// Format a placemark into a readable location string
    private func formatPlacemark(_ placemark: CLPlacemark) -> String {
        var components: [String] = []

        if let name = placemark.name, !name.isEmpty {
            // Check if name is not just the street address
            if name != placemark.thoroughfare {
                components.append(name)
            }
        }

        if let locality = placemark.locality {
            if !components.contains(locality) {
                components.append(locality)
            }
        }

        if let adminArea = placemark.administrativeArea {
            if !components.contains(adminArea) {
                components.append(adminArea)
            }
        }

        if let country = placemark.country {
            if !components.contains(country) {
                components.append(country)
            }
        }

        return components.joined(separator: ", ")
    }

    /// Update location name from coordinate
    func updateLocationName(for coordinate: CLLocationCoordinate2D?) async {
        guard let coordinate = coordinate else {
            locationName = nil
            return
        }
        locationName = await reverseGeocode(coordinate)
    }

    // MARK: - Private helpers for delegate

    fileprivate func handleCompleterResults(_ results: [MKLocalSearchCompletion]) {
        completionContinuation?.resume(returning: results)
        completionContinuation = nil
    }

    fileprivate func handleCompleterError() {
        completionContinuation?.resume(returning: [])
        completionContinuation = nil
    }

    private func fetchCompletions(for query: String) async -> [MKLocalSearchCompletion] {
        if let existing = completionContinuation {
            existing.resume(returning: [])
            completionContinuation = nil
        }
        return await withCheckedContinuation { continuation in
            completionContinuation = continuation
            searchCompleter.queryFragment = query
        }
    }
}

// MARK: - MKLocalSearchCompleterDelegate (nonisolated to avoid actor isolation issues)

extension LocationSearchService: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in
            self.handleCompleterResults(results)
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.handleCompleterError()
        }
    }
}
