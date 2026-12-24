import Foundation
import MapKit
import CoreLocation

/// Turns an address printed on a receipt into a map coordinate.
/// Returns nil when the address can't be found.
public protocol AddressGeocoding: Sendable {
    func coordinate(for address: String) async throws -> CLLocationCoordinate2D?
    /// The coordinate, and the address as the map writes it if known.
    func place(for address: String) async throws -> GeocodedPlace?
}

public struct GeocodedPlace: Sendable {
    public var coordinate: CLLocationCoordinate2D
    public var address: String?
}

extension AddressGeocoding {
    public func place(for address: String) async throws -> GeocodedPlace? {
        try await coordinate(for: address).map { GeocodedPlace(coordinate: $0, address: nil) }
    }
}

/// Geocodes with MapKit. The address comes from the receipt, never from the
/// device, so no location permission is involved.
public struct MapKitGeocoder: AddressGeocoding {
    public init() {}

    public func coordinate(for address: String) async throws -> CLLocationCoordinate2D? {
        try await place(for: address)?.coordinate
    }

    public func place(for address: String) async throws -> GeocodedPlace? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let request = MKGeocodingRequest(addressString: trimmed) else {
            return nil
        }
        let items = try await request.mapItems
        return items.first.map {
            GeocodedPlace(coordinate: $0.location.coordinate, address: $0.address?.fullAddress)
        }
    }
}
