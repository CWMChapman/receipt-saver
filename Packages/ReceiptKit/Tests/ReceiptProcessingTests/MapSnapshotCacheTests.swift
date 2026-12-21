import CoreGraphics
import CoreLocation
import Testing
@testable import ReceiptProcessing

@Suite struct MapSnapshotCacheTests {
    private let size = CGSize(width: 300, height: 160)

    @Test func cacheKeyStable() {
        let c = CLLocationCoordinate2D(latitude: 37.33182, longitude: -122.03118)
        let a = MapSnapshotCache.cacheFileName(for: c, size: size, scale: 2, dark: false)
        let b = MapSnapshotCache.cacheFileName(for: c, size: size, scale: 2, dark: false)
        let dark = MapSnapshotCache.cacheFileName(for: c, size: size, scale: 2, dark: true)
        #expect(a == b)
        #expect(a != dark)
        #expect(a.hasSuffix(".png"))
        #expect(!a.contains(" "))
        #expect(!a.contains("/"))
    }

    @Test func coordinatesPastFifthDecimalShareName() {
        let c1 = CLLocationCoordinate2D(latitude: 37.331820, longitude: -122.031180)
        let c2 = CLLocationCoordinate2D(latitude: 37.3318204, longitude: -122.0311796)
        let far = CLLocationCoordinate2D(latitude: 37.33183, longitude: -122.03118)
        let n1 = MapSnapshotCache.cacheFileName(for: c1, size: size, scale: 2, dark: false)
        #expect(n1 == MapSnapshotCache.cacheFileName(for: c2, size: size, scale: 2, dark: false))
        #expect(n1 != MapSnapshotCache.cacheFileName(for: far, size: size, scale: 2, dark: false))
    }
}
