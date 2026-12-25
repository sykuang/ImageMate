//
//  ImageLibraryView.swift
//  ImageMate
//
//  Created on October 21, 2025.
//

import SwiftUI
import ImageIO
import MapKit
import OSLog

public struct ImageLibraryView: View {
    let imageUrls: [URL]
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    
    @State private var hoveredIndex: Int?
    @State private var searchText = ""
    @State private var mapLocations: [ImageMapLocation] = []
    @State private var showingMap = false
    
    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 16)
    ]
    
    public init(imageUrls: [URL], onSelect: @escaping (Int) -> Void, onCancel: @escaping () -> Void) {
        self.imageUrls = imageUrls
        self.onSelect = onSelect
        self.onCancel = onCancel
    }
    
    private var filteredUrls: [URL] {
        if searchText.isEmpty {
            return imageUrls
        }
        return imageUrls.filter { url in
            url.lastPathComponent.localizedCaseInsensitiveContains(searchText)
        }
    }
    
    public var body: some View {
        Group {
            if showingMap {
                ImageMapView(
                    locations: mapLocations,
                    onSelect: selectImage,
                    onBack: { showingMap = false }
                )
            } else {
                library
            }
        }
        .frame(minWidth: 800, minHeight: 600)
        .task(id: imageUrls) {
            let urls = imageUrls
            let scan = Task.detached(priority: .utility) {
                ImageGPSMetadata.locations(in: urls)
            }
            let locations = await withTaskCancellationHandler {
                await scan.value
            } onCancel: {
                scan.cancel()
            }
            guard !Task.isCancelled else { return }
            mapLocations = locations
        }
    }

    private var library: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Select an Image")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("\(filteredUrls.count) images found")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()

                if !mapLocations.isEmpty {
                    Button("Map", systemImage: "map") {
                        showingMap = true
                    }
                }
                
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding()
            .background(.ultraThinMaterial)
            
            Divider()
            
            // Search bar
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Search images...", text: $searchText)
                    .textFieldStyle(.plain)
                
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            .background(Color.gray.opacity(0.1))
            
            Divider()
            
            // Image grid
            ScrollView {
                if filteredUrls.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 60))
                            .foregroundColor(.gray)
                        
                        Text("No images found")
                            .font(.title3)
                            .foregroundColor(.secondary)
                        
                        if !searchText.isEmpty {
                            Text("Try a different search term")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(60)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(filteredUrls.enumerated()), id: \.offset) { index, url in
                            ImageThumbnailCell(
                                url: url,
                                isHovered: hoveredIndex == index,
                                onTap: {
                                    if let originalIndex = imageUrls.firstIndex(of: url) {
                                        onSelect(originalIndex)
                                    }
                                }
                            )
                            .onHover { isHovered in
                                hoveredIndex = isHovered ? index : nil
                            }
                        }
                    }
                    .padding()
                }
            }
        }
    }

    private func selectImage(_ url: URL) {
        guard let index = imageUrls.firstIndex(of: url) else { return }
        onSelect(index)
    }
}

struct ImageGPSCoordinate: Hashable, Sendable {
    let latitude: Double
    let longitude: Double
}

struct ImageMapLocation: Identifiable, Hashable, Sendable {
    let coordinate: ImageGPSCoordinate
    let imageUrls: [URL]

    var id: ImageGPSCoordinate { coordinate }
}

enum ImageGPSMetadata {
    static func locations(in urls: [URL]) -> [ImageMapLocation] {
        var images: [(coordinate: ImageGPSCoordinate, url: URL)] = []
        for url in urls {
            if Task.isCancelled { return [] }
            if let coordinate = coordinate(for: url) {
                images.append((coordinate, url))
            }
        }
        return locations(from: images)
    }

    static func locations(from images: [(coordinate: ImageGPSCoordinate, url: URL)]) -> [ImageMapLocation] {
        let grouped = Dictionary(grouping: images, by: \.coordinate)
        return grouped.map { coordinate, images in
            ImageMapLocation(coordinate: coordinate, imageUrls: images.map(\.url))
        }
    }

