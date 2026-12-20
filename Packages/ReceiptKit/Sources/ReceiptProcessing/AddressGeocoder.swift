import CoreLocation

/// Turns an address printed on a receipt into a map coordinate.
/// Returns nil when the address can't be found.
public protocol AddressGeocoding: Sendable {
    func coordinate(for address: String) async throws -> CLLocationCoordinate2D?
}
