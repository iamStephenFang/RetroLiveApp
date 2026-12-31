import Photos
import PhotosUI
import SwiftUI

private struct AssetSharePayload: Identifiable {
    let id = UUID()
    let resources: [ImportedShareResource]
    let previewImage: UIImage
}

private class ZoomableMediaContainerView: UIView, UIScrollViewDelegate {
    let scrollView = UIScrollView()
    let mediaView: UIView
    var onZoomChange: (Bool) -> Void = { _ in }
    var mediaSize: CGSize = .zero {
        didSet { setNeedsLayout() }
    }

    private var lastViewportSize: CGSize = .zero
    private var lastMediaSize: CGSize = .zero

    init(mediaView: UIView) {
        self.mediaView = mediaView
        super.init(frame: .zero)

        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.bouncesZoom = true
        scrollView.panGestureRecognizer.isEnabled = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        addSubview(scrollView)
        scrollView.addSubview(mediaView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        guard bounds.width > 0, bounds.height > 0, mediaSize.width > 0, mediaSize.height > 0,
              bounds.size != lastViewportSize || mediaSize != lastMediaSize else {
            centerMedia()
            return
        }
        lastViewportSize = bounds.size
        lastMediaSize = mediaSize
        scrollView.zoomScale = scrollView.minimumZoomScale
        let fittedSize = aspectFitSize(mediaSize, inside: bounds.size)
        mediaView.frame = CGRect(origin: .zero, size: fittedSize)
        scrollView.contentSize = fittedSize
        centerMedia()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { mediaView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerMedia()
        let isZoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
        guard scrollView.panGestureRecognizer.isEnabled != isZoomed else { return }
        // Let the gallery handle horizontal pans at the fitted scale.
        scrollView.panGestureRecognizer.isEnabled = isZoomed
        DispatchQueue.main.async {
            self.onZoomChange(self.scrollView.panGestureRecognizer.isEnabled)
        }
    }

    private func aspectFitSize(_ size: CGSize, inside viewport: CGSize) -> CGSize {
        let scale = min(viewport.width / size.width, viewport.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func centerMedia() {
        let horizontal = max(0, (scrollView.bounds.width - scrollView.contentSize.width) / 2)
        let vertical = max(0, (scrollView.bounds.height - scrollView.contentSize.height) / 2)
        scrollView.contentInset = UIEdgeInsets(
            top: vertical,
            left: horizontal,
            bottom: vertical,
            right: horizontal
        )
    }

    @objc private func toggleZoom(_ recognizer: UITapGestureRecognizer) {
        if scrollView.zoomScale > scrollView.minimumZoomScale {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
        } else {
            let point = recognizer.location(in: mediaView)
            let scale = min(2, scrollView.maximumZoomScale)
            let size = CGSize(
                width: scrollView.bounds.width / scale,
                height: scrollView.bounds.height / scale
            )
            scrollView.zoom(
                to: CGRect(
                    x: point.x - size.width / 2,
                    y: point.y - size.height / 2,
                    width: size.width,
                    height: size.height
                ),
                animated: true
            )
        }
    }
}

private final class ZoomableLivePhotoContainerView: ZoomableMediaContainerView {
    let livePhotoView: PHLivePhotoView

    init() {
        let livePhotoView = PHLivePhotoView()
        self.livePhotoView = livePhotoView
        super.init(mediaView: livePhotoView)
        livePhotoView.contentMode = .scaleAspectFit
        livePhotoView.clipsToBounds = true
        livePhotoView.backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct ZoomableLivePhotoView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    let aspectSize: CGSize
    let onZoomChange: (Bool) -> Void

    final class Coordinator {
        var displayedLivePhoto: PHLivePhoto?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomableLivePhotoContainerView {
        ZoomableLivePhotoContainerView()
    }

    func updateUIView(_ view: ZoomableLivePhotoContainerView, context: Context) {
        view.onZoomChange = onZoomChange
        view.mediaSize = aspectSize
        guard context.coordinator.displayedLivePhoto != livePhoto else { return }
        context.coordinator.displayedLivePhoto = livePhoto
        view.livePhotoView.livePhoto = livePhoto
        DispatchQueue.main.async {
            view.livePhotoView.startPlayback(with: .hint)
        }
    }
}

private final class ZoomableImageContainerView: ZoomableMediaContainerView {
    let imageView: UIImageView

    init() {
        let imageView = UIImageView()
        self.imageView = imageView
        super.init(mediaView: imageView)
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    let onZoomChange: (Bool) -> Void

    func makeUIView(context: Context) -> ZoomableImageContainerView {
        ZoomableImageContainerView()
    }

    func updateUIView(_ view: ZoomableImageContainerView, context: Context) {
        view.onZoomChange = onZoomChange
        view.mediaSize = image.size
        view.imageView.image = image
    }
}

struct RemoteAssetPreviewView: View {
    @ObservedObject var model: ImporterViewModel
    @ObservedObject var libraryModel: ImportedLibraryViewModel
    let asset: CameraAssetSummary

    var body: some View {
        let imported = Dictionary(
            libraryModel.items.map { ($0.assetId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let assets = model.assets.isEmpty ? [asset] : model.assets
        AssetPreviewBrowser(
            pages: assets.map { asset in
                if model.assetStates[asset.id] == .imported, let item = imported[asset.id] {
                    return .imported(item, cameraAsset: asset)
                }
                return .remote(asset)
            },
            initialID: asset.id,
            libraryModel: libraryModel,
            cameraModel: model
        )
    }
}

struct ImportedAssetPreviewView: View {
    @ObservedObject var model: ImportedLibraryViewModel
    let item: ImportedLibraryItem

    var body: some View {
        AssetPreviewBrowser(
            pages: (model.items.isEmpty ? [item] : model.items).map { .imported($0) },
            initialID: item.id,
            libraryModel: model
        )
    }
}

/// Full-screen preview for a photo or assembled Live Photo kept in the import cache.
struct StorageAssetPreviewView: View {
    @ObservedObject var model: ImporterViewModel
    let item: ImportPhotoStorageItem
    let thumbnail: UIImage?

    @State private var image: UIImage?
    @State private var livePhoto: PHLivePhoto?
    @State private var error: String?
    @State private var isZoomed = false
    @State private var isImporting = false
    @State private var actionError: String?

    var body: some View {
        ZStack {
            if let livePhoto {
                ZoomableLivePhotoView(
                    livePhoto: livePhoto,
                    aspectSize: image?.size ?? livePhoto.size,
                    onZoomChange: { isZoomed = $0 }
                )
            } else if let image {
                ZoomableImageView(image: image, onZoomChange: { isZoomed = $0 })
            } else if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .overlay(alignment: .bottom) {
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                                .padding(16)
                        } else {
                            ProgressView()
                                .padding(12)
                                .background(.regularMaterial, in: Circle())
                                .padding(.bottom, 16)
                        }
                    }
            } else if let error {
                ContentUnavailableView(
                    L10n.text("preview.unavailable"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else {
                ProgressView(L10n.text("preview.loading"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RetroPalette.canvas.ignoresSafeArea())
        .toolbar { ToolbarItem(placement: .principal) { PreviewDateTitle(date: item.date) } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            importBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .alert(
            L10n.text("error.operation_failed"),
            isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )
        ) {
            Button(L10n.text("common.ok"), role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task(id: item.id) { await load() }
    }

    @ViewBuilder
    private var importBar: some View {
        if model.importedStorageAssetIds.contains(item.assetId) {
            Label(L10n.text("asset.state.imported"), systemImage: "checkmark.circle.fill")
                .font(.body.weight(.medium))
                .foregroundStyle(RetroPalette.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: 48)
        } else if model.unconfirmedStorageAssetIds.contains(item.assetId) {
            Label(L10n.text("asset.state.needs_confirmation"), systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(RetroPalette.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: 48)
        } else if model.activeQueueAssetIds.contains(item.assetId) {
            HStack(spacing: 8) {
                ProgressView()
                Text(L10n.text("asset.state.importing"))
            }
            .font(.subheadline)
            .foregroundStyle(RetroPalette.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 48)
        } else {
            Button {
                guard !isImporting else { return }
                isImporting = true
                Task {
                    do {
                        try await model.importCachedPhoto(item)
                    } catch {
                        actionError = error.localizedDescription
                    }
                    isImporting = false
                }
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        ProgressView()
                            .tint(RetroPalette.canvas)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                    Text(L10n.text("preview.import"))
                }
            }
            .buttonStyle(ImporterPrimaryButtonStyle())
            .disabled(isImporting || model.isCleaningCache)
            .accessibilityLabel(L10n.text("preview.import"))
        }
    }

    private func load() async {
        let displayURL = item.pairedPhotoURL ?? item.photoURL
        guard let displayURL else {
            error = L10n.text("preview.unavailable")
            return
        }
        let aspectRatio = item.pairedPhotoURL == nil ? item.aspectRatio : nil
        let loadedImage = await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(contentsOfFile: displayURL.path) else {
                return nil as UIImage?
            }
            guard let aspectRatio else { return image }
            return ImageFraming.croppedImage(image, aspectRatio: aspectRatio)
        }.value
        guard !Task.isCancelled else { return }
        guard let loadedImage else {
            error = L10n.text("preview.unavailable")
            return
        }
        image = loadedImage

        guard item.hasMotion,
              let pairedPhotoURL = item.pairedPhotoURL,
              let pairedVideoURL = item.pairedVideoURL,
              FileManager.default.fileExists(atPath: pairedPhotoURL.path),
              FileManager.default.fileExists(atPath: pairedVideoURL.path) else { return }
        if let prepared = try? await Self.requestLivePhoto(
            photoURL: pairedPhotoURL,
            pairedVideoURL: pairedVideoURL,
            placeholder: loadedImage
        ) {
            guard !Task.isCancelled else { return }
            isZoomed = false
            livePhoto = prepared
        }
    }

    private static func requestLivePhoto(
        photoURL: URL,
        pairedVideoURL: URL,
        placeholder: UIImage
    ) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            PHLivePhoto.request(
                withResourceFileURLs: [photoURL, pairedVideoURL],
                placeholderImage: placeholder,
                targetSize: .zero,
                contentMode: .aspectFit
            ) { livePhoto, info in
                if info[PHLivePhotoInfoIsDegradedKey] as? Bool == true { return }
                if let livePhoto {
                    continuation.resume(returning: livePhoto)
                } else {
                    continuation.resume(throwing: LivePhotoAssemblyError.mediaValidation)
                }
            }
        }
    }
}

private enum AssetPreviewPage: Hashable, Identifiable {
    case remote(CameraAssetSummary)
    case imported(ImportedLibraryItem, cameraAsset: CameraAssetSummary? = nil)

    var id: String {
        switch self {
        case .remote(let asset): asset.id
        case .imported(let item, let cameraAsset): cameraAsset?.id ?? item.id
        }
    }

    var captureDate: Date? {
        switch self {
        case .remote(let asset): RetroLiveISO8601.date(from: asset.createdAt)
        case .imported(let item, let cameraAsset):
            item.creationDate ?? cameraAsset.flatMap { RetroLiveISO8601.date(from: $0.createdAt) }
        }
    }

    var importedItem: ImportedLibraryItem? {
        if case .imported(let item, _) = self { return item }
        return nil
    }
}

private struct PreviewDateTitle: View {
    let date: Date?
    var importedAt: Date?

    var body: some View {
        if let date = date ?? importedAt {
            let title = VStack(spacing: 1) {
                Text(self.date == nil ? L10n.text("library.preview.info.imported") : dayTitle(date))
                    .font(.subheadline.weight(.semibold))
                Text(date.formatted(date: self.date == nil ? .numeric : .omitted, time: .shortened))
                    .font(.caption)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityElement(children: .combine)
            if #available(iOS 26.0, *) {
                title
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .glassEffect(.regular, in: Capsule())
            } else {
                title
            }
        }
    }

    private static let relativeDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private func dayTitle(_ date: Date) -> String {
        Self.relativeDay.string(from: date)
    }
}

private struct LoadedAssetPreview {
    let page: AssetPreviewPage
    var placeholder: UIImage?
    var image: UIImage?
    var livePhoto: PHLivePhoto?
    var error: String?
}

private struct AssetPreviewBrowser: View {
    let pages: [AssetPreviewPage]
    let libraryModel: ImportedLibraryViewModel
    let cameraModel: ImporterViewModel?

    @Environment(\.dismiss) private var dismiss
    @State private var selection: String
    @State private var isZoomed = false
    @State private var loaded: LoadedAssetPreview?
    @State private var actionError: String?
    @State private var sharePayload: AssetSharePayload?
    @State private var sharedResourcesPendingCleanup: [ImportedShareResource] = []
    @State private var showsInfo = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPreparingShare = false
    @State private var isDeleting = false

    init(
        pages: [AssetPreviewPage],
        initialID: String,
        libraryModel: ImportedLibraryViewModel,
        cameraModel: ImporterViewModel? = nil
    ) {
        self.pages = pages
        self.libraryModel = libraryModel
        self.cameraModel = cameraModel
        _selection = State(initialValue: initialID)
    }

    private var currentPage: AssetPreviewPage? {
        pages.first { $0.id == selection } ?? pages.first
    }

    private var scrollPosition: Binding<String?> {
        Binding(
            get: { currentPage?.id },
            set: { if let id = $0 { selection = id } }
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let item = showsInfo ? currentPage?.importedItem : nil
            let panelHeight = min(geometry.size.height * 0.52, 380)
            VStack(spacing: 0) {
                gallery(width: geometry.size.width, height: geometry.size.height - (item == nil ? 0 : panelHeight))
                if let item {
                    ImportedAssetInfoPanel(
                        item: item, captureDate: currentPage?.captureDate, model: libraryModel
                    )
                    .id(item.id)
                    .frame(height: panelHeight)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .background(RetroPalette.canvas.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PreviewDateTitle(date: currentPage?.captureDate, importedAt: currentPage?.importedItem?.importedAt)
            }
            if case .remote(let asset) = currentPage, let cameraModel {
                ToolbarItem(placement: .topBarTrailing) {
                    selectButton(asset, model: cameraModel)
                }
            }
            if case .imported(let item, _) = currentPage {
                ToolbarItemGroup(placement: .bottomBar) {
                    libraryActions(item)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if case .remote(let asset) = currentPage, let cameraModel {
                importButton(asset, model: cameraModel)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .sheet(item: $sharePayload, onDismiss: removeSharedResources) { payload in
            AssetActivityViewController(payload: payload)
        }
        .alert(
            L10n.text("error.operation_failed"),
            isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )
        ) {
            Button(L10n.text("common.ok"), role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .onChange(of: currentPage) {
            isZoomed = false
            if currentPage?.importedItem == nil { showsInfo = false }
        }
        .task(id: currentPage) {
            if let currentPage { await loadPreview(currentPage) }
        }
    }

    private func gallery(width: CGFloat, height: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(pages) { page in
                    previewPage(page)
                        .frame(width: width, height: height)
                        .clipped()
                        .id(page.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: scrollPosition, anchor: .center)
        .scrollIndicators(.hidden)
        .scrollDisabled(isZoomed || isPreparingShare || isDeleting)
        .frame(width: width, height: height)
        .clipped()
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let delta = drag.translation
            guard !isZoomed, currentPage?.importedItem != nil,
                  abs(delta.height) > max(48, abs(delta.width) * 1.5) else { return }
            setInfoVisible(delta.height < 0)
        })
    }

    private func setInfoVisible(_ visible: Bool) {
        guard !isDeleting, !isPreparingShare else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            showsInfo = visible
        }
    }

    private func previewPage(_ page: AssetPreviewPage) -> some View {
        let preview = loaded?.page == page && currentPage == page ? loaded : nil

        return ZStack {
            if let livePhoto = preview?.livePhoto {
                ZoomableLivePhotoView(
                    livePhoto: livePhoto,
                    aspectSize: preview?.image?.size ?? livePhoto.size,
                    onZoomChange: { updateZoom($0, for: page) }
                )
            } else if let image = preview?.image {
                ZoomableImageView(image: image, onZoomChange: { updateZoom($0, for: page) })
            } else if let thumbnail = preview?.placeholder ?? thumbnail(for: page) {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .overlay(alignment: .bottom) {
                        if let error = preview?.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                                .padding(16)
                        } else if currentPage == page, case .imported = page {
                            ProgressView()
                                .padding(12)
                                .background(.regularMaterial, in: Circle())
                                .padding(.bottom, 16)
                        }
                    }
            } else if let error = preview?.error {
                ContentUnavailableView(
                    L10n.text("preview.unavailable"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else {
                ProgressView(L10n.text("preview.loading"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func thumbnail(for page: AssetPreviewPage) -> UIImage? {
        switch page {
        case .remote(let asset):
            return cameraModel?.thumbnailImages[asset.id]
        case .imported(let item, let cameraAsset):
            if let image = libraryModel.thumbnails[item.id] { return image }
            return cameraAsset.flatMap { cameraModel?.thumbnailImages[$0.id] }
        }
    }

    private func updateZoom(_ zoomed: Bool, for page: AssetPreviewPage) {
        if currentPage == page { isZoomed = zoomed }
    }

    private func loadPreview(_ page: AssetPreviewPage) async {
        loaded = LoadedAssetPreview(page: page)
        do {
            switch page {
            case .remote(let asset):
                guard let cameraModel else { return }
                let aspectRatio = try await cameraModel.aspectRatio(for: asset)
                try Task.checkCancellation()
                if let thumbnail = thumbnail(for: page) {
                    let placeholder = await Task.detached(priority: .userInitiated) {
                        ImageFraming.croppedImage(thumbnail, aspectRatio: aspectRatio)
                    }.value
                    try Task.checkCancellation()
                    loaded = LoadedAssetPreview(page: page, placeholder: placeholder)
                }
                if asset.hasMotion == true {
                    let result = try await cameraModel.livePhotoPreview(for: asset)
                    try Task.checkCancellation()
                    loaded = LoadedAssetPreview(page: page, image: result.image, livePhoto: result.livePhoto)
                } else {
                    let image = try await cameraModel.previewImage(for: asset)
                    try Task.checkCancellation()
                    loaded = LoadedAssetPreview(page: page, image: image)
                }
            case .imported(let item, _):
                let image = try await libraryModel.previewImage(for: item)
                try Task.checkCancellation()
                loaded = LoadedAssetPreview(page: page, image: image)
                let livePhoto = try await libraryModel.livePhoto(for: item)
                try Task.checkCancellation()
                if let livePhoto {
                    isZoomed = false
                    loaded?.livePhoto = livePhoto
                }
            }
        } catch {
            guard !Task.isCancelled, loaded?.page == page, loaded?.image == nil else { return }
            loaded?.error = error.localizedDescription
        }
    }

    private func selectButton(_ asset: CameraAssetSummary, model: ImporterViewModel) -> some View {
        let isSelected = model.selectedAssetIds.contains(asset.id)
        return Button {
            if !model.selectionMode { model.setSelectionMode(true) }
            model.toggleSelection(asset.id)
        } label: {
            Label(
                L10n.text(isSelected ? "batch.deselect_item" : "batch.select_item"),
                systemImage: isSelected ? "checkmark.circle.fill" : "circle"
            )
        }
        .disabled(!model.canSelect(asset.id) && !isSelected)
        .accessibilityLabel(L10n.text(isSelected ? "batch.deselect_item" : "batch.select_item"))
    }

    private func importButton(_ asset: CameraAssetSummary, model: ImporterViewModel) -> some View {
        let state = model.assetStates[asset.id] ?? .available
        let isLoading = loaded?.page != currentPage || (loaded?.image == nil && loaded?.error == nil)
        let actionTitle: String
        let canImport: Bool
        switch state {
        case .available, .cached:
            actionTitle = L10n.text("preview.import")
            canImport = true
        case .failed, .cancelled:
            actionTitle = L10n.text("common.retry")
            canImport = true
        default:
            actionTitle = state.title
            canImport = false
        }

        return Button {
            model.importAsset(asset)
        } label: {
            if isLoading {
                ProgressView(L10n.text(asset.hasMotion == true ? "preview.preparing_live" : "preview.loading"))
                    .controlSize(.small)
            } else {
                Text(actionTitle)
            }
        }
        .buttonStyle(ImporterPrimaryButtonStyle())
        .disabled(isLoading || !canImport)
        .frame(maxWidth: 420)
    }

    @ViewBuilder
    private func libraryActions(_ item: ImportedLibraryItem) -> some View {
        Button {
            prepareShare(item)
        } label: {
            if isPreparingShare {
                ProgressView().controlSize(.small)
            } else {
                Label(L10n.text("library.preview.share"), systemImage: "square.and.arrow.up")
            }
        }
        .disabled(loaded?.page != currentPage || loaded?.image == nil || isPreparingShare || isDeleting)
        .accessibilityLabel(L10n.text("library.preview.share"))

        Button {
            setInfoVisible(!showsInfo)
        } label: {
            Label(L10n.text("library.preview.info"), systemImage: showsInfo ? "info.circle.fill" : "info.circle")
        }
        .disabled(isDeleting || isPreparingShare)
        .accessibilityAddTraits(showsInfo ? .isSelected : [])
        .accessibilityLabel(L10n.text("library.preview.info"))

        Button(role: .destructive) {
            deleteItem(item)
        } label: {
            if isDeleting {
                ProgressView().controlSize(.small)
            } else {
                Label(L10n.text("library.preview.delete"), systemImage: "trash")
            }
        }
        .disabled(isPreparingShare || isDeleting)
        .accessibilityLabel(L10n.text("library.preview.delete"))
    }

    private func prepareShare(_ item: ImportedLibraryItem) {
        guard !isPreparingShare, loaded?.page == currentPage, let image = loaded?.image else { return }
        isPreparingShare = true
        Task {
            defer { isPreparingShare = false }
            do {
                let resources = try await libraryModel.shareResources(for: item)
                sharedResourcesPendingCleanup = resources
                sharePayload = AssetSharePayload(resources: resources, previewImage: image)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func removeSharedResources() {
        libraryModel.removeSharedResources(sharedResourcesPendingCleanup)
        sharedResourcesPendingCleanup = []
    }

    private func deleteItem(_ item: ImportedLibraryItem) {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                try await libraryModel.delete(item)
                dismiss()
                await cameraModel?.refreshImportStatuses()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

}

private struct ImportedAssetInfoPanel: View {
    let item: ImportedLibraryItem
    let captureDate: Date?
    let model: ImportedLibraryViewModel
    @State private var details: ImportedAssetDetails?
    @State private var detailsError: String?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let caption = item.caption, !caption.isEmpty {
                    Text(caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(RetroPalette.surface, in: RoundedRectangle(cornerRadius: 20))
                }
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let captureDate {
                            Text(captureDate.formatted(date: .complete, time: .shortened))
                                .accessibilityLabel(L10n.text("library.preview.info.captured") + ", " +
                                    captureDate.formatted(date: .complete, time: .shortened))
                        }
                        if let details {
                            Text(details.filename)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    if captureDate != nil || details != nil { Divider() }
                    fileDetails
                    Divider()
                    LabeledContent(
                        L10n.text("library.preview.info.imported"),
                        value: item.importedAt.formatted(date: .abbreviated, time: .shortened)
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(RetroPalette.surface, in: RoundedRectangle(cornerRadius: 22))
            }
            .font(.subheadline)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(16)
        }
        .task(id: attempt) {
            do {
                let value = try await model.details(for: item)
                guard !Task.isCancelled else { return }
                details = value
            } catch {
                guard !Task.isCancelled else { return }
                detailsError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var fileDetails: some View {
        HStack {
            Text(L10n.text(item.kind == .livePhoto ? "asset.kind.live_photo" : "asset.kind.photo"))
                .fontWeight(.medium)
            Spacer()
            if let details {
                Text(details.format)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
        }
        if let details {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    dimensions(details)
                    fileSize(details)
                }
                VStack(alignment: .leading, spacing: 4) {
                    dimensions(details)
                    fileSize(details)
                }
            }
            .foregroundStyle(.secondary)
            if let latitude = details.latitude,
               let longitude = details.longitude {
                LabeledContent(
                    L10n.text("library.preview.info.location"),
                    value: coordinateDescription(latitude: latitude, longitude: longitude)
                )
            }
        } else if let detailsError {
            VStack(alignment: .leading, spacing: 10) {
                Label(detailsError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(L10n.text("common.retry")) {
                    self.detailsError = nil
                    attempt += 1
                }
            }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text(L10n.text("library.preview.info.size_loading"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func dimensions(_ details: ImportedAssetDetails) -> some View {
        Text("\(details.pixelWidth) × \(details.pixelHeight)")
            .accessibilityLabel(L10n.text("library.preview.info.dimensions"))
            .accessibilityValue("\(details.pixelWidth) × \(details.pixelHeight)")
    }

    private func fileSize(_ details: ImportedAssetDetails) -> some View {
        Text(ByteCountFormatter.string(fromByteCount: details.byteCount, countStyle: .file))
            .fixedSize(horizontal: true, vertical: false)
    }

    private func coordinateDescription(latitude: Double, longitude: Double) -> String {
        let latitudeText = latitude.formatted(.number.precision(.fractionLength(5)))
        let longitudeText = longitude.formatted(.number.precision(.fractionLength(5)))
        return "\(latitudeText), \(longitudeText)"
    }
}

private struct AssetActivityViewController: UIViewControllerRepresentable {
    let payload: AssetSharePayload

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let itemProviders = payload.resources.map { resource in
            let provider = NSItemProvider()
            provider.suggestedName = resource.url.lastPathComponent
            provider.registerFileRepresentation(
                forTypeIdentifier: resource.typeIdentifier,
                fileOptions: [],
                visibility: .all
            ) { completion in
                completion(resource.url, false, nil)
                return nil
            }
            return provider
        }
        let configuration = UIActivityItemsConfiguration(itemProviders: itemProviders)
        configuration.previewProvider = { _, _, _ in
            NSItemProvider(object: payload.previewImage)
        }
        return UIActivityViewController(activityItemsConfiguration: configuration)
    }

    func updateUIViewController(_ viewController: UIActivityViewController, context: Context) {}
}

struct ImportedLibraryView: View {
    @ObservedObject var model: ImportedLibraryViewModel
    var showsCountHeader = true

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 8)]

    var body: some View {
        Group {
            if model.access.canRead {
                libraryContent
            } else {
                accessContent
            }
        }
        .background(RetroPalette.canvas)
        .alert(
            L10n.text("error.operation_failed"),
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(L10n.text("common.ok"), role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var libraryContent: some View {
        GeometryReader { proxy in
            ScrollView {
                if model.isLoading && model.items.isEmpty {
                    ProgressView(L10n.text("library.loading"))
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                } else if model.items.isEmpty {
                    ImporterEmptyState(
                        title: L10n.text("library.empty"),
                        description: L10n.text("library.empty.note"),
                        systemImage: "photo.stack"
                    ) {}
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if showsCountHeader {
                            Text(L10n.format("library.imported_count", model.items.count))
                                .font(.subheadline)
                                .foregroundStyle(RetroPalette.secondaryInk)
                        }

                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(model.items) { item in
                                NavigationLink {
                                    ImportedAssetPreviewView(model: model, item: item)
                                } label: {
                                    libraryTile(item)
                                }
                                .buttonStyle(.plain)
                                .task(id: item.id) { model.loadThumbnail(for: item) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
            .refreshable { await model.refresh() }
        }
    }

    private func libraryTile(_ item: ImportedLibraryItem) -> some View {
        RetroPalette.surface
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = model.thumbnails[item.id] {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: item.kind == .livePhoto ? "livephoto" : "photo")
                        .foregroundStyle(RetroPalette.secondaryInk)
                }
            }
            .overlay(alignment: .topLeading) {
                if item.kind == .livePhoto {
                    Image(systemName: "livephoto")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(.black.opacity(0.55), in: Circle())
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .accessibilityLabel(
                item.kind == .livePhoto
                    ? L10n.text("asset.kind.live_photo")
                    : L10n.text("asset.kind.photo")
            )
    }

    private var accessContent: some View {
        GeometryReader { proxy in
            ScrollView {
                ImporterEmptyState(
                    title: accessTitle,
                    description: accessNote,
                    systemImage: model.access == .restricted ? "lock" : "photo.on.rectangle"
                ) {
                    accessAction
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    @ViewBuilder
    private var accessAction: some View {
        if model.access == .notDetermined {
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text(L10n.text("library.access.action"))
            }
            .buttonStyle(ImporterPrimaryButtonStyle())
        } else if model.access == .denied {
            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            } label: {
                Text(L10n.text("library.access.settings"))
            }
            .buttonStyle(ImporterPrimaryButtonStyle())
        }
    }

    private var accessTitle: String {
        model.access == .restricted
            ? L10n.text("library.access.restricted.title")
            : L10n.text("library.access.title")
    }

    private var accessNote: String {
        model.access == .restricted
            ? L10n.text("library.access.restricted.note")
            : L10n.text("library.access.note")
    }
}
