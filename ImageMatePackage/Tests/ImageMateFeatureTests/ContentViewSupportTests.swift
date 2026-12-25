import AppKit
import Foundation
import Testing
@testable import ImageMateFeature

@Suite("Content View Support Tests")
struct ContentViewSupportTests {
    @Test("Export format follows the chosen file extension", arguments: [
        ("heic", "heic"), ("HEIF", "heic"), ("jpg", "jpeg"), ("jpeg", "jpeg"),
        ("png", "png"), ("tif", "tiff"), ("tiff", "tiff"), ("gif", "gif"),
        ("webp", "webp"), ("bmp", "bmp"), ("unknown", "heic")
    ])
    func exportFormatFromExtension(ext: String, expected: String) {
        #expect(ExportFormat(fileExtension: ext).rawValue == expected)
    }

    @Test("Image files are matched by extension, case-insensitively")
    func imageFileMatching() {
        #expect(ImageFileScanner.isImageFile(URL(fileURLWithPath: "/a/photo.JPG")))
        #expect(!ImageFileScanner.isImageFile(URL(fileURLWithPath: "/a/notes.txt")))
    }

    @Test("Zoom modes scale relative to the fitted image")
    func zoomModeScale() {
        let image = CGSize(width: 2000, height: 1000)
        let viewport = CGSize(width: 1000, height: 1000)
        #expect(ZoomGeometry.scale(for: .fitToWindow, imageSize: image, viewportSize: viewport) == 1)
        #expect(ZoomGeometry.scale(for: .fillWindow, imageSize: image, viewportSize: viewport) == 2)
        #expect(ZoomGeometry.scale(for: .actualSize, imageSize: image, viewportSize: viewport) == 2)
        #expect(ZoomGeometry.scale(for: .actualSize, imageSize: nil, viewportSize: viewport) == 1)
        #expect(ZoomGeometry.percentageText(scale: 1, imageSize: image, viewportSize: viewport) == "50%")
    }

    @Test("Window frame fits large images on screen and keeps a minimum size")
    func windowFrame() {
        let screen = NSRect(x: 0, y: 0, width: 1000, height: 1000)
        let large = WindowSizing.frame(fitting: CGSize(width: 4000, height: 2000), in: screen, thumbnailHeight: 120)
        #expect(large.width == 900)
        #expect(large.height == 650)
        #expect(large.midX == screen.midX)

        let small = WindowSizing.frame(fitting: CGSize(width: 100, height: 100), in: screen, thumbnailHeight: 0)
        #expect(small.size == CGSize(width: 600, height: 400))
    }
}
