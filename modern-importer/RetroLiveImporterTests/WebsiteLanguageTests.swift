import Foundation
import XCTest
@testable import RetroLiveImporter

final class WebsiteLanguageTests: XCTestCase {
    func testWebsiteLanguageFollowsAppLocalization() {
        XCTAssertEqual(language("en", ["ja-JP"], "JP"), "en")
        XCTAssertEqual(language(nil, ["fr-FR"]), "en")
        XCTAssertEqual(language("zh-Hans", ["zh-Hant-HK"], "HK"), "zh-Hans")
        XCTAssertEqual(language("zh_CN"), "zh-Hans")
        XCTAssertEqual(language("fr-CA"), "fr")
        XCTAssertEqual(language("es-MX"), "es")
        XCTAssertEqual(language("ar-SA"), "ar")
        XCTAssertEqual(language("ja-JP"), "ja")
        XCTAssertEqual(language("de-DE"), "en")
    }

    func testTraditionalChineseUsesLanguagePreferenceThenRegion() {
        XCTAssertEqual(language("zh-Hant-HK", ["zh-TW"], "TW"), "zh-Hant-HK")
        XCTAssertEqual(language("zh-Hant-TW", ["zh-HK"], "HK"), "zh-Hant-TW")
        XCTAssertEqual(language("zh-Hant", ["fr-FR", "zh-Hant-HK"], "TW"), "zh-Hant-HK")
        XCTAssertEqual(language("zh-Hant", ["zh-TW"], "HK"), "zh-Hant-TW")
        XCTAssertEqual(language("zh-Hant", ["zh-Hans-HK"], "TW"), "zh-Hant-TW")
        XCTAssertEqual(language("zh-Hant", ["zh-Hant"], "HK"), "zh-Hant-HK")
        XCTAssertEqual(language("zh-Hant", [], "MO"), "zh-Hant-HK")
        XCTAssertEqual(language("zh-Hant"), "zh-Hant-TW")
    }

    func testWebsiteURLsCarryLanguage() {
        XCTAssertEqual(RetroLiveHelpLinks.websiteURL(path: "/", language: "en").absoluteString,
                       "https://retrolive.pages.dev/?lang=en")
        XCTAssertEqual(RetroLiveHelpLinks.websiteURL(path: "/privacy.html", language: "zh-Hant-HK").absoluteString,
                       "https://retrolive.pages.dev/privacy.html?lang=zh-Hant-HK")
        XCTAssertEqual(RetroLiveHelpLinks.cameraInstallation, RetroLiveHelpLinks.website)
    }

    private func language(_ localization: String?, _ preferred: [String] = [], _ region: String? = nil) -> String {
        RetroLiveHelpLinks.websiteLanguage(localization: localization, preferredLanguages: preferred, region: region)
    }
}
