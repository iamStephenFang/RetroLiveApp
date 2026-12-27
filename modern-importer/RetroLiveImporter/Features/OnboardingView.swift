import SwiftUI

struct ImporterOnboardingView: View {
    static let currentVersion = 1

    let onContinue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visiblePage: Page? = .introduction
    @State private var browserItem: InAppBrowserItem?

    private enum Page: Int, CaseIterable {
        case introduction
        case features
    }

    private var page: Page { visiblePage ?? .introduction }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    introduction
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityHidden(page != .introduction)
                        .id(Page.introduction)

                    features
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityHidden(page != .features)
                        .id(Page.features)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visiblePage)
            .scrollIndicators(.hidden)
        }
        .background(RetroPalette.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            header
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
        }
        .inAppBrowser(item: $browserItem)
    }

    private func move(to destination: Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.36)) {
            visiblePage = destination
        }
    }

    private var introduction: some View {
        centeredPage {
            VStack(spacing: 34) {
                VStack(spacing: 12) {
                    Text("RetroLive")
                        .font(.headline)
                        .foregroundStyle(RetroPalette.secondaryInk)

                    Text(L10n.text("product.slogan"))
                        .font(.title.bold())
                        .foregroundStyle(RetroPalette.ink)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)
                }

                RetroLiveOnboardingDiagram()

                VStack(spacing: 4) {
                    Text(L10n.text("onboarding.summary"))
                        .font(.subheadline)
                        .foregroundStyle(RetroPalette.secondaryInk)
                        .frame(maxWidth: 300)

                    helpLink("product.get_camera", destination: RetroLiveHelpLinks.cameraInstallation)
                }
            }
            .multilineTextAlignment(.center)
        }
    }

    private var features: some View {
        centeredPage {
            VStack(alignment: .leading, spacing: 30) {
                Text(L10n.text("onboarding.features.title"))
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 26) {
                    featureRow(
                        icon: "photo.stack",
                        title: "onboarding.browse.title",
                        description: "onboarding.browse.description"
                    )
                    featureRow(
                        icon: "livephoto",
                        title: "onboarding.import.title",
                        description: "onboarding.import.description"
                    )
                    VStack(alignment: .leading, spacing: 0) {
                        featureRow(
                            icon: "lock.shield",
                            title: "onboarding.private.title",
                            description: "onboarding.private.detail"
                        )
                        helpLink("settings.privacy", destination: RetroLiveHelpLinks.privacyPolicy)
                            .padding(.leading, 48)
                    }
                }
            }
            .frame(maxWidth: 360, alignment: .leading)
            .multilineTextAlignment(.leading)
        }
    }

    private func featureRow(icon: String, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(RetroPalette.ink)
                .frame(width: 32)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text(title))
                    .font(.headline)
                    .foregroundStyle(RetroPalette.ink)
                Text(L10n.text(description))
                    .font(.subheadline)
                    .foregroundStyle(RetroPalette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func centeredPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let pageContent = content()
        return GeometryReader { geometry in
            ScrollView {
                pageContent
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func helpLink(_ key: String, destination: URL) -> some View {
        Button {
            browserItem = InAppBrowserItem(url: destination)
        } label: {
            HStack(spacing: 5) {
                Text(L10n.text(key))
                    .font(.subheadline.weight(.medium))
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(RetroPalette.ink)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private var header: some View {
        HStack {
            if page == .features {
                Button {
                    move(to: .introduction)
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(RetroPalette.surface, in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("onboarding.back"))
                .transition(.opacity)
            }
            Spacer()
        }
        .frame(maxWidth: 480, minHeight: 44)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .background(RetroPalette.canvas)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: page)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { item in
                    Capsule()
                        .fill(page == item ? RetroPalette.ink : RetroPalette.secondaryInk.opacity(0.3))
                        .frame(width: page == item ? 16 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.format("onboarding.page", page.rawValue + 1, Page.allCases.count))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: page)

            Button {
                if page == .introduction {
                    move(to: .features)
                } else {
                    onContinue()
                }
            } label: {
                Text(L10n.text(page == .introduction ? "onboarding.next" : "onboarding.continue"))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: page)
            }
            .buttonStyle(ImporterPrimaryButtonStyle())
            .frame(maxWidth: 360)
            .accessibilityHint(L10n.text(page == .introduction ? "onboarding.next.hint" : "onboarding.continue.hint"))
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(RetroPalette.canvas)
    }
}

private struct RetroLiveOnboardingDiagram: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                cameraApps
                directionArrow("arrow.forward")
                importerApp
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: 16) {
                cameraApps
                directionArrow("arrow.down")
                importerApp
            }
        }
    }

    private var cameraApps: some View {
        VStack(spacing: 12) {
            stageTitle("onboarding.source")
            HStack(alignment: .top, spacing: 16) {
                appIcon("Camera", image: "RetroLiveCameraProductIcon")
                appIcon("Classic", image: "RetroLiveClassicProductIcon")
            }
        }
    }

    private var importerApp: some View {
        VStack(spacing: 12) {
            stageTitle("onboarding.destination")
            appIcon("Importer", image: "RetroLiveImporterProductIcon")
        }
    }

    private func stageTitle(_ key: String) -> some View {
        Text(L10n.text(key))
            .font(.caption.weight(.medium))
            .foregroundStyle(RetroPalette.secondaryInk)
    }

    private func directionArrow(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.medium))
            .foregroundStyle(RetroPalette.secondaryInk)
            .accessibilityHidden(true)
    }

    private func appIcon(_ name: String, image: String) -> some View {
        VStack(spacing: 8) {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)

            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(RetroPalette.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("RetroLive " + name)
    }
}