    static func coordinate(for url: URL) -> ImageGPSCoordinate? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude] as? NSNumber,
              let longitude = gps[kCGImagePropertyGPSLongitude] as? NSNumber else {
            return nil
        }

        let signedLatitude = signed(latitude.doubleValue, reference: gps[kCGImagePropertyGPSLatitudeRef] as? String)
        let signedLongitude = signed(longitude.doubleValue, reference: gps[kCGImagePropertyGPSLongitudeRef] as? String)
        guard (-90...90).contains(signedLatitude), (-180...180).contains(signedLongitude) else { return nil }
        return ImageGPSCoordinate(latitude: signedLatitude, longitude: signedLongitude)
    }

    private static func signed(_ value: Double, reference: String?) -> Double {
        reference == "S" || reference == "W" ? -value : value
    }
}

private struct ImageMapView: View {
    let locations: [ImageMapLocation]
    let onSelect: (URL) -> Void
    let onBack: () -> Void

    @State private var position: MapCameraPosition = .automatic
    @State private var selectedLocation: ImageMapLocation?

    private var geotaggedCountText: String {
        let count = locations.reduce(0) { $0 + $1.imageUrls.count }
        return count == 1 ? "1 geotagged image" : "\(count) geotagged images"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Back", systemImage: "chevron.left", action: onBack)
                Spacer()
                Text(geotaggedCountText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding()
            .background(.ultraThinMaterial)

            Map(position: $position) {
                ForEach(locations) { location in
                    Annotation(
                        location.imageUrls.count == 1 ? "" : "\(location.imageUrls.count)",
                        coordinate: CLLocationCoordinate2D(
                            latitude: location.coordinate.latitude,
                            longitude: location.coordinate.longitude
                        )
                    ) {
                        Button {
                            selectedLocation = location
                        } label: {
                            Image(systemName: "photo.fill")
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.blue, in: Circle())
                                .shadow(radius: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(location.imageUrls.count == 1 ? "1 photo at this location" : "\(location.imageUrls.count) photos at this location")
                    }
                }
            }
            .mapStyle(.standard)
            .overlay(alignment: .bottom) {
                if let selectedLocation {
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(selectedLocation.imageUrls, id: \.self) { url in
                                MapPhotoCard(url: url) {
                                    onSelect(url)
                                }
                            }
                        }
                        .padding()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background(.ultraThinMaterial)
                }
            }
        }
    }
}

private struct MapPhotoCard: View {
    let url: URL
    let onTap: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isLoading = true

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else if isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundColor(.gray)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.gray.opacity(0.2))
                    }
                }
                .frame(width: 140, height: 100)
                .clipped()
                .cornerRadius(6)

                Text(url.lastPathComponent)
                    .lineLimit(1)
                    .frame(width: 140, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .task {
            thumbnail = await ThumbnailLoader.shared.thumbnail(for: url)
            isLoading = false
        }
    }
}

struct ImageThumbnailCell: View {
    let url: URL
    let isHovered: Bool
    let onTap: () -> Void
    
    @State private var thumbnail: NSImage?
    @State private var isLoading = true
    @State private var loadTask: Task<Void, Never>?
    
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                if let thumbnail = thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 180, height: 180)
                        .clipped()
                        .cornerRadius(8)
                } else if isLoading {
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 180, height: 180)
                        .cornerRadius(8)
                        .overlay(
                            ProgressView()
                                .controlSize(.small)
                        )
                } else {
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                        .frame(width: 180, height: 180)
                        .cornerRadius(8)
                        .overlay(
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundColor(.gray)
                        )
                }
                
                // Hover overlay
                if isHovered {
                    Rectangle()
                        .fill(Color.blue.opacity(0.2))
                        .frame(width: 180, height: 180)
                        .cornerRadius(8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.blue, lineWidth: 3)
                        )
                }
            }
            
            Text(url.lastPathComponent)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 180)
                .foregroundColor(isHovered ? .primary : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onAppear {
            loadThumbnail()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
    }
    
    private func loadThumbnail() {
        // Already loaded
        guard thumbnail == nil else { return }
        
        isLoading = true
        loadTask = Task {
            let image = await ThumbnailLoader.shared.thumbnail(for: url)
            
            guard !Task.isCancelled else { return }
            
            thumbnail = image
            isLoading = false
        }
    }
}
