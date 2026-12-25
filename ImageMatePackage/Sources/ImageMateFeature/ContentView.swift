//
//  ContentView.swift
//  ImageMate
//
//  Created on October 20, 2025.
//

import SwiftUI
import UniformTypeIdentifiers
import OSLog

public struct ContentView: View {
    @StateObject private var imageViewModel = ImageViewModel()
    @ObservedObject var settings: AppSettings
    @State private var showingFilePicker = false
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var showingImageInfo = false
    @State private var eventMonitor: Any?
    @State private var showThumbnails = true
    @State private var thumbnailHideTask: Task<Void, Never>?
    @State private var library: LibraryContents?
    @State private var mouseMonitor: Any?
    @State private var scrollMonitor: Any?
    @State private var showExportError = false
    @State private var exportErrorMessage = ""
    @State private var notificationObservers: [NSObjectProtocol] = []
    @State private var viewportSize: CGSize = .zero
    
    public init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }
    
    public var body: some View {
        ZStack {
            // Background
            Color.black.opacity(0.95)
                .ignoresSafeArea()
            
            if let image = imageViewModel.currentImage {
                VStack(spacing: 0) {
                    // Main image viewer
                    GeometryReader { geometry in
                        AnimatedImageView(image: image)
                            .aspectRatio(
                                image.size.width / image.size.height,
                                contentMode: .fit
                            )
                            .scaleEffect(scale)
                            .offset(offset)
                            .gesture(dragGesture)
                            .gesture(magnificationGesture)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .animation(.spring(response: 0.3), value: scale)
                            .animation(.spring(response: 0.3), value: offset)
                            .onAppear { viewportSize = geometry.size }
                            .onChange(of: geometry.size) { _, newSize in
                                viewportSize = newSize
                                applyZoomMode()
                            }
                    }
                    .frame(maxHeight: shouldShowThumbnails && settings.thumbnailDisplayMode == .alwaysShow ? .infinity : nil)
                    
                    // Thumbnail strip (positioned at bottom, may overlay or push up content)
                    if shouldShowThumbnails {
                        thumbnailStripView
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                
                // Top toolbar (overlay)
                VStack {
                    HStack {
                        // File / frame title
                        if let title = imageViewModel.currentDisplayTitle {
                            Text(title)
                                .font(.headline)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial)
                                .cornerRadius(8)
                        }
                        
                        Spacer()

                        // APNG frame mode toggle
                        if imageViewModel.isCurrentImageAPNG || imageViewModel.isFrameMode {
                            Button(action: {
                                if imageViewModel.isFrameMode {
                                    imageViewModel.exitFrameMode()
                                } else {
                                    imageViewModel.enterFrameMode()
                                }
                                resetZoom()
                            }) {
                                Image(systemName: imageViewModel.isFrameMode ? "play.circle" : "square.stack.3d.up")
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial)
                            .cornerRadius(8)
                            .help(imageViewModel.isFrameMode ? "Play Animation" : "Browse Frames")
                        }
                        
                        // Zoom controls
                        HStack(spacing: 8) {
                            Button(action: { withAnimation { zoomOut() } }) {
                                Image(systemName: "minus.magnifyingglass")
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            
                            Text(zoomPercentageText)
                                .font(.caption)
                                .foregroundColor(.white)
                                .frame(minWidth: 50)
                            
                            Button(action: { withAnimation { zoomIn() } }) {
                                Image(systemName: "plus.magnifyingglass")
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                            
                            Button(action: { withAnimation { resetZoom() } }) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .cornerRadius(8)
                        
                        // Action buttons
                        Button(action: { showingImageInfo.toggle() }) {
                            Image(systemName: "info.circle")
                                .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .cornerRadius(8)
                    }
                    .padding()
                    
                    Spacer()
                }
                
                // Image info panel (overlay)
                if showingImageInfo {
                    HStack(spacing: 0) {
                        // Tap outside to dismiss
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation {
                                    showingImageInfo = false
                                }
                            }
                        
                        ImageInfoView(
                            image: image,
                            fileName: imageViewModel.currentFileName ?? "",
                            fileUrl: imageViewModel.currentFileUrl,
                            onClose: {
                                withAnimation {
                                    showingImageInfo = false
                                }
                            }
                        )
                        .transition(.move(edge: .trailing))
                    }
                }
                
            } else {
                // Empty state
                VStack(spacing: 20) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 80))
                        .foregroundColor(.gray)
                    
                    Text("No Image Loaded")
                        .font(.title)
                        .foregroundColor(.white)
                    
                    Text("Drag and drop an image here or click to open")
                        .font(.body)
                        .foregroundColor(.gray)
                    
                    Button("Open Image") {
                        openImage()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers: providers)
        }
        .onAppear {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                handleKeyPress(event: event)
            }
            
            // Add mouse move tracking to show thumbnails when cursor moves to bottom
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [self] event in
                self.handleMouseMove(event: event)
                return event
            }

            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                ThumbnailStripScroller.handle(event)
            }
            
            // Listen for menu-triggered open image action
            let openImageObs = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("OpenImageFromMenu"),
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    openImage()
                }
            }
            
            // Listen for menu-triggered copy action
            let copyImageObs = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("CopyImageFromMenu"),
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    copyCurrentImage()
                }
            }
            
            // Listen for menu-triggered export action
            let exportImageObs = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("ExportImageFromMenu"),
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    exportImage()
                }
            }
            
            // Listen for URL opening from Finder
            let openURLObs = NotificationCenter.default.addObserver(
                forName: NSNotification.Name("OpenURLFromFinder"),
                object: nil,
                queue: .main
            ) { [weak imageViewModel] notification in
                Logger.imageOperations.info("🎯 ContentView: Received OpenURLFromFinder notification")
                // Clear pending URL — notification arrived, so the observer was registered in time.
                OpenWithCoordinator.shared.pendingURL = nil
                
                guard let userInfo = notification.userInfo,
                      let url = userInfo["url"] as? URL else {
                    Logger.imageOperations.error("❌ No URL in notification userInfo")
                    return
                }
                
                Logger.imageOperations.info("📥 ContentView: Processing URL: \(url.path)")
                Task { @MainActor [weak imageViewModel] in
                    guard let imageViewModel else {
                        Logger.imageOperations.error("❌ ImageViewModel is nil")
                        return
                    }
                    self.handleFinderOpen(url: url, imageViewModel: imageViewModel)
                }
            }
            
            notificationObservers = [openImageObs, copyImageObs, exportImageObs, openURLObs]
            
            // Cold-start recovery: if application(_:open:) fired before we
            // registered the observer above, the notification was lost.
            // Pick up the URL the AppDelegate stashed for us.
            if let pendingURL = OpenWithCoordinator.shared.pendingURL {
                OpenWithCoordinator.shared.pendingURL = nil
                Logger.imageOperations.info("🧊 Cold-start: recovering pending URL: \(pendingURL.path)")
                let vm = imageViewModel
                Task { @MainActor in
                    self.handleFinderOpen(url: pendingURL, imageViewModel: vm)
                }
            }
        }
        .onDisappear {
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
            }
            
            if let monitor = mouseMonitor {
                NSEvent.removeMonitor(monitor)
            }

            if let monitor = scrollMonitor {
                NSEvent.removeMonitor(monitor)
            }
            
            for observer in notificationObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            notificationObservers.removeAll()
        }
        .onChange(of: imageViewModel.currentIndex) {
            resetThumbnailAutoHide()
            resizeWindowToFitImage()
        }
        .onChange(of: imageViewModel.imageUrls) {
            resetThumbnailAutoHide()
            resizeWindowToFitImage()
        }
        .onChange(of: imageViewModel.currentImage) {
            // Trigger resize when image actually loads (not just URL changes)
            if imageViewModel.currentImage != nil {
                resizeWindowToFitImage()
            }
        }
        .onChange(of: imageViewModel.isCurrentImageAPNG) {
            // Auto-enter frame mode if settings say so
            if imageViewModel.isCurrentImageAPNG,
               !imageViewModel.isFrameMode,
               settings.apngDefaultMode == .frames {
                imageViewModel.enterFrameMode()
            }
        }
        .onChange(of: imageViewModel.isFrameMode) {
            resetThumbnailAutoHide()
            resizeWindowToFitImage()
        }
        .onChange(of: settings.autoResizeWindow) {
            if settings.autoResizeWindow {
                resizeWindowToFitImage()
            }
            resetZoom()
        }
        .onChange(of: settings.zoomMode) {
            resetZoom()
        }
        .onChange(of: settings.thumbnailDisplayMode) {
            if settings.autoResizeWindow {
                // Re-calculate window size when thumbnail mode changes
                Task {
                    try? await Task.sleep(nanoseconds: 100_000_000) // 0.1s delay for layout to settle
                    resizeWindowToFitImage()
                }
            }
        }
        .sheet(item: $library) { contents in
            libraryView(contents.imageUrls)
        }
        .alert("Export Failed", isPresented: $showExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportErrorMessage)
        }
    }
    
    // MARK: - Computed Properties
    
    private func libraryView(_ imageUrls: [URL]) -> some View {
        ImageLibraryView(
            imageUrls: imageUrls,
            onSelect: { selectedIndex in
                library = nil
                imageViewModel.loadImages(from: imageUrls, startingAt: selectedIndex)
                resetZoom()
            },
            onCancel: {
                library = nil
            }
        )
        .frame(minWidth: 800, minHeight: 600)
    }
    private var shouldShowThumbnails: Bool {
        let itemCount = imageViewModel.isFrameMode
            ? imageViewModel.displayItemCount
            : imageViewModel.imageUrls.count
        guard itemCount > 1 else { return false }
        
        switch settings.thumbnailDisplayMode {
        case .alwaysShow:
            return true
        case .autoHide:
            return showThumbnails
        case .alwaysHide:
            return false
        }
    }
    
    private var thumbnailStripView: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 12) {
                    if imageViewModel.isFrameMode, let source = imageViewModel.frameSource {
                        ForEach(0..<source.frameCount, id: \.self) { index in
                            FrameThumbnailView(
                                frameSource: source,
                                frameIndex: index,
                                isSelected: index == imageViewModel.currentIndex
                            )
                            .id(index)
                            .onTapGesture {
                                imageViewModel.selectImage(at: index)
                                resetZoom()
                                resetThumbnailAutoHide()
                            }
                        }
                    } else {
                        ForEach(Array(imageViewModel.imageUrls.enumerated()), id: \.offset) { index, url in
                            ThumbnailView(
                                url: url,
                                isSelected: index == imageViewModel.currentIndex
                            )
                            .id(index)
                            .onTapGesture {
                                imageViewModel.selectImage(at: index)
                                resetZoom()
                                resetThumbnailAutoHide()
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .onChange(of: imageViewModel.currentIndex) { _, newIndex in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(imageViewModel.currentIndex, anchor: .center)
            }
        }
        .frame(height: 100)
        .background(.ultraThinMaterial)
        .onHover { hovering in
            if settings.thumbnailDisplayMode == .autoHide {
                if hovering {
                    thumbnailHideTask?.cancel()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showThumbnails = true
                    }
                } else {
                    resetThumbnailAutoHide()
                }
            }
        }
    }
    
    // MARK: - Gestures
    
    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }
    
    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let delta = value / scale
                scale = max(0.1, min(scale * delta, 10))
            }
    }
    
    // MARK: - Actions
    
    public func openImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true  // Allow folder selection
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        panel.message = "Select images or a folder. All images will be loaded."
        panel.prompt = "Open"
        
        if panel.runModal() == .OK {
            var imageUrls: [URL] = []
            var directoriesToAccess: Set<URL> = []
            var isFolderSelection = false
            
            for url in panel.urls {
                // Start accessing security-scoped resource immediately for the selected URL
                _ = url.startAccessingSecurityScopedResource()
                
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                    if isDirectory.boolValue {
                        // User selected a folder - collect images for library view
                        isFolderSelection = true
                        Logger.imageOperations.info("User selected folder: \(url.path)")
                        directoriesToAccess.insert(url)
                        
                        // Grant access to ViewModel for later use
                        imageViewModel.grantDirectoryAccess(url)
                        
                        imageUrls.append(contentsOf: ImageFileScanner.imageFiles(in: url))
                        
                        Logger.imageOperations.info("Found \(imageUrls.count) images in folder")
                    } else {
                        // User selected individual file(s)
                        imageUrls.append(url)
                        let parentDir = url.deletingLastPathComponent()
                        directoriesToAccess.insert(parentDir)
                        
                        // Grant access to parent directory
                        _ = parentDir.startAccessingSecurityScopedResource()
                        imageViewModel.grantDirectoryAccess(parentDir)
                    }
                }
            }
            
            if !imageUrls.isEmpty {
                if isFolderSelection {
                    // Show library view for folder selection
                    library = LibraryContents(imageUrls: ImageFileScanner.sortedByName(imageUrls))
                } else {
                    // Load images directly for individual file selection
                    let grantedDir = directoriesToAccess.first
                    imageViewModel.loadImages(from: imageUrls, grantedDirectory: grantedDir)
                    resetZoom()
                    resizeWindowToFitImage()
                }
            } else {
                Logger.imageOperations.warning("No images found in selected location(s)")
            }
        }
    }
    
    // MARK: - Copy
    
    public func copyCurrentImage() {
        guard let image = imageViewModel.currentImage else {
            Logger.imageOperations.warning("No image to copy")
            return
        }
        
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        
        var items: [NSPasteboardWriting] = []
        
        // Add file URL so Finder/other apps can paste the file
        if let fileUrl = imageViewModel.currentFileUrl {
            items.append(fileUrl as NSURL)
        }
        
        // Add image data for bitmap paste into editors
        items.append(image)
        
        pasteboard.writeObjects(items)
        Logger.imageOperations.info("📋 Copied image to clipboard (file + bitmap)")
    }
    
    // MARK: - Export
    
    public func exportImage() {
        guard let image = imageViewModel.currentImage else {
            Logger.imageOperations.warning("No image to export")
            return
        }
        
        let baseName = imageViewModel.currentFileName.map { ($0 as NSString).deletingPathExtension } ?? "Untitled"
        guard let (url, format) = ImageExportPanel.chooseDestination(baseName: baseName) else { return }
        
        do {
            try ImageExporter.export(image, to: url, format: format)
            Logger.imageOperations.info("Image exported to \(url.path)")
        } catch {
            Logger.imageOperations.error("Export failed: \(error.localizedDescription)")
            exportErrorMessage = error.localizedDescription
            showExportError = true
        }
    }
    
    private func handleFinderOpen(url: URL, imageViewModel: ImageViewModel) {
        Logger.imageOperations.info("🎯 handleFinderOpen called with URL: \(url.path)")
        
        // Start accessing security-scoped resource
        let hasAccess = url.startAccessingSecurityScopedResource()
        Logger.imageOperations.info("🔐 Security-scoped resource access: \(hasAccess)")
        
        var isDirectory: ObjCBool = false
        let fileExists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        Logger.imageOperations.info("📁 File exists: \(fileExists), Is directory: \(isDirectory.boolValue)")
        
        if fileExists {
            if isDirectory.boolValue {
                // User opened a folder - scan and show library
                Logger.imageOperations.info("📂 Processing as folder")
                imageViewModel.grantDirectoryAccess(url)
                
                let imageUrls = ImageFileScanner.imageFiles(in: url)
                
                Logger.imageOperations.info("🖼️ Found \(imageUrls.count) images in folder")
                if !imageUrls.isEmpty {
                    library = LibraryContents(imageUrls: ImageFileScanner.sortedByName(imageUrls))
                    Logger.imageOperations.info("✅ Showing library view")
                } else {
                    Logger.imageOperations.warning("⚠️ No images found in folder")
                }
            } else {
                // User opened an image file
                Logger.imageOperations.info("🖼️ Processing as single image file")
                let parentDir = url.deletingLastPathComponent()
                Logger.imageOperations.info("📂 Parent directory: \(parentDir.path)")

                // Try restoring a saved bookmark for this directory first
                if let bookmarkedURL = BookmarkManager.shared.restoreBookmark(for: parentDir.path) {
                    Logger.imageOperations.info("📖 Restored bookmark for parent directory")
                    imageViewModel.grantDirectoryAccess(bookmarkedURL)
                    imageViewModel.loadImages(from: [url], grantedDirectory: bookmarkedURL)
                } else {
                    _ = parentDir.startAccessingSecurityScopedResource()
                    imageViewModel.grantDirectoryAccess(parentDir)
                    imageViewModel.loadImages(from: [url], grantedDirectory: parentDir)
                }

                // If directory scan failed (sandbox blocked it), prompt the user
                // synchronously — this fires before the view even renders.
                if let blockedDir = imageViewModel.pendingDirectoryAccess {
                    Logger.imageOperations.info("🔒 Directory scan was blocked, prompting for access")
                    promptForDirectoryAccess(blockedDir)
                }

                resetZoom()
                resizeWindowToFitImage()
                Logger.imageOperations.info("✅ Image loaded successfully")
            }
        } else {
            Logger.imageOperations.error("❌ File does not exist at path: \(url.path)")
        }
    }
    
    /// When the sandbox blocks directory scanning, try a saved bookmark or
    /// prompt the user once with NSOpenPanel. The grant is saved so subsequent
    /// opens of files in the same folder succeed silently.
    private func promptForDirectoryAccess(_ directory: URL) {
        guard let grantedURL = DirectoryAccessPrompt.requestAccess(to: directory) else { return }
        imageViewModel.rescanDirectory(grantedURL)
        resetZoom()
        resizeWindowToFitImage()
        Logger.imageOperations.info("✅ Folder access granted and images rescanned")
    }
    
    private func zoomIn() {
        scale = min(scale * 1.2, 10)
    }
    
    private func zoomOut() {
        scale = max(scale / 1.2, 0.1)
    }
    
    /// Display zoom as actual pixel ratio when viewport is known.
    private var zoomPercentageText: String {
        ZoomGeometry.percentageText(scale: scale, imageSize: imageViewModel.currentImage?.size, viewportSize: viewportSize)
    }
    
    private func resetZoom() {
        offset = .zero
        lastOffset = .zero
        applyZoomMode()
    }
    
    private func applyZoomMode() {
        guard !settings.autoResizeWindow else {
            scale = 1.0
            return
        }
        scale = ZoomGeometry.scale(for: settings.zoomMode, imageSize: imageViewModel.currentImage?.size, viewportSize: viewportSize)
    }
    
    private func resizeWindowToFitImage() {
        guard settings.autoResizeWindow,
              let image = imageViewModel.currentImage,
              let window = NSApplication.shared.windows.first else {
            return
        }
        
        Logger.ui.info("Auto-resizing window for image size: \(image.size.width)x\(image.size.height)")
        
        guard let screen = window.screen ?? NSScreen.main else { return }
        let thumbnailHeight: CGFloat = (imageViewModel.displayItemCount > 1 && settings.thumbnailDisplayMode == .alwaysShow) ? 120 : 0
        let newFrame = WindowSizing.frame(fitting: image.size, in: screen.visibleFrame, thumbnailHeight: thumbnailHeight)
        
        // Animate the window resize
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(newFrame, display: true)
        }
        
        Logger.ui.debug("Window resized to: \(newFrame.width)x\(newFrame.height)")
    }
    
    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        Logger.imageOperations.info("🎯 handleDrop: Received \(providers.count) providers")
        
        DroppedFiles.collectURLs(from: providers) { urls in
            Logger.imageOperations.info("📥 Processing \(urls.count) dropped files")
            if !urls.isEmpty {
                // Grant directory access for parent folder
                var grantedDir: URL?
                if let firstUrl = urls.first {
                    let parentDir = firstUrl.deletingLastPathComponent()
                    // Try a saved bookmark first
                    if let bookmarkedURL = BookmarkManager.shared.restoreBookmark(for: parentDir.path) {
                        self.imageViewModel.grantDirectoryAccess(bookmarkedURL)
                        grantedDir = bookmarkedURL
                    } else {
                        _ = parentDir.startAccessingSecurityScopedResource()
                        self.imageViewModel.grantDirectoryAccess(parentDir)
                        grantedDir = parentDir
                    }
                }
                self.imageViewModel.loadImages(from: urls, grantedDirectory: grantedDir)

                // If directory scan failed, prompt for access
                if let blockedDir = self.imageViewModel.pendingDirectoryAccess {
                    self.promptForDirectoryAccess(blockedDir)
                }

                self.resetZoom()
                self.resizeWindowToFitImage()
                Logger.imageOperations.info("✅ Dropped images loaded successfully")
            }
        }
        
        return true
    }
    
    private func handleKeyPress(event: NSEvent) -> NSEvent? {
        Logger.ui.debug("Key pressed: keyCode=\(event.keyCode)")
        guard event.window?.sheetParent == nil, event.window?.attachedSheet == nil else {
            return event
        }
        switch event.keyCode {
        case 123: // Left arrow
            Logger.ui.info("Left arrow pressed - going to previous image")
            imageViewModel.previousImage()
            resetZoom()
            resetThumbnailAutoHide()
        case 124: // Right arrow
            Logger.ui.info("Right arrow pressed - going to next image")
            imageViewModel.nextImage()
            resetZoom()
            resetThumbnailAutoHide()
        case 53: // Escape
            Logger.ui.info("Escape pressed")
            if showingImageInfo {
                withAnimation {
                    showingImageInfo = false
                }
            } else if imageViewModel.isFrameMode {
                imageViewModel.exitFrameMode()
                resetZoom()
            } else {
                resetZoom()
            }
        default:
            return event
        }
        return nil
    }

    private func resetThumbnailAutoHide() {
        guard settings.thumbnailDisplayMode == .autoHide else { return }
        
        // Cancel any existing hide task
        thumbnailHideTask?.cancel()
        
        // Show thumbnails
        withAnimation(.easeInOut(duration: 0.2)) {
            showThumbnails = true
        }
        
        // Schedule auto-hide after 2 seconds
        thumbnailHideTask = Task {
            try? await Task.sleep(for: .seconds(2))
            
            if !Task.isCancelled {
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showThumbnails = false
                    }
                }
            }
        }
    }
    
    private func handleMouseMove(event: NSEvent) {
        // Only track mouse for auto-hide mode
        guard settings.thumbnailDisplayMode == .autoHide,
              imageViewModel.displayItemCount > 1 else {
            return
        }
        
        // Get the window and mouse location
        guard let window = NSApplication.shared.windows.first(where: { $0.isKeyWindow }) else {
            return
        }
        
        // Get mouse position in window coordinates
        let mouseLocation = window.mouseLocationOutsideOfEventStream
        
        // Define a threshold distance from bottom (e.g., 100 points)
        let bottomThreshold: CGFloat = 100
        
        // If mouse is near the bottom of the window, show thumbnails
        if mouseLocation.y <= bottomThreshold {
            thumbnailHideTask?.cancel()
            withAnimation(.easeInOut(duration: 0.2)) {
                showThumbnails = true
            }
        } else if showThumbnails {
            // If mouse moves away from bottom, start auto-hide timer
            resetThumbnailAutoHide()
        }
    }
}

// MARK: - Preview

#Preview {
    ContentView()
}