struct RetroLiveConnectionSteps: View {
    private let stepKeys = [
        "connection.step.camera",
        "connection.step.share",
        "connection.step.pair"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(stepKeys.enumerated()), id: \.element) { index, key in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text((index + 1).formatted() + ".")
                        .fontWeight(.semibold)
                        .foregroundStyle(RetroPalette.secondaryInk)
                    Text(L10n.text(key))
                        .foregroundStyle(RetroPalette.ink)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum RetroLiveHelpLinks {
    private static var usesChineseGuide: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
    }

    static var website: URL { localizedWebsiteURL(path: "/") }
    static var cameraInstallation: URL { website }
    static var privacyPolicy: URL { localizedWebsiteURL(path: "/privacy.html") }

    private static func localizedWebsiteURL(path: String) -> URL {
        websiteURL(path: path, language: websiteLanguage(
            localization: Bundle.main.preferredLocalizations.first,
            preferredLanguages: Locale.preferredLanguages,
            region: Locale.current.region?.identifier
        ))
    }

    static func websiteURL(path: String, language: String) -> URL {
        var components = URLComponents(string: "https://retrolive.pages.dev")!
        components.path = path
        components.queryItems = [URLQueryItem(name: "lang", value: language)]
        return components.url!
    }

    static func websiteLanguage(localization: String?, preferredLanguages: [String], region: String?) -> String {
        // Use the app's effective localization, not the device language alone.
        // Unsupported device languages therefore follow the app's English fallback.
        func subtags(_ identifier: String?) -> [String] {
            (identifier ?? "").lowercased().replacingOccurrences(of: "_", with: "-")
                .components(separatedBy: "-")
        }

        let language = subtags(localization)
        switch language.first {
        case "zh":
            if language.contains("hans") { return "zh-Hans" }
            let isTraditional = language.contains("hant") ||
                language.contains("tw") || language.contains("hk") || language.contains("mo")
            guard isTraditional else { return "zh-Hans" }
            if language.contains("hk") || language.contains("mo") { return "zh-Hant-HK" }
            if language.contains("tw") { return "zh-Hant-TW" }

            // The app has one Traditional Chinese localization; the website has two.
            for preferred in preferredLanguages.map(subtags) where preferred.first == "zh" && !preferred.contains("hans") {
                if preferred.contains("hk") || preferred.contains("mo") { return "zh-Hant-HK" }
                if preferred.contains("tw") { return "zh-Hant-TW" }
            }
            let country = region?.uppercased()
            return country == "HK" || country == "MO" ? "zh-Hant-HK" : "zh-Hant-TW"
        case "fr": return "fr"
        case "es": return "es"
        case "ar": return "ar"
        case "ja": return "ja"
        default: return "en"
        }
    }

    static var usageGuide: URL {
        guideURL(englishAnchor: "usage", chineseAnchor: "使用方法")
    }

    private static func guideURL(englishAnchor: String, chineseAnchor: String) -> URL {
        var components = URLComponents(string: "https://github.com/iamStephenFang/RetroLive/blob/main/README.md")!
        if usesChineseGuide {
            components.path = "/iamStephenFang/RetroLive/blob/main/README.zh-CN.md"
            components.fragment = chineseAnchor
        } else {
            components.fragment = englishAnchor
        }
        return components.url!
    }
}
