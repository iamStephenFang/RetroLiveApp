import SwiftUI

enum RetroPalette {
    static let ink = Color.primary
    static let secondaryInk = Color.secondary
    static let surface = Color(uiColor: .secondarySystemBackground)
    static let canvas = Color(uiColor: .systemBackground)
    static let destructive = Color(uiColor: .systemRed)
    static let success = Color(uiColor: .systemGreen)
    static let mustard = Color(red: 0.95, green: 0.65, blue: 0.12)
    static let cacheBlue = Color(red: 0.35, green: 0.56, blue: 0.88)
}

struct ImporterPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(isEnabled ? RetroPalette.canvas : RetroPalette.secondaryInk)
            .background(isEnabled ? RetroPalette.ink : RetroPalette.surface, in: Capsule())
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

struct ImporterSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(isEnabled ? RetroPalette.ink : RetroPalette.secondaryInk)
            .background(RetroPalette.surface, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(RetroPalette.ink.opacity(isEnabled ? 0.12 : 0.06), lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

struct ImporterEmptyState<Actions: View>: View {
    let title: String
    let description: String
    let systemImage: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(RetroPalette.ink)
                .frame(width: 60, height: 60)
                .background(RetroPalette.surface, in: Circle())
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(RetroPalette.secondaryInk)
            }

            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 320)
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
    }
}

/// Keeps the saved-session restore quiet for the duration of the push transition.
/// The reconnecting status only fades in when the restore is slow enough to notice.
private struct DelayedReconnectStatus: View {
    @State private var showsStatus = false

