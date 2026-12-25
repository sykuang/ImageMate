import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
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

    @Test("Reads signed coordinates from GPS metadata")
    func readsSignedCoordinates() throws {
        let url = try makeGeotaggedJPEG(latitude: 33.5, latitudeRef: "S", longitude: 70.25, longitudeRef: "W")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(ImageGPSMetadata.locations(in: [url]) == [
            ImageMapLocation(coordinate: ImageGPSCoordinate(latitude: -33.5, longitude: -70.25), imageUrls: [url])
        ])
    }

    @Test("Cancelled scan returns no locations")
    func cancelledScanReturnsNothing() async throws {
        let url = try makeGeotaggedJPEG(latitude: 1, latitudeRef: "N", longitude: 2, longitudeRef: "E")
        defer { try? FileManager.default.removeItem(at: url) }

        let scan = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return ImageGPSMetadata.locations(in: [url])
        }
        #expect(await scan.value.isEmpty)
    }

    private func makeGeotaggedJPEG(
        latitude: Double,
        latitudeRef: String,
        longitude: Double,
        longitudeRef: String
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        let context = try #require(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: latitude,
                kCGImagePropertyGPSLatitudeRef: latitudeRef,
                kCGImagePropertyGPSLongitude: longitude,
                kCGImagePropertyGPSLongitudeRef: longitudeRef
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}
