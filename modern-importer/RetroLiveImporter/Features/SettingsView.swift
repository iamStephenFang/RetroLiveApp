import SwiftUI

struct ImporterSettingsView: View {
    @ObservedObject var model: ImporterViewModel
    @State private var browserItem: InAppBrowserItem?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ImporterStorageSettingsView(model: model)
                } label: {
                    LabeledContent {
                        retroLiveUsageValue(model.storageOverview)
                    } label: {
                        settingLabel("storage.title", icon: "internaldrive.fill")
                    }
                }
                NavigationLink {
                    ImporterDeviceSettingsView(model: model)
                } label: {
                    LabeledContent {
                        Text(model.rememberedDevices.count.formatted())
                            .foregroundStyle(.secondary)
                    } label: {
                        settingLabel("tab.devices", icon: "iphone.gen1")
                    }
                }
            }

            Section(L10n.text("settings.system")) {
                Button {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                } label: {
                    settingExternalRow("settings.open_system", icon: "gearshape.fill")
                }
            }

            Section(L10n.text("settings.about")) {
                NavigationLink {
                    RetroLiveAboutView()
                } label: {
                    settingLabel("product.about", icon: "info.circle.fill")
                }
                linkRow("settings.whats_new", icon: "clock.arrow.circlepath", url: URL(string: "https://github.com/iamStephenFang/RetroLive/releases")!)
                linkRow("settings.privacy", icon: "hand.raised.fill", url: RetroLiveHelpLinks.privacyPolicy)
                linkRow("settings.website", icon: "globe", url: RetroLiveHelpLinks.website)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .navigationTitle(L10n.text("tab.settings"))
        .task {
            model.refreshRememberedDevices()
            await model.refreshStorageOverview()
        }
        .refreshable {
            model.refreshRememberedDevices()
            await model.refreshStorageOverview()
        }
        .inAppBrowser(item: $browserItem)
    }

    private func linkRow(_ key: String, icon: String, url: URL) -> some View {
        Button {
            browserItem = InAppBrowserItem(url: url)
        } label: {
            settingExternalRow(key, icon: icon)
        }
    }
}

private struct ImporterStorageSettingsView: View {
    @ObservedObject var model: ImporterViewModel
    @State private var confirmsCacheCleanup = false

    var body: some View {
        let protectedIds = model.activeQueueAssetIds
        List {
            Section {
                SettingsPageHeader(
                    title: L10n.text("storage.title"),
                    description: L10n.text("storage.cache.note")
                ) {
                    settingsHeaderIcon("internaldrive.fill")
                }
            }

            if let storage = model.storageOverview, storage.isDeviceCapacityKnown {
                Section {
                    StorageOverviewCard(storage: storage)
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmsCacheCleanup = true
                } label: {
                    settingLabel(
                        "storage.cleanup.action",
                        icon: "trash.fill",
                        tint: RetroPalette.destructive
                    )
                    .foregroundStyle(RetroPalette.destructive)
                }
            }

            Section {
                if model.photoStorageItems.isEmpty {
                    Text(L10n.text("storage.items.empty"))
                        .foregroundStyle(RetroPalette.secondaryInk)
                } else {
                    ForEach(model.photoStorageItems) { item in
                        NavigationLink {
                            StorageAssetPreviewView(
                                model: model,
                                item: item,
                                thumbnail: model.storageThumbnailImages[item.thumbnailKey]
                            )
                        } label: {
                            photoStorageRow(item)
                        }
                        .deleteDisabled(protectedIds.contains(item.assetId) || model.isCleaningCache)
                    }
                    .onDelete { offsets in
                        let current = model.photoStorageItems
                        let targets = offsets.compactMap { index in
                            current.indices.contains(index) ? current[index] : nil
                        }
                        Task {
                            for item in targets {
                                await model.deletePhotoStorageItem(item)
                            }
                        }
                    }
                }
            } header: {
                Text(L10n.text("storage.items.header"))
            } footer: {
                Text(L10n.text("storage.items.footer"))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshStorageOverview() }
        .refreshable { await model.refreshStorageOverview() }
        .alert(
            L10n.text("storage.cleanup.confirm.title"),
            isPresented: $confirmsCacheCleanup
        ) {
            Button(L10n.text("storage.cleanup.confirm.action"), role: .destructive) {
                model.cleanCachedData()
            }
            Button(L10n.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("storage.cleanup.confirm.message"))
        }
    }
}

private extension ImporterStorageSettingsView {
    @ViewBuilder
    func photoStorageRow(_ item: ImportPhotoStorageItem) -> some View {
        HStack(spacing: 12) {
            photoStorageThumbnail(item)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.photoStorageDateText(item))
                    .foregroundStyle(RetroPalette.ink)
                    .lineLimit(1)
                Text(L10n.text(item.hasMotion ? "asset.kind.live_photo" : "asset.kind.photo"))
                    .font(.caption)
                    .foregroundStyle(RetroPalette.secondaryInk)
            }
            Spacer(minLength: 8)
            Text(Self.formattedBytes(item.totalBytes))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(RetroPalette.ink)
        }
        .padding(.vertical, 2)
        .task(id: item.thumbnailKey) {
            await model.loadStorageThumbnail(for: item)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    func photoStorageThumbnail(_ item: ImportPhotoStorageItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let image = model.storageThumbnailImages[item.thumbnailKey] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: item.hasMotion ? "livephoto" : "photo")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(RetroPalette.secondaryInk)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }

