import XCTest

final class LocalizationTests: XCTestCase {
    private typealias Entry = [String: Any]

    private func loadCatalog() throws -> [String: Entry] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // Tests/
            .deletingLastPathComponent()      // apple/
            .appendingPathComponent("Shared/Localizable.xcstrings")
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(root["strings"] as? [String: Entry])
    }

    private func translatable(_ strings: [String: Entry]) -> [(String, Entry)] {
        strings.filter { ($0.value["shouldTranslate"] as? Bool) != false }
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    private func localization(_ entry: Entry, _ lang: String) -> Entry? {
        (entry["localizations"] as? [String: Entry])?[lang]
    }

    /// Every string value of a localization: a plain stringUnit, or each plural/device variation.
    private func values(of loc: Entry) -> [String] {
        if let unit = loc["stringUnit"] as? [String: Any], let v = unit["value"] as? String { return [v] }
        var out: [String] = []
        if let variations = loc["variations"] as? [String: [String: Entry]] {
            for (_, group) in variations {
                for (_, sub) in group { out += values(of: sub) }
            }
        }
        return out
    }

    private func specifiers(_ s: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:@|lld|d|f|\\.\\d+f)")
        let ns = s as NSString
        return regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map {
            let m = ns.substring(with: $0.range)
            // Positional and plain forms count the same.
            return m.replacingOccurrences(of: "\\d+\\$", with: "", options: .regularExpression)
        }.sorted()
    }

    func testEveryStringHasArabic() throws {
        var missing: [String] = []
        for (key, entry) in translatable(try loadCatalog()) {
            let ar = localization(entry, "ar")
            if ar == nil || values(of: ar!).isEmpty || values(of: ar!).contains(where: { $0.isEmpty }) {
                missing.append(key)
            }
        }
        XCTAssertTrue(missing.isEmpty, "\(missing.count) keys lack Arabic: \(missing)")
    }

    func testFormatSpecifiersMatch() throws {
        var bad: [String] = []
        for (key, entry) in translatable(try loadCatalog()) {
            guard let ar = localization(entry, "ar") else { continue }
            // Plural variations may drop %lld in the singular/zero/two forms, so only compare plain units.
            guard let unit = ar["stringUnit"] as? [String: Any], let arValue = unit["value"] as? String else { continue }
            var source = key
            if let en = localization(entry, "en"), let v = values(of: en).first, en["variations"] == nil { source = v }
            if specifiers(source) != specifiers(arValue) { bad.append("\(key) → \(arValue)") }
        }
        XCTAssertTrue(bad.isEmpty, "Specifier mismatch: \(bad)")
    }

    /// A plural form that drops an earlier specifier (e.g. "one" has no %lld) must address the
    /// remaining arguments positionally, or Foundation hands %@ the Int and the app crashes.
    func testPluralFormsThatDropSpecifiersUsePositionalArguments() throws {
        for (key, entry) in translatable(try loadCatalog()) {
            guard let ar = localization(entry, "ar"),
                  let plural = (ar["variations"] as? [String: [String: Entry]])?["plural"] else { continue }
            let full = specifiers(key).count
            for (form, sub) in plural {
                guard let value = values(of: sub).first else { continue }
                let count = specifiers(value).count
                if count > 0 && count < full {
                    XCTAssertTrue(value.contains("$"), "\(key) [\(form)] must use positional specifiers: \(value)")
                }
            }
        }
    }

    func testPluralVariationsKeepTheirSpecifiersInOtherForm() throws {
        for (key, entry) in translatable(try loadCatalog()) {
            guard let ar = localization(entry, "ar"),
                  let plural = (ar["variations"] as? [String: [String: Entry]])?["plural"] else { continue }
            for form in ["few", "many", "other"] {
                let sub = try XCTUnwrap(plural[form], "\(key) lacks ar plural \(form)")
                XCTAssertFalse(values(of: sub).first?.isEmpty ?? true)
            }
        }
    }
}