    var body: some View {
        VStack(spacing: 18) {
            if showsStatus {
                ProgressView()
                    .controlSize(.large)
                    .transition(.opacity)
                Text(L10n.text("pairing.reconnecting"))
                    .font(.headline)
                    .foregroundStyle(RetroPalette.ink)
                    .transition(.opacity)
                Text(L10n.text("pairing.reconnecting.note"))
                    .font(.subheadline)
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.15)) { showsStatus = true }
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ImporterViewModel()
    @StateObject private var libraryModel = ImportedLibraryViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var pairingFieldFocused: Bool
    @State private var selectedTab: ImporterTab = .devices
    @State private var previewAsset: CameraAssetSummary?
    @State private var showsDeviceConnectionGuide = false
    @State private var showsPairingScanner = false
    @State private var browserItem: InAppBrowserItem?

    @State private var showsQueue = false
    @State private var assetDays: [AssetDay] = []

    private let assetGridColumns = [
        GridItem(.adaptive(minimum: 104), spacing: 3)
    ]

    private enum ImporterTab: Hashable {
        case devices
        case library
        case settings
    }

    var body: some View {
        tabs
        .alert(
            L10n.text("error.operation_failed"),
            isPresented: Binding(
                get: { !showsQueue && model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(L10n.text("common.ok"), role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sensoryFeedback(.error, trigger: model.pairingFailureCount)
        .task { model.startDiscovery() }
        .onChange(of: selectedTab) { _, tab in
            switch tab {
            case .library:
                Task { await libraryModel.refresh() }
            case .devices:
                Task { await model.refreshImportStatuses() }
            case .settings:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                model.disconnectForBackground()
            case .active:
                model.startDiscovery()
                if selectedTab == .library {
                    Task { await libraryModel.refresh() }
                }
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 26.0, *) {
            separatedDeviceTabs
        } else {
            standardTabs
        }
    }

    @available(iOS 26.0, *)
    private var separatedDeviceTabs: some View {
        TabView(selection: $selectedTab) {
            Tab(L10n.text("tab.library"), systemImage: "photo.stack", value: ImporterTab.library) {
                libraryNavigation
            }
            Tab(L10n.text("tab.settings"), systemImage: "gearshape", value: ImporterTab.settings) {
                settingsNavigation
            }
            Tab(
                L10n.text("tab.devices"),
                systemImage: "iphone.gen1",
                value: ImporterTab.devices,
                role: deviceTabRole
            ) {
                deviceNavigation
            }
        }
    }

    @available(iOS 26.0, *)
    private var deviceTabRole: TabRole {
        if #available(iOS 27.0, *) {
            return .prominent
        }
        // iOS 26 exposes the detached trailing position through the search role.
        // Keep the device label and destination, without attaching searchable UI.
        return .search
    }

    private var standardTabs: some View {
        TabView(selection: $selectedTab) {
            deviceNavigation
                .tabItem { Label(L10n.text("tab.devices"), systemImage: "iphone.gen1") }
                .tag(ImporterTab.devices)
            libraryNavigation
                .tabItem { Label(L10n.text("tab.library"), systemImage: "photo.stack") }
                .tag(ImporterTab.library)
            settingsNavigation
                .tabItem { Label(L10n.text("tab.settings"), systemImage: "gearshape") }
                .tag(ImporterTab.settings)
        }
    }

    private var deviceNavigation: some View {
        NavigationStack {
            deviceList
                .navigationDestination(isPresented: cameraIsSelected) {
                    selectedCameraView
                        .navigationDestination(item: $previewAsset) { asset in
                            RemoteAssetPreviewView(model: model, libraryModel: libraryModel, asset: asset)
                        }
                }
        }
        .inAppBrowser(item: $browserItem)
        .sheet(isPresented: $showsPairingScanner) {
            PairingScannerSheet(model: model)
        }
    }

    private var libraryNavigation: some View {
        NavigationStack {
            Group {
                if #available(iOS 26.0, *) {
                    ImportedLibraryView(model: libraryModel, showsCountHeader: false)
                        .navigationTitle(L10n.text("tab.library"))
                        .navigationSubtitle(libraryNavigationSubtitle)
                } else {
                    ImportedLibraryView(model: libraryModel)
                        .navigationTitle(L10n.text("tab.library"))
                }
            }
        }
    }

    private var libraryNavigationSubtitle: String {
        guard libraryModel.access.canRead, !libraryModel.items.isEmpty else { return "" }
        return L10n.format("library.imported_count", libraryModel.items.count)
    }

    private var settingsNavigation: some View {
        NavigationStack {
            ImporterSettingsView(model: model)
        }
    }

    private var cameraIsSelected: Binding<Bool> {
        Binding(
            get: { model.selectedCamera != nil },
            set: { isSelected in
                if !isSelected {
                    model.disconnect()
                }
            }
        )
    }

    private var selectedCameraView: some View {
        Group {
            switch model.connectionState {
            case .restoring:
                DelayedReconnectStatus()
            case .reconnectFailed:
                reconnectFailedView
            case .pairing:
                pairingView
            case .connected:
                assetList
            }
        }
        .background(RetroPalette.canvas.ignoresSafeArea())
        .navigationTitle(model.selectionMode ? L10n.format("batch.selected_count", model.selectedCount) : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(model.connectionState == .connected ? .hidden : .automatic, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.deviceInfo != nil {
                    Button {
                        model.setSelectionMode(!model.selectionMode)
                    } label: {
                        Label(
                            model.selectionMode ? L10n.text("common.cancel") : L10n.text("batch.select"),
                            systemImage: model.selectionMode ? "xmark.circle" : "checkmark.circle"
                        )
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if model.deviceInfo != nil {
                    Menu {
                        if let device = model.deviceInfo {
                            Section {
                                Text(device.modelIdentifier)
                                Text("iOS \(device.systemVersion)")
                            }
                        }
                        Button(L10n.text("common.disconnect")) {
                            model.disconnect()
                        }
                        if let camera = model.selectedCamera, model.isRemembered(camera) {
                            Button(L10n.text("device.forget"), role: .destructive) {
                                model.forgetSelectedDevice()
                            }
                        }
                    } label: {
                        Label(L10n.text("tab.devices"), systemImage: "iphone.gen1")
                    }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if model.selectionMode {
                    Button {
                        model.selectAllAvailable()
                    } label: {
                        Label(L10n.text("batch.select_all"), systemImage: "checkmark.circle")
                    }

                    Button {
                        model.startSelectedImports()
                    } label: {
                        Label(L10n.text("batch.import"), systemImage: "square.and.arrow.down")
                    }
                    .fontWeight(.semibold)
                    .accessibilityValue(L10n.format("batch.selected_count", model.selectedCount))
                    .disabled(model.selectedCount == 0 || model.isPreparingBatch)
                }
            }
        }
    }

    private var deviceList: some View {
        let cameras = model.cameras
        let sections = CameraListEntry.sections(cameras, isRemembered: model.isRemembered)
        return Group {
            if cameras.isEmpty {
                GeometryReader { geometry in
                    ScrollView {
                        deviceEmptyState
                            .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        cameraSection(sections.nearby, title: "device.nearby")
                        cameraSection(sections.saved, title: "device.saved_routes")
                    }
                    .padding(20)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(RetroPalette.canvas)
        .navigationTitle(L10n.text("tab.devices"))
        .sheet(isPresented: $showsDeviceConnectionGuide) {
            deviceConnectionGuide
        }
    }

    @ViewBuilder
    private func cameraSection(_ cameras: [CameraListEntry], title: String) -> some View {
        if !cameras.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .accessibilityAddTraits(.isHeader)
                ForEach(cameras) { entry in
                    if entry.id != cameras.first?.id {
                        Divider().padding(.leading, 58)
                    }
                    if !entry.alternatives.isEmpty {
                        DisclosureGroup {
                            ForEach([entry.camera] + entry.alternatives) { camera in
                                deviceRow(camera)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(entry.camera.name).font(.headline)
                                Text(L10n.format("device.address_count", entry.alternatives.count + 1))
                                    .font(.caption)
                                    .foregroundStyle(RetroPalette.secondaryInk)
                            }
                            .padding(.vertical, 12)
                        }
                    } else {
                        deviceRow(entry.camera)
                    }
                }
            }
        }
    }

    private var deviceEmptyState: some View {
        VStack(spacing: 24) {
            RetroLiveOnboardingDiagram()
            VStack(spacing: 10) {
                Text(L10n.text("device.none.title"))
                    .font(.title2.bold())
                Text(L10n.text("device.none.quick_start"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 2) {
                Button {
                    showsPairingScanner = true
                } label: {
                    Label(L10n.text("pairing.scan.action"), systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(ImporterPrimaryButtonStyle())
                Button(L10n.text("connection.title")) { showsDeviceConnectionGuide = true }
                    .frame(minHeight: 44)
                cameraInstallationLink
            }
            .frame(maxWidth: 300)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 420)
    }

    private var deviceConnectionGuide: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(L10n.text("device.none.description"))
                        .font(.subheadline)
                        .foregroundStyle(RetroPalette.secondaryInk)

                    RetroLiveConnectionSteps()
                }
                .multilineTextAlignment(.leading)
                .padding(24)
                .frame(maxWidth: 480, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(L10n.text("connection.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        showsDeviceConnectionGuide = false
                    } label: {
                        Label(L10n.text("common.done"), systemImage: "checkmark")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var cameraInstallationLink: some View {
        Button {
            browserItem = InAppBrowserItem(url: RetroLiveHelpLinks.cameraInstallation)
        } label: {
            HStack(spacing: 5) {
                Text(L10n.text("product.get_camera"))
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(RetroPalette.ink)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func deviceRow(_ camera: DiscoveredCamera) -> some View {
        let rememberedName = model.rememberedDeviceName(for: camera)
        let remembered = rememberedName != nil
        return Button {
            if model.selectedCamera?.id != camera.id {
                previewAsset = nil
                if model.selectedCamera != nil {
                    model.disconnect()
                }
                model.select(camera)
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "iphone.gen1")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(RetroPalette.ink)
                    .frame(width: 44, height: 44)
                    .background(RetroPalette.surface, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(rememberedName ?? camera.name)
                            .font(.headline)
                            .lineLimit(1)
                        if remembered {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(L10n.text("device.remembered"))
                        }
                    }

                    HStack(spacing: 6) {
                        if remembered && camera.bonjourName != nil {
                            Text(L10n.text("device.discovered"))
                                .foregroundStyle(.green)
                        }
                        Text(verbatim: camera.endpointDescription)
                    }
                    .font(.caption)
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(remembered ? L10n.text("device.remembered.hint") : L10n.text("device.connect.hint"))
    }

    private var reconnectFailedView: some View {
        ImporterEmptyState(
            title: L10n.text("pairing.reconnect_failed.title"),
            description: L10n.text("pairing.reconnect_failed.description"),
            systemImage: "wifi.exclamationmark"
        ) {
            VStack(spacing: 10) {
                Button(L10n.text("common.retry")) {
                    model.retryRestoreSelectedDevice()
                }
                .buttonStyle(ImporterPrimaryButtonStyle())

                Button(L10n.text("pairing.repair")) {
                    model.showPairingForSelectedDevice()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(RetroPalette.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .frame(maxWidth: 260)
        }
    }

    private var pairingView: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 12) {
                    Text(L10n.text("pairing.title"))
                        .font(.title.weight(.semibold))
                        .foregroundStyle(RetroPalette.ink)
                        .multilineTextAlignment(.center)
                    Text(L10n.format(
                        "pairing.description",
                        model.selectedCamera?.name ?? L10n.text("device.camera")
                    ))
                    .font(.subheadline)
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    TextField(
                        "",
                        text: $model.pairingCode,
                        prompt: Text(L10n.text("pairing.code.placeholder")).font(.body).tracking(0)
                    )
                    .font(.largeTitle.weight(.semibold))
                    .tracking(12)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($pairingFieldFocused)
                    .accessibilityLabel(L10n.text("pairing.code.placeholder"))
                    .padding(.vertical, 14)
                    .frame(minHeight: 64)
                    .padding(.horizontal, 16)
                    .background(RetroPalette.surface, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(
                                model.pairingErrorMessage == nil
                                    ? RetroPalette.ink.opacity(0.12)
                                    : RetroPalette.destructive,
                                lineWidth: model.pairingErrorMessage == nil ? 1 : 2
                            )
                    }
                    .onChange(of: model.pairingCode) { _, value in
                        model.updatePairingCode(value)
                    }
                    .disabled(model.isPairing)

                    if model.isPairing {
                        HStack(spacing: 9) {
                            ProgressView()
                            Text(L10n.text("pairing.in_progress"))
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RetroPalette.secondaryInk)
                    } else if let message = model.pairingErrorMessage {
                        VStack(spacing: 10) {
                            Label(message, systemImage: "exclamationmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(RetroPalette.destructive)
                                .multilineTextAlignment(.center)
                            if model.pairingCode.count == 6 {
                                Button(L10n.text("common.retry")) {
                                    model.retryPairing()
                                }
                                .font(.subheadline.bold())
                                .disabled(model.isPairingRetryDisabled)
                            }
                        }
                    }
                }

                Button {
                    showsPairingScanner = true
                } label: {
                    Label(L10n.text("pairing.scan.action"), systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(ImporterSecondaryButtonStyle())
                .disabled(model.isPairing)

                Toggle(isOn: $model.rememberDevice) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.text("pairing.remember"))
                            .font(.headline)
                            .foregroundStyle(RetroPalette.ink)
                        Text(L10n.text("pairing.remember.note"))
                            .font(.caption)
                            .foregroundStyle(RetroPalette.secondaryInk)
                    }
                }
                .tint(RetroPalette.success)
                .padding(.horizontal, 4)
                .padding(.vertical, 8)

                Text(L10n.text("pairing.note"))
                    .font(.footnote)
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .onAppear { pairingFieldFocused = true }
    }

    private var assetList: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if let device = model.deviceInfo {
                    deviceSummary(device)
                }

                if model.assets.isEmpty && !model.isLoadingAssets {
                    Text(L10n.text("asset.none"))
                        .font(.subheadline)
                        .foregroundStyle(RetroPalette.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                }

                ForEach(assetDays) { day in
                    Section {
                        LazyVGrid(columns: assetGridColumns, spacing: 3) {
                            ForEach(day.assets) { asset in
                                assetGridItem(asset)
                            }
                        }
                    } header: {
                        Text(day.title)
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .accessibilityAddTraits(.isHeader)
                    }
                }

                if !deviceLibraryAssets.isEmpty {
                    deviceLibrarySection
                    LazyVGrid(columns: assetGridColumns, spacing: 3) {
                        ForEach(deviceLibraryAssets) { asset in
                            assetGridItem(asset)
                        }
                    }
                }
            }
            .padding(.horizontal, 3)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .background(RetroPalette.canvas.ignoresSafeArea())
        .refreshable { await model.refreshAssets() }
        .onChange(of: model.assets, initial: true) {
            assetDays = AssetDay.sections(for: cameraAssets)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.selectionMode {
                if model.selectedCount > 0 {
                    selectionStrip
                }
            } else if !model.visibleQueueItems.isEmpty {
                queueBar(model.visibleQueueItems)
            }
        }
        .sheet(isPresented: $showsQueue) {
            NavigationStack {
                queueSummary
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
                    .navigationTitle(L10n.text("queue.title"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.text("common.done")) { showsQueue = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: model.visibleQueueItems.isEmpty) {
            if model.visibleQueueItems.isEmpty { showsQueue = false }
        }
        .overlay {
            if model.isLoadingAssets && model.assets.isEmpty {
                ProgressView(L10n.text("asset.loading"))
            }
        }
    }

    private var cameraAssets: [CameraAssetSummary] {
        model.assets.filter { !$0.isDeviceLibraryPhoto }
    }

    private var deviceLibraryAssets: [CameraAssetSummary] {
        model.assets.filter(\.isDeviceLibraryPhoto)
    }

    private var deviceLibrarySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text("asset.device_library.section"))
                .font(.headline)
                .foregroundStyle(RetroPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("asset.device_library.section.note"))
                .font(.caption)
                .foregroundStyle(RetroPalette.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    private struct AssetDay: Identifiable {
        let title: String
        let id: String
        var assets: [CameraAssetSummary]

        static func sections(for assets: [CameraAssetSummary]) -> [AssetDay] {
            let calendar = Calendar.current
            var days: [AssetDay] = []
            let parser = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions.insert(.withFractionalSeconds)
            var previousDay: Date?
            for asset in assets {
                let date = parser.date(from: asset.createdAt) ?? fractional.date(from: asset.createdAt)
                let day = date.map { calendar.startOfDay(for: $0) }
                if day == nil || day != previousDay {
                    let title = day?.formatted(date: .abbreviated, time: .omitted) ?? asset.createdAt
                    days.append(AssetDay(title: title, id: asset.id, assets: [asset]))
                    previousDay = day
                } else {
                    days[days.count - 1].assets.append(asset)
                }
            }
            return days
        }
    }

    private var selectionStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(model.selectedAssets) { asset in
                        RetroPalette.surface
                            .frame(width: 54, height: 54)
                            .overlay { remoteThumbnail(asset) }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityLabel(formattedDate(asset.createdAt))
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            .frame(height: 54)
            .padding(.vertical, 8)
            .background(.regularMaterial)
            .onChange(of: model.selectedAssetIds) { previous, current in
                guard current.count == previous.count + 1,
                      let added = current.subtracting(previous).first else { return }
                proxy.scrollTo(added, anchor: .center)
            }
        }
    }

    private func queueBar(_ items: [ImportQueueItem]) -> some View {
        let pending = items.filter { !$0.status.isTerminal }
        let issues = items.filter { $0.status == .failed || $0.status == .needsConfirmation }
        let current = pending.first(where: { $0.status != .queued }) ?? pending.first
        let imported = items.filter { $0.status == .imported }.count
        let preview = current ?? issues.first ?? items.last
        return HStack(spacing: 12) {
            Button {
                showsQueue = true
            } label: {
                HStack(spacing: 12) {
                    if let preview {
                        RetroPalette.surface
                            .frame(width: 42, height: 42)
                            .overlay { assetThumbnail(preview.summary) }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if !issues.isEmpty {
                            Label(L10n.format("queue.attention", issues.count), systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.semibold))
                        } else {
                            Text(L10n.text("queue.title")).font(.subheadline.weight(.semibold))
                        }
                        HStack(spacing: 10) {
                            if let current {
                                Text(model.isQueuePaused ? L10n.text("asset.state.paused") : queueStatusTitle(current))
                                Text("\(items.count - pending.count + 1)/\(items.count)")
                                    .monospacedDigit()
                                    .layoutPriority(1)
                            } else {
                                Text(L10n.format("queue.imported_count", imported, items.count))
                                    .monospacedDigit()
                            }
                        }
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.caption.bold())
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !pending.isEmpty {
                Button {
                    if model.isQueuePaused { model.resumeQueue() } else { model.pauseQueue() }
                } label: {
                    Label(L10n.text(model.isQueuePaused ? "queue.resume" : "queue.pause"),
                          systemImage: model.isQueuePaused ? "play.fill" : "pause.fill")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private var queueSummary: some View {
        List {
            if model.visibleQueueItems.contains(where: { !$0.status.isTerminal }) {
                if model.isQueuePaused {
                    Button(L10n.text("queue.resume")) { model.resumeQueue() }
                } else {
                    Button(L10n.text("queue.pause")) { model.pauseQueue() }
                }
            }
            ForEach(model.visibleQueueItems) { item in
                HStack(spacing: 10) {
                    Image(systemName: queueIcon(item.status))
                        .foregroundStyle(queueStatusColor(item.status))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(formattedDate(item.summary.createdAt))
                            .font(.subheadline)
                        Text(queueStatusTitle(item))
                            .font(.caption)
                            .foregroundStyle(RetroPalette.secondaryInk)
                        if item.status == .downloading {
                            ProgressView(value: item.progress)
                        }
                    }
                    Spacer()
                    if item.status == .failed || item.status == .cancelled {
                        Button(L10n.text("common.retry")) { model.retryQueueItem(item.id) }
                            .font(.caption.bold())
                    } else if item.status == .needsConfirmation {
                        Menu {
                            Button(L10n.text("queue.reimport"), role: .destructive) {
                                model.explicitlyReimportUnconfirmed(item.id)
                            }
                        } label: { Image(systemName: "exclamationmark.triangle.fill") }
                    } else if !item.status.isTerminal {
                        Button(role: .destructive) { model.cancelQueueItem(item.id) } label: {
                            Image(systemName: "xmark.circle")
                        }
                    }
                }
            }
            .buttonStyle(.borderless)
            if model.visibleQueueItems.contains(where: { $0.status == .imported || $0.status == .cancelled }) {
                Button(L10n.text("queue.clear_finished")) { model.clearFinishedQueueItems() }
                    .font(.caption.bold())
            }
        }
    }

    private func deviceSummary(_ device: CameraDeviceInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(device.deviceName)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                Text(L10n.text("device.connected"))
                    .foregroundStyle(RetroPalette.success)
                Text(L10n.format("device.asset_count", device.assetCount))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func assetGridItem(_ asset: CameraAssetSummary) -> some View {
        let state = model.assetStates[asset.assetId] ?? .available
        let canSelect = model.canSelect(asset.assetId)
        let isSelected = model.selectedAssetIds.contains(asset.assetId)
        let isEnabled = !model.selectionMode || canSelect

        return Button {
            if model.selectionMode {
                model.toggleSelection(asset.assetId)
            } else {
                openPreview(asset, state: state)
            }
        } label: {
            RetroPalette.surface
                .aspectRatio(1, contentMode: .fit)
                .overlay { remoteThumbnail(asset) }
                .overlay(alignment: .top) {
                    HStack(alignment: .top) {
                        if asset.isDeviceLibraryPhoto {
                            Image(systemName: "photo.on.rectangle")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(.black.opacity(0.55), in: Circle())
                                .accessibilityHidden(true)
                        } else if asset.hasMotion == true {
                            Image(systemName: "livephoto")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        Spacer(minLength: 0)
                        if model.selectionMode {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(
                                    Color.white.opacity(canSelect ? 1 : 0.48),
                                    Color.black.opacity(isSelected ? 1 : 0.55)
                                )
                        }
                    }
                    .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(RetroPalette.ink, lineWidth: 2)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if state != .available {
                        assetStatus(state).padding(5)
                    }
                }
                .opacity(isEnabled ? 1 : 0.62)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(assetAccessibilityLabel(asset, state: state))
        .accessibilityAddTraits(model.selectionMode && isSelected ? .isSelected : [])
        .accessibilityHint(
            model.selectionMode
                ? L10n.text(isSelected ? "batch.deselect_item" : "batch.select_item")
                : L10n.text("preview.open")
        )
    }

    private func openPreview(_ asset: CameraAssetSummary, state: ImporterAssetState) {
        if state == .imported, !libraryModel.items.contains(where: { $0.assetId == asset.assetId }) {
            Task {
                if libraryModel.access == .notDetermined {
                    await libraryModel.requestAccess()
                } else {
                    await libraryModel.refresh()
                }

                if !libraryModel.items.contains(where: { $0.assetId == asset.assetId }) {
                    await model.refreshImportStatuses()
                }
                previewAsset = asset
            }
        } else {
            previewAsset = asset
        }
    }

    private func remoteThumbnail(_ asset: CameraAssetSummary) -> some View {
        assetThumbnail(asset)
            .task(id: "\(model.thumbnailRevision):\(asset.assetId)") {
                await model.loadThumbnail(for: asset)
            }
    }

    private func assetThumbnail(_ asset: CameraAssetSummary) -> some View {
        ZStack {
            if let image = model.thumbnailImages[asset.assetId] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: asset.hasMotion == true ? "livephoto" : "photo")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(RetroPalette.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func queueStatusColor(_ status: ImportQueueItemStatus) -> Color {
        switch status {
        case .imported: RetroPalette.success
        case .failed, .cancelled: RetroPalette.destructive
        case .needsConfirmation, .paused: RetroPalette.mustard
        default: RetroPalette.ink
        }
    }

    private func assetAccessibilityLabel(
        _ asset: CameraAssetSummary,
        state: ImporterAssetState
    ) -> String {
        let kind: String
        if asset.isDeviceLibraryPhoto {
            kind = L10n.text("asset.kind.device_photo")
        } else if asset.hasMotion == true {
            kind = L10n.text("asset.kind.live_photo")
        } else {
            kind = L10n.text("asset.kind.photo")
        }
        return "\(kind), \(formattedDate(asset.createdAt)), \(state.title)"
    }

    private func formattedDate(_ value: String) -> String {
        guard let date = RetroLiveISO8601.date(from: value) else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    @ViewBuilder
    private func assetStatus(_ state: ImporterAssetState) -> some View {
        Group {
            switch state {
            case .imported: Image(systemName: "checkmark")
            case .needsConfirmation: Image(systemName: "exclamationmark.triangle.fill")
            case .failed: Image(systemName: "arrow.clockwise")
            case .downloading(let progress):
                ProgressView(value: progress).frame(maxWidth: 72).tint(.white)
            default: Text(state.title).lineLimit(2).minimumScaleFactor(0.75)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(5)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
    }

    private func queueStatusTitle(_ item: ImportQueueItem) -> String {
        switch item.status {
        case .queued: L10n.text("asset.state.queued")
        case .downloading: L10n.format("asset.action.downloading", Int(item.progress * 100))
        case .verifying: L10n.text("asset.state.verifying")
        case .cached: L10n.text("asset.state.cached")
        case .assembling: L10n.text("asset.state.assembling")
        case .authorizing: L10n.text("asset.state.authorizing")
        case .importing: L10n.text("asset.state.importing")
        case .imported: L10n.text("asset.state.imported")
        case .needsConfirmation: L10n.text("asset.state.needs_confirmation")
        case .failed: item.errorMessage ?? L10n.text("queue.unknown_error")
        case .paused: L10n.text("asset.state.paused")
        case .cancelled: L10n.text("asset.state.cancelled")
        }
    }

    private func queueIcon(_ status: ImportQueueItemStatus) -> String {
        switch status {
        case .imported: "checkmark.circle.fill"
        case .needsConfirmation, .failed: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.circle.fill"
        case .paused: "pause.circle.fill"
        case .queued: "clock.fill"
        default: "arrow.triangle.2.circlepath"
        }
    }

}
