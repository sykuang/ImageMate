//
//  ContentViewSupport.swift
//  ImageMate
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog

enum ImageFileScanner {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "apng", "gif", "bmp", "tiff", "tif", "heic", "heif", "webp", "svg"
    ]

    static func isImageFile(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func imageFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var urls: [URL] = []
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
               values.isRegularFile == true,
               isImageFile(fileURL) {
                urls.append(fileURL)
            }
        }
        return urls
    }

    static func sortedByName(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

struct LibraryContents: Identifiable {
    let imageUrls: [URL]

    var id: [URL] { imageUrls }
}

enum ZoomGeometry {
    static func fitScale(imageSize: CGSize, viewportSize: CGSize) -> CGFloat? {
        guard imageSize.width > 0, imageSize.height > 0,
              viewportSize.width > 0, viewportSize.height > 0 else {
            return nil
        }
        return min(viewportSize.width / imageSize.width, viewportSize.height / imageSize.height)
    }

    static func percentageText(scale: CGFloat, imageSize: CGSize?, viewportSize: CGSize) -> String {
        guard let imageSize, let fit = fitScale(imageSize: imageSize, viewportSize: viewportSize) else {
            return String(format: "%.0f%%", scale * 100)
        }
        return String(format: "%.0f%%", fit * scale * 100)
    }

    /// `scale = 1.0` means the image is already fitted by `.aspectRatio(contentMode: .fit)`,
    /// so each mode returns a multiplier on top of that fit.
    static func scale(for mode: ZoomMode, imageSize: CGSize?, viewportSize: CGSize) -> CGFloat {
        guard let imageSize,
              let fit = fitScale(imageSize: imageSize, viewportSize: viewportSize),
              fit > 0 else {
            return 1.0
        }

        switch mode {
        case .fitToWindow:
            return 1.0
        case .fillWindow:
            let fill = max(viewportSize.width / imageSize.width, viewportSize.height / imageSize.height)
            return fill / fit
        case .actualSize:
            return 1.0 / fit
        }
    }
}

enum WindowSizing {
    static let toolbarHeight: CGFloat = 80
    static let minimumSize = CGSize(width: 600, height: 400)

    static func frame(fitting imageSize: CGSize, in visibleFrame: NSRect, thumbnailHeight: CGFloat) -> NSRect {
        let maxWidth = visibleFrame.width * 0.9
        let availableHeight = visibleFrame.height * 0.9 - thumbnailHeight - toolbarHeight

        var width = imageSize.width
        var height = imageSize.height
        if width > maxWidth || height > availableHeight {
            let ratio = min(maxWidth / width, availableHeight / height)
            width *= ratio
            height *= ratio
        }

        width = max(width, minimumSize.width)
        height = max(height + thumbnailHeight + toolbarHeight, minimumSize.height)

        return NSRect(
            x: visibleFrame.origin.x + (visibleFrame.width - width) / 2,
            y: visibleFrame.origin.y + (visibleFrame.height - height) / 2,
            width: width,
            height: height
        )
    }
}

extension ExportFormat {
    init(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "heif": self = .heic
        case "jpeg": self = .jpeg
        case "tif": self = .tiff
        case let ext:
            self = ExportFormat.allCases.first { $0.fileExtension == ext } ?? .heic
        }
    }
}

@MainActor
enum ImageExportPanel {
    static func chooseDestination(baseName: String) -> (url: URL, format: ExportFormat)? {
        let panel = NSSavePanel()
        panel.title = "Export Image"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "\(baseName).heic"
        panel.allowedContentTypes = ExportFormat.allCases.map(\.utType)

        let formatPicker = ExportFormatAccessoryView { selectedFormat in
            panel.allowedContentTypes = [selectedFormat.utType]
            panel.nameFieldStringValue = "\(baseName).\(selectedFormat.fileExtension)"
        }
        let hostingView = NSHostingView(rootView: formatPicker)
        hostingView.frame = NSRect(x: 0, y: 0, width: 250, height: 50)
        panel.accessoryView = hostingView

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return (url, ExportFormat(fileExtension: url.pathExtension))
    }
}

@MainActor
enum DirectoryAccessPrompt {
    static func requestAccess(to directory: URL) -> URL? {
        Logger.imageOperations.info("📂 Prompting user for access to: \(directory.path)")

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = directory
        panel.message = "ImageMate needs access to this folder to show thumbnails of nearby images."
        panel.prompt = "Grant Access"

        guard panel.runModal() == .OK, let grantedURL = panel.url else {
            Logger.imageOperations.info("User cancelled folder access prompt")
            return nil
        }
        _ = grantedURL.startAccessingSecurityScopedResource()
        BookmarkManager.shared.saveBookmark(for: grantedURL)
        return grantedURL
    }
}

enum DroppedFiles {
    private final class URLCollector: @unchecked Sendable {
        private var urls: [URL] = []
        private let lock = NSLock()

        func append(_ url: URL) {
            lock.lock()
            defer { lock.unlock() }
            urls.append(url)
        }

        func all() -> [URL] {
            lock.lock()
            defer { lock.unlock() }
            return urls
        }
    }

    static func collectURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let collector = URLCollector()
        let group = DispatchGroup()

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                defer { group.leave() }

                if let error {
                    Logger.imageOperations.error("❌ Drop error: \(error.localizedDescription)")
                    return
                }

                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    Logger.imageOperations.info("📄 Dropped file: \(url.path)")
                    _ = url.startAccessingSecurityScopedResource()
                    collector.append(url)
                }
            }
        }

        group.notify(queue: .main) {
            let urls = collector.all()
            MainActor.assumeIsolated {
                completion(urls)
            }
        }
    }
}

@MainActor
enum ThumbnailStripScroller {
    static func handle(_ event: NSEvent) -> NSEvent? {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let hitView = event.window?.contentView?.hitTest(event.locationInWindow) else {
            return event
        }

        var view: NSView? = hitView
        while let currentView = view {
            if let scrollView = currentView as? NSScrollView,
               scrollView.hasHorizontalScroller,
               !scrollView.hasVerticalScroller {
                var origin = scrollView.contentView.bounds.origin
                origin.x += thumbnailScrollDelta(
                    verticalDelta: event.scrollingDeltaY,
                    isPrecise: event.hasPreciseScrollingDeltas
                )
                scrollView.contentView.scroll(to: origin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
                return nil
            }
            view = currentView.superview
        }

        return event
    }
}

func thumbnailScrollDelta(verticalDelta: CGFloat, isPrecise: Bool) -> CGFloat {
    -verticalDelta * (isPrecise ? 1 : 40)
}
