import Foundation
import MapKit
import CoreLocation

/// Turns an address printed on a receipt into a map coordinate.
/// Returns nil when the address can't be found.
public protocol AddressGeocoding: Sendable {
    func coordinate(for address: String) async throws -> CLLocationCoordinate2D?
}

/// Geocodes with MapKit. The address comes from the receipt, never from the
/// device, so no location permission is involved.
public struct MapKitGeocoder: AddressGeocoding {
    public init() {}

    public func coordinate(for address: String) async throws -> CLLocationCoordinate2D? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let request = MKGeocodingRequest(addressString: trimmed) else {
            return nil
        }
        let items = try await request.mapItems
        return items.first?.location.coordinate
    }
}
