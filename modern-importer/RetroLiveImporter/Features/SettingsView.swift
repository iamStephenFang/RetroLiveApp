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
                        cacheUsageValue(model.storageOverview)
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
        List {
            Section {
                SettingsPageHeader(
                    title: L10n.text("storage.title"),
                    description: L10n.text("storage.cache.note")
                ) {
                    settingsHeaderIcon("internaldrive.fill")
                }
            }

            Section {
                LabeledContent {
                    cacheUsageValue(model.storageOverview)
                } label: {
                    settingLabel("storage.cache", icon: "internaldrive.fill")
                }

                Button(role: .destructive) {
                    confirmsCacheCleanup = true
                } label: {
                    settingLabel("storage.cleanup.action", icon: "trash.fill")
                }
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

private struct ImporterDeviceSettingsView: View {
    @ObservedObject var model: ImporterViewModel
    @State private var deviceToForget: RememberedDeviceSummary?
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
                        settingLabel("devices.forget_all.action", icon: "trash.fill")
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
                model.forgetRememberedDevice(device.serviceName)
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

    private func deviceRow(_ device: RememberedDeviceSummary) -> some View {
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

                if !device.hasValidSession {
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

@ViewBuilder
private func cacheUsageValue(_ storage: ImportStorageOverview?) -> some View {
    if let storage {
        Text(ByteCountFormatter.string(fromByteCount: storage.managedBytes, countStyle: .file))
            .foregroundStyle(.secondary)
    } else {
        ProgressView()
    }
}

private func settingLabel(_ key: String, icon: String) -> some View {
    Label {
        Text(L10n.text(key))
    } icon: {
        settingsIcon(icon)
    }
}

private func settingsIcon(_ symbol: String) -> some View {
    Image(systemName: symbol)
        .font(.system(size: 17, weight: .regular))
        .foregroundStyle(RetroPalette.ink)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
}
