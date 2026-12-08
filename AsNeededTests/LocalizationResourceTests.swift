import ANModelKit
import CoreText
import Foundation
import Testing
@testable import AsNeeded

struct LocalizationResourceTests {
	private static let locales = ["ar", "bg", "ca", "cs", "da", "de", "el", "en", "en-AU", "en-GB", "es", "es-419", "fa", "fi", "fr", "fr-CA", "he", "hi", "hr", "hu", "id", "it", "ja", "kk", "ko", "ms", "nb", "nl", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sv", "th", "tr", "uk", "vi", "zh-HK", "zh-Hans", "zh-Hant"]

	@Test("Generic unit label and quantity forms are bundled in every locale", arguments: locales)
	func demoUnitResources(_ language: String) throws {
		let resources = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("\(language).lproj")))
		let locale = Locale(identifier: language)
		let missing = "__MISSING_TRANSLATION__"
		let label = resources.localizedString(forKey: "Unit", value: missing, table: "Localizable")
		let format = resources.localizedString(forKey: "%.15g units", value: missing, table: "Localizable")
		#expect(label != missing && !label.isEmpty)
		#expect(format != missing && !format.isEmpty)

		for count in [0, 1, 2, 3, 5, 11, 21, 1.5, 1_000_000] {
			let text = String(localized: "\(count, specifier: "%.15g") units", bundle: resources, locale: locale)
			#expect(!text.isEmpty && !text.contains("%"), "\(language), count \(count): \(text)")
		}
	}

	@Test("Generic unit quantities use localized singular, plural, and invariant forms")
	func demoUnitPluralSelection() throws {
		let samples: [(String, Double, String)] = [
			("en", 1, "1 unit"), ("en", 2, "2 units"),
			("de", 1, "1 Einheit"), ("de", 2, "2 Einheiten"),
			("ru", 1, "1 единица"), ("ru", 2, "2 единицы"), ("ru", 5, "5 единиц"),
			("ja", 1, "1単位"), ("ja", 2, "2単位"),
		]
		for (language, count, expected) in samples {
			let resources = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("\(language).lproj")))
			let text = String(localized: "\(count, specifier: "%.15g") units", bundle: resources, locale: Locale(identifier: language))
			#expect(text == expected)
		}
	}

	@Test(arguments: locales)
	func everyShippingSurfaceHasLocalizedResources(_ locale: String) throws {
		let app = Bundle.main.bundleURL
		let bundles = [app,
			app.appendingPathComponent("PlugIns/AsNeededWidgetExtension.appex"),
			app.appendingPathComponent("Watch/WristAsNeeded Watch App.app")]
		let keys = ["Close", "Demo Mode", "Dose logged", "Dose not logged", "Within saved guidance",
			"Within saved limits", "Review before logging", "Medications Unavailable", "Check recorded timing and open the dose form."]
		for url in bundles {
			let resources = try #require(Bundle(url: url.appendingPathComponent("\(locale).lproj")),
				"Missing localization bundle for \(locale) in \(url.lastPathComponent)")
			for key in keys {
				let value = resources.localizedString(forKey: key, value: "__MISSING_TRANSLATION__", table: "Localizable")
				#expect(value != "__MISSING_TRANSLATION__", "\(locale): \(key) missing from \(url.lastPathComponent)")
				#expect(!value.isEmpty)
			}
			if !locale.hasPrefix("en") {
				#expect(resources.localizedString(forKey: "Demo Mode", value: nil, table: "Localizable") != "Demo Mode")
			}
		}
	}

	@Test(arguments: locales)
	func historyWarningsHaveLocalizedCopy(_ locale: String) throws {
		let url = Bundle.main.bundleURL.appendingPathComponent("\(locale).lproj")
		let resources = try #require(Bundle(url: url))
		let missing = "__MISSING_HISTORY_WARNING__"
		for key in [
			"Doses logged close together", "Per-dose limit exceeded", "24-hour limit exceeded",
			"The gap between these two logged doses is shorter than the saved wait time.",
			"The amount logged for this dose is over the saved limit for one dose.",
			"The doses logged in the 24 hours ending with this dose add up to more than the saved limit.",
			"%lld dose warnings", "Couldn’t check dose amount", "Saved minimum", "Saved limit",
			"At least %@", "Some entries couldn’t be counted.", "Related dose entries", "Maximum per Dose%@",
			"Compared with current dose limits.", "To get alerts, set a minimum interval or a 24-hour limit, then log a dose."
		] {
			let value = resources.localizedString(forKey: key, value: missing, table: "Localizable")
			#expect(value != missing, "\(locale): missing \(key)")
			if !locale.hasPrefix("en") { #expect(value != key, "\(locale): English fallback for \(key)") }
		}

		let windowKey = "24-hour window after %@ through %@."
		let window = resources.localizedString(forKey: windowKey, value: missing, table: "Localizable")
		#expect(window != missing)
		if !locale.hasPrefix("en") { #expect(window != windowKey) }
		let start = "07:15"
		let end = "08:30"
		let label = String(format: window, locale: Locale(identifier: locale), start, end)
		#expect(label.contains(start))
		#expect(label.contains(end))
	}

	@Test
	func fullQuantityUsesNativeSingularPluralAndDecimalFormatting() throws {
		let url = Bundle.main.bundleURL.appendingPathComponent("fr.lproj")
		let resources = try #require(Bundle(url: url))
		let locale = Locale(identifier: "fr")
		let one = 1.0
		let two = 2.0
		let fraction = 0.5
		let singular = String(localized: "\(one, specifier: "%.15g") tablets", bundle: resources, locale: locale)
		let plural = String(localized: "\(two, specifier: "%.15g") tablets", bundle: resources, locale: locale)
		let fractional = String(localized: "\(fraction, specifier: "%.15g") tablets", bundle: resources, locale: locale)
		#expect(singular.contains("comprimé"))
		#expect(!singular.contains("comprimés"))
		#expect(plural.contains("comprimés"))
		#expect(fractional.contains("0,5"))
		#expect(!fractional.contains("%"))
	}


	@Test("Counted compact units retain native English singular and plural forms")
	func compactCountedUnitsUseNativePluralResources() throws {
		let resources = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("en.lproj")))
		let locale = Locale(identifier: "en_US")
		let one = 1.0
		let two = 2.0
		let singular = String(localized: "\(one, specifier: "%.15g") tablets", bundle: resources, locale: locale)
		let plural = String(localized: "\(two, specifier: "%.15g") tablets", bundle: resources, locale: locale)
		#expect(singular == "1 tablet")
		#expect(plural == "2 tablets")
		#expect(ANUnitConcept.tablet.localizedCompactAmount(for: two, locale: locale) == ANUnitConcept.tablet.localizedAmount(for: two, locale: locale))
	}

	@Test
	func multipleCountsUseIndependentNativePlurals() throws {
		let resources = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("en.lproj")))
		let locale = Locale(identifier: "en")
		for (medications, events) in [(1, 2), (2, 1)] {
			let value = String(localized: "Data imported successfully\n\(medications) medications, \(events) events", bundle: resources, locale: locale)
			let expectedMedication = medications == 1 ? "1 medication," : "2 medications,"
			let expectedEvents = events == 1 ? "1 event" : "2 events"
			#expect(value.contains(expectedMedication))
			#expect(value.hasSuffix(expectedEvents))
			#expect(!value.contains("%"))
		}
	}

	@Test("RTL stock field places its category label visually to the right of the quantity", arguments: ["ar", "he", "fa"])
	func rtlRemainingFieldPreservesVisualOrder(_ locale: String) throws {
		let resources = try #require(Bundle(url: Bundle.main.bundleURL.appendingPathComponent("\(locale).lproj")))
		let label = String(localized: "Remaining", bundle: resources, locale: Locale(identifier: locale))
		let quantity = "14 tablets"
		let text = String(localized: "\(label): \(quantity)", bundle: resources, locale: Locale(identifier: locale))
		let labelRange = (text as NSString).range(of: label)
		let quantityRange = (text as NSString).range(of: quantity)
		try #require(labelRange.location != NSNotFound)
		try #require(quantityRange.location != NSNotFound)
		#expect(label != "Remaining")

		// Natural paragraph direction must come from the resource; forcing RTL here hides the regression.
		let font = CTFontCreateWithName("Helvetica" as CFString, 17, nil)
		let attributed = NSAttributedString(string: text, attributes: [
			NSAttributedString.Key(kCTFontAttributeName as String): font
		])
		let line = CTLineCreateWithAttributedString(attributed)
		let labelX = CTLineGetOffsetForStringIndex(line, labelRange.location, nil)
		let quantityX = CTLineGetOffsetForStringIndex(line, quantityRange.location, nil)
		#expect(labelX > quantityX, "The RTL category label must appear to the right of its quantity")
	}

	@Test(arguments: locales)
	func systemPermissionDescriptionsAreLocalized(_ locale: String) throws {
		let url = Bundle.main.bundleURL.appendingPathComponent("\(locale).lproj")
		let resources = try #require(Bundle(url: url))
		for key in ["NSDocumentsFolderUsageDescription", "Quick log medication"] {
			let value = resources.localizedString(forKey: key, value: "__MISSING_TRANSLATION__", table: "InfoPlist")
			#expect(value != "__MISSING_TRANSLATION__", "\(locale): system text \(key) is missing")
			#expect(!value.isEmpty)
		}
		// Build 324 deliberately removed HealthKit access; unused permission copy must stay absent.
		for key in ["NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription"] {
			#expect(Bundle.main.object(forInfoDictionaryKey: key) == nil)
			#expect(resources.localizedString(forKey: key, value: "__MISSING_TRANSLATION__", table: "InfoPlist") == "__MISSING_TRANSLATION__")
		}

	}
}
