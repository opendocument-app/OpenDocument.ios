import XCTest

@testable import OpenDocumentReader

/// A new English text without its translations falls back to English silently: these fail instead.
final class LocalizationTests: XCTestCase {
    private let app = Bundle(for: AppDelegate.self)

    private func keys(_ table: String, ext: String, language: String) -> Set<String> {
        guard let url = app.url(forResource: table, withExtension: ext, subdirectory: nil, localization: language),
            let dict = NSDictionary(contentsOf: url) as? [String: Any]
        else { return [] }

        return Set(dict.keys)
    }

    func testEveryLanguageHasEveryText() {
        let languages = app.localizations.filter { $0 != "en" && $0 != "Base" }
        XCTAssertGreaterThan(languages.count, 10)

        for ext in ["strings", "stringsdict"] {
            let english = keys("Localizable", ext: ext, language: "en")
            XCTAssertFalse(english.isEmpty, ext)

            for language in languages {
                let missing = english.subtracting(keys("Localizable", ext: ext, language: language))
                XCTAssertTrue(missing.isEmpty, "\(language).\(ext) misses \(missing.sorted())")
            }
        }
    }
}