    static func photoStorageDateText(_ item: ImportPhotoStorageItem) -> String {
        guard let date = item.date else { return String(item.assetId.prefix(8)) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func formattedBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

private struct ImporterDeviceSettingsView: View {
    @ObservedObject var model: ImporterViewModel
    @State private var deviceToForget: RememberedDeviceRecord?
    @State private var confirmsForgettingDevices = false

    var body: some View {
        List {
            Section {
                SettingsPageHeader(
                    title: L10n.text("tab.devices"),
                    description: L10n.text("devices.settings.description")
                ) {
                    settingsHeaderIcon("iphone.gen1")
                }
            }

            Section {
                if model.rememberedDevices.isEmpty {
                    Text(L10n.text("devices.remembered.empty"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.rememberedDevices) { device in
                        deviceRow(device)
                    }
                }
            } header: {
                Text(L10n.text("devices.remembered.title"))
            } footer: {
                if model.rememberedDevices.isEmpty {
                    Text(L10n.text("devices.remembered.empty.note"))
                }
            }

            if !model.rememberedDevices.isEmpty {
                Section {
                    Button(role: .destructive) {
                        confirmsForgettingDevices = true
                    } label: {
                        settingLabel(
                            "devices.forget_all.action",
                            icon: "trash.fill",
                            tint: RetroPalette.destructive
                        )
                        .foregroundStyle(RetroPalette.destructive)
                    }
                } footer: {
                    Text(L10n.text("devices.remembered.note"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { model.refreshRememberedDevices() }
        .refreshable { model.refreshRememberedDevices() }
        .alert(
            L10n.text("devices.forget_one.confirm.title"),
            isPresented: Binding(
                get: { deviceToForget != nil },
                set: { if !$0 { deviceToForget = nil } }
            ),
            presenting: deviceToForget
        ) { device in
            Button(L10n.text("device.forget"), role: .destructive) {
                model.forgetRememberedDevice(device.deviceId)
            }
            Button(L10n.text("common.cancel"), role: .cancel) {}
        } message: { device in
            Text(L10n.format("devices.forget_one.confirm.message", device.deviceName))
        }
        .alert(
            L10n.text("devices.forget_all.confirm.title"),
            isPresented: $confirmsForgettingDevices
        ) {
            Button(L10n.text("devices.forget_all.confirm.action"), role: .destructive) {
                model.forgetAllRememberedDevices()
            }
            Button(L10n.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.text("devices.forget_all.confirm.message"))
        }
    }

    private func deviceRow(_ device: RememberedDeviceRecord) -> some View {
        HStack(spacing: 12) {
            settingsIcon("iphone.gen1")

            VStack(alignment: .leading, spacing: 4) {
                Text(device.deviceName)
                    .font(.body)

                Text(L10n.format(
                    "devices.last_connected",
                    device.lastConnectedAt.formatted(date: .abbreviated, time: .shortened)
                ))
                .font(.caption)
                .foregroundStyle(.secondary)

                if !device.canReconnectWithoutPairingCode {
                    Text(L10n.text("devices.session_expired"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            Menu {
                Button(role: .destructive) {
                    deviceToForget = device
                } label: {
                    Label(L10n.text("device.forget"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.format("devices.manage_device", device.deviceName))
        }
    }
}

struct RetroLiveAboutView: View {
    @State private var browserItem: InAppBrowserItem?

    var body: some View {
        List {
            Section {
                SettingsPageHeader(
                    title: L10n.text("app.title"),
                    description: L10n.format("product.version", versionDescription)
                ) {
                    Image("RetroLiveImporterProductIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }

            Section {
                productRow(
                    "RetroLive Camera",
                    icon: "RetroLiveCameraProductIcon",
                    description: "product.camera.description"
                )
                productRow(
                    "RetroLive Classic",
                    icon: "RetroLiveClassicProductIcon",
                    description: "product.classic.description"
                )
            } header: {
                Text(L10n.text("product.old_phone"))
            } footer: {
                Text(L10n.text("onboarding.summary"))
            }

            Section {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(L10n.text("device.none.description"))
                            .font(.subheadline)
                            .foregroundStyle(RetroPalette.secondaryInk)
                        RetroLiveConnectionSteps()
                    }
                    .padding(.vertical, 8)
                } label: {
                    settingLabel("connection.title", icon: "link")
                }

                Button {
                    browserItem = InAppBrowserItem(url: RetroLiveHelpLinks.cameraInstallation)
                } label: {
                    settingExternalRow("product.get_camera", icon: "arrow.down.circle.fill")
                }
                Button {
                    browserItem = InAppBrowserItem(url: RetroLiveHelpLinks.usageGuide)
                } label: {
                    settingExternalRow("product.usage_guide", icon: "book.fill")
                }
            } header: {
                Text(L10n.text("product.help"))
            } footer: {
                Label(L10n.text("onboarding.private.description"), systemImage: "lock")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .inAppBrowser(item: $browserItem)
    }

    private var versionDescription: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "—"
        return "\(version) (\(build))"
    }

    private func productRow(
        _ name: String,
        icon: String,
        description: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(icon)
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.body.weight(.semibold))
                Text(L10n.text(description))
                    .font(.footnote)
                    .foregroundStyle(RetroPalette.secondaryInk)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsPageHeader<Icon: View>: View {
    let title: String
    let description: String
    @ViewBuilder var icon: Icon

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            icon
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .listRowInsets(EdgeInsets(top: 20, leading: 20, bottom: 20, trailing: 20))
    }
}

private func settingsHeaderIcon(_ symbol: String) -> some View {
    Image(systemName: symbol)
        .font(.system(size: 54, weight: .regular))
        .symbolRenderingMode(.hierarchical)
        .foregroundStyle(RetroPalette.ink)
        .frame(height: 64, alignment: .leading)
}

private func settingExternalRow(_ key: String, icon: String) -> some View {
    HStack {
        settingLabel(key, icon: icon)
        Spacer()
        Image(systemName: "arrow.up.right")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
    .foregroundStyle(RetroPalette.ink)
}

private struct StorageOverviewCard: View {
    let storage: ImportStorageOverview

    private static let freeTrackColor = Color(uiColor: .systemFill)
    private static let otherColor = Color(uiColor: .systemGray)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    deviceName
                    Spacer(minLength: 8)
                    usageSummary
                }
                VStack(alignment: .leading, spacing: 2) {
                    deviceName
                    usageSummary
                }
            }

            StorageUsageBar(
                segments: [
                    StorageUsageBar.Segment(
                        id: "app",
                        color: RetroPalette.mustard,
                        bytes: storage.appBytes
                    ),
                    StorageUsageBar.Segment(
                        id: "cache",
                        color: RetroPalette.cacheBlue,
                        bytes: storage.managedBytes
                    ),
                    StorageUsageBar.Segment(
                        id: "other",
                        color: Self.otherColor,
                        bytes: storage.otherBytes
                    )
                ],
                freeBytes: storage.freeBytes,
                freeLabel: Self.bytes(storage.freeBytes)
            )

            HStack(alignment: .top, spacing: 24) {
                breakdownItem(titleKey: "storage.overview.app", value: Self.bytes(storage.appBytes))
                breakdownItem(titleKey: "storage.overview.cache", value: Self.bytes(storage.managedBytes))
                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { legendItems }
                VStack(alignment: .leading, spacing: 6) { legendItems }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var deviceName: some View {
        Text(UIDevice.current.model)
            .font(.body.weight(.medium))
            .foregroundStyle(RetroPalette.ink)
    }

    private var usageSummary: some View {
        Text(L10n.format(
            "storage.overview.used",
            Self.bytes(storage.usedBytes),
            Self.bytes(storage.totalBytes)
        ))
        .font(.subheadline)
        .foregroundStyle(RetroPalette.secondaryInk)
        .monospacedDigit()
    }

    @ViewBuilder
    private var legendItems: some View {
        legendItem("storage.overview.app", color: RetroPalette.mustard)
        legendItem("storage.overview.cache", color: RetroPalette.cacheBlue)
        legendItem("storage.overview.other", color: Self.otherColor)
        legendItem("storage.overview.free", color: Self.freeTrackColor)
    }

    private func breakdownItem(titleKey: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L10n.text(titleKey))
                .font(.caption2)
                .foregroundStyle(RetroPalette.secondaryInk)
            Text(value)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(RetroPalette.ink)
        }
    }

    private func legendItem(_ key: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(L10n.text(key))
                .font(.caption)
                .foregroundStyle(RetroPalette.secondaryInk)
        }
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

private struct StorageUsageBar: View {
    struct Segment: Identifiable {
        let id: String
        let color: Color
        let bytes: Int64
    }

    let segments: [Segment]
    let freeBytes: Int64
    let freeLabel: String

    var body: some View {
        GeometryReader { proxy in
            let positive = segments.filter { $0.bytes > 0 }
            let showsFree = freeBytes > 0
            let itemCount = positive.count + (showsFree ? 1 : 0)
            let spacing: CGFloat = itemCount > 1 ? 2 : 0
            let total = positive.reduce(Int64(0)) { $0 + $1.bytes } + (showsFree ? freeBytes : 0)
            let availableWidth = max(proxy.size.width - spacing * CGFloat(max(itemCount - 1, 0)), 0)
            // Keep every non-zero slice visible even when it is a tiny fraction of the device.
            let minimumWidth = itemCount > 0 ? min(3, availableWidth / CGFloat(itemCount)) : 0
            let distributable = max(availableWidth - minimumWidth * CGFloat(itemCount), 0)

            HStack(spacing: spacing) {
                ForEach(positive) { segment in
                    segmentShape(segment.color)
                        .frame(width: segmentWidth(segment.bytes, total: total, available: distributable, minimum: minimumWidth))
                }
                if showsFree {
                    let freeWidth = segmentWidth(freeBytes, total: total, available: distributable, minimum: minimumWidth)
                    ZStack {
                        segmentShape(Color(uiColor: .systemFill))
                        if freeWidth >= 56 {
                            Text(freeLabel)
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(RetroPalette.secondaryInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 3)
                        }
                    }
                    .frame(width: freeWidth)
                }
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func segmentShape(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(color)
    }

    private func segmentWidth(
        _ bytes: Int64,
        total: Int64,
        available: CGFloat,
        minimum: CGFloat
    ) -> CGFloat {
        guard total > 0 else { return 0 }
        return minimum + available * CGFloat(Double(bytes) / Double(total))
    }
}

@ViewBuilder
private func retroLiveUsageValue(_ storage: ImportStorageOverview?) -> some View {
    if let storage {
        Text(ByteCountFormatter.string(fromByteCount: storage.retroLiveBytes, countStyle: .file))
            .foregroundStyle(.secondary)
    } else {
        ProgressView()
    }
}

private func settingLabel(
    _ key: String,
    icon: String,
    tint: Color = RetroPalette.ink
) -> some View {
    Label {
        Text(L10n.text(key))
    } icon: {
        settingsIcon(icon, tint: tint)
    }
}

private func settingsIcon(_ symbol: String, tint: Color = RetroPalette.ink) -> some View {
    Image(systemName: symbol)
        .font(.system(size: 17, weight: .regular))
        .foregroundStyle(tint)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
}
