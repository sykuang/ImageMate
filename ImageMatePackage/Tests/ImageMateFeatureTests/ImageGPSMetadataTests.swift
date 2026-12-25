import Foundation
import Testing
@testable import ImageMateFeature

@Suite("Image GPS Metadata Tests")
struct ImageGPSMetadataTests {
    @Test("Groups images sharing a coordinate")
    func groupsSharedCoordinates() {
        let coordinate = ImageGPSCoordinate(latitude: 1, longitude: 2)
        let urls = [URL(fileURLWithPath: "/a.jpg"), URL(fileURLWithPath: "/b.jpg")]
        let locations = ImageGPSMetadata.locations(
            from: urls.map { (coordinate: coordinate, url: $0) }
        )

        #expect(locations == [ImageMapLocation(coordinate: coordinate, imageUrls: urls)])
    }
}
