import Foundation
import Testing

struct DoseStepLocalizationResourceTests {
	private static let locales = ["ar", "bg", "ca", "cs", "da", "de", "el", "en", "en-AU", "en-GB", "es", "es-419", "fa", "fi", "fr", "fr-CA", "he", "hi", "hr", "hu", "id", "it", "ja", "kk", "ko", "ms", "nb", "nl", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sv", "th", "tr", "uk", "vi", "zh-HK", "zh-Hans", "zh-Hant"]

	@Test("Dose Step and recent logging copy ship in every supported language", arguments: locales)
	func doseStepHasLocalizedCopy(_ locale: String) throws {
		let path = Bundle.main.bundleURL.appendingPathComponent("\(locale).lproj")
		let resources = try #require(Bundle(url: path))
		let keys = [
			"Dose Step", "Default Dose Step", "Make the step yours", "Dismiss dose step tip",
			"Choose how much + and − change the amount for this medication.",
			"No medications match your search", "Save reflection", "Friendly unit",
			"Used on this device when a medication doesn’t have its own step. You can still type any valid amount.",
		]
		let missing = "__MISSING_DOSE_STEP_TRANSLATION__"
		for key in keys {
			let value = resources.localizedString(forKey: key, value: missing, table: "Localizable")
			#expect(value != missing && !value.isEmpty, "\(locale): missing \(key)")
			if !locale.hasPrefix("en") { #expect(value != key, "\(locale): English fallback for \(key)") }
		}

		let format = resources.localizedString(forKey: "App default (%@ per tap)", value: missing, table: "Localizable")
		#expect(format != missing)
		let value = String(format: format, locale: Locale(identifier: locale), "0.25")
		#expect(value.contains("0.25"))
		#expect(!value.contains("%"))
	}
}
