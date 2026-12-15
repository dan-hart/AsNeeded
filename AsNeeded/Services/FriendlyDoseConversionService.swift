import ANModelKit
import Foundation

enum DoseDisplayMode: String, CaseIterable {
	case friendly
	case measured

	var title: String {
		switch self {
		case .friendly: String(localized: "Friendly")
		case .measured: String(localized: "Measured")
		}
	}
}

enum FriendlyDoseConversionService {
	typealias Mapping = ANFriendlyDoseConversion

	private enum Dimension {
		case mass
		case volume
	}

	private struct Scale {
		let dimension: Dimension
		let factor: Decimal

		// Factors are in milligrams for mass and milliliters for volume.
		init(_ unit: Mapping.MeasuredUnit) {
			switch unit {
			case .milligram: (dimension, factor) = (.mass, 1)
			case .gram: (dimension, factor) = (.mass, 1000)
			case .microgram: (dimension, factor) = (.mass, Decimal(1) / 1000)
			case .ounce: (dimension, factor) = (.mass, Decimal(Int64(28_349_523_125)) / 1_000_000)
			case .milliliter: (dimension, factor) = (.volume, 1)
			case .liter: (dimension, factor) = (.volume, 1000)
			case .usFluidOunce: (dimension, factor) = (.volume, Decimal(Int64(295_735_295_625)) / Decimal(Int64(10_000_000_000)))
			}
		}

		init?(_ unit: ANUnitConcept) {
			switch unit {
			case .milligram: self.init(.milligram as Mapping.MeasuredUnit)
			case .gram: self.init(.gram as Mapping.MeasuredUnit)
			case .microgram: self.init(.microgram as Mapping.MeasuredUnit)
			case .milliliter: self.init(.milliliter as Mapping.MeasuredUnit)
			case .liter: self.init(.liter as Mapping.MeasuredUnit)
			default: return nil
			}
		}

		var baseUnit: ANUnitConcept { dimension == .mass ? .milligram : .milliliter }
	}

	static func storageUnit(for mapping: Mapping, prescribedUnit: ANUnitConcept?, tracksUnspecifiedStock: Bool) -> ANUnitConcept? {
		if let prescribedUnit {
			return supports(prescribedUnit, using: mapping) ? prescribedUnit : nil
		}
		if tracksUnspecifiedStock {
			return mapping.linkedCountUnit == .unit ? .unit : nil
		}
		return Scale(mapping.measuredUnit).baseUnit
	}

	static func canLink(_ unit: ANUnitConcept) -> Bool {
		unit.isCountBased || unit == .drop || unit == .teaspoon || unit == .tablespoon
	}

	static func equation(_ mapping: Mapping, locale: Locale = .current) -> String {
		let friendly = text(1, mode: .friendly, using: mapping, locale: locale)
		let measured = text(NSDecimalNumber(decimal: mapping.measuredAmount).doubleValue,
			mode: .measured, using: mapping, locale: locale)
		return String(localized: "\(friendly) = \(measured)", locale: locale)
	}

	static func compatibleMapping(_ mapping: Mapping?, for dose: ANDoseConcept) -> Mapping? {
		guard let mapping, amount(for: dose, mode: .measured, using: mapping) != nil else { return nil }
		return mapping
	}

	static func uniformMapping(for events: [ANEventConcept]) -> Mapping? {
		guard let mapping = events.first?.friendlyDoseConversion else { return nil }
		return events.allSatisfy { event in
			guard let dose = event.dose, event.friendlyDoseConversion == mapping else { return false }
			return supports(dose.unit, using: mapping)
		} ? mapping : nil
	}

	static func supports(_ unit: ANUnitConcept, using mapping: Mapping) -> Bool {
		if let stored = Scale(unit) { return stored.dimension == Scale(mapping.measuredUnit).dimension }
		return unit == mapping.linkedCountUnit
	}

	static func dose(_ input: Double, mode: DoseDisplayMode, using mapping: Mapping, storedUnit: ANUnitConcept) -> ANDoseConcept? {
		guard let input = decimal(input), supports(storedUnit, using: mapping) else { return nil }
		let perUnit = mapping.measuredAmount
		let measured = mode == .friendly ? input * perUnit : input
		let stored: Decimal
		if let storedScale = Scale(storedUnit) {
			stored = measured * Scale(mapping.measuredUnit).factor / storedScale.factor
		} else {
			stored = mode == .friendly ? input : measured / perUnit
		}
		guard let amount = positiveDouble(stored) else { return nil }
		return .init(amount: amount, unit: storedUnit)
	}

	static func amount(for dose: ANDoseConcept, mode: DoseDisplayMode, using mapping: Mapping) -> Double? {
		guard let quantity = decimal(dose.amount), supports(dose.unit, using: mapping) else { return nil }
		let measured: Decimal
		if let storedScale = Scale(dose.unit) {
			measured = quantity * storedScale.factor / Scale(mapping.measuredUnit).factor
		} else {
			if mode == .friendly { return dose.amount }
			measured = quantity * mapping.measuredAmount
		}
		return positiveDouble(mode == .measured ? measured : measured / mapping.measuredAmount)
	}

	static func baseStrength(of mapping: Mapping) -> (unit: ANUnitConcept, amount: Decimal)? {
		let scale = Scale(mapping.measuredUnit)
		let amount = mapping.measuredAmount * scale.factor
		guard positiveDouble(amount) != nil else { return nil }
		return (scale.baseUnit, amount)
	}

	static func measuredBaseDose(for dose: ANDoseConcept, using mapping: Mapping?) -> ANDoseConcept? {
		guard let quantity = decimal(dose.amount) else { return nil }
		if let scale = Scale(dose.unit), let amount = positiveDouble(quantity * scale.factor) {
			return .init(amount: amount, unit: scale.baseUnit)
		}
		guard let mapping, mapping.linkedCountUnit == dose.unit else { return nil }
		let scale = Scale(mapping.measuredUnit)
		guard let amount = positiveDouble(quantity * mapping.measuredAmount * scale.factor) else { return nil }
		return .init(amount: amount, unit: scale.baseUnit)
	}

	static func text(for dose: ANDoseConcept, mode: DoseDisplayMode, using mapping: Mapping?, locale: Locale = .current, exactDraft: Bool = false) -> String? {
		guard let mapping, let amount = amount(for: dose, mode: mode, using: mapping) else { return nil }
		return text(amount, mode: mode, using: mapping, locale: locale, exactDraft: exactDraft)
	}

	static func text(_ amount: Double, mode: DoseDisplayMode, using mapping: Mapping, locale: Locale = .current, exactDraft: Bool = false) -> String {
		if mode == .measured {
			let quantity = exactDraft ? String(format: "%.15g", locale: locale, amount) : number(amount, locale: locale)
			return String(localized: "\(quantity) \(mapping.measuredUnit.symbol)", locale: locale)
		}
		if exactDraft {
			if mapping.friendlyUnit == .custom {
				let quantity = String(format: "%.15g", locale: locale, amount)
				return String(localized: "\(quantity) \(customName(for: mapping, amount: amount, locale: locale))", locale: locale)
			}
			return pluralQuantity(amount, using: mapping, locale: locale)
		}
		return amount.renderedAmount { pluralQuantity($0, using: mapping, locale: locale) }
	}

	private static func pluralQuantity(_ amount: Double, using mapping: Mapping, locale: Locale) -> String {
		switch mapping.friendlyUnit {
		case .pill: return String(localized: "\(amount, specifier: "%.15g") pills", locale: locale)
		case .capsule: return String(localized: "\(amount, specifier: "%.15g") capsules", locale: locale)
		case .cup: return String(localized: "\(amount, specifier: "%.15g") cups", locale: locale)
		case .shot: return String(localized: "\(amount, specifier: "%.15g") shots", locale: locale)
		case .puff: return String(localized: "\(amount, specifier: "%.15g") puffs", locale: locale)
		case .patch: return String(localized: "\(amount, specifier: "%.15g") patches", locale: locale)
		case .drop: return String(localized: "\(amount, specifier: "%.15g") drops", locale: locale)
		case .spray: return String(localized: "\(amount, specifier: "%.15g") sprays", locale: locale)
		case .scoop: return String(localized: "\(amount, specifier: "%.15g") scoops", locale: locale)
		case .application: return String(localized: "\(amount, specifier: "%.15g") applications", locale: locale)
		case .custom:
			let quantity = number(amount, locale: locale)
			return String(localized: "\(quantity) \(customName(for: mapping, amount: amount, locale: locale))", locale: locale)
		}
	}

	static func compactFriendlyText(_ amount: Double, using mapping: Mapping, locale: Locale = .current, exactDraft: Bool = false) -> String {
		guard amount.isFinite, amount > 0, amount != amount.rounded(.towardZero) else {
			return text(amount, mode: .friendly, using: mapping, locale: locale, exactDraft: exactDraft)
		}
		guard let fraction = commonFraction(amount, locale: locale) else {
			return text(amount, mode: .friendly, using: mapping, locale: locale, exactDraft: exactDraft)
		}

		if mapping.friendlyUnit == .custom {
			return String(localized: "\(fraction) \(customName(for: mapping, amount: amount, locale: locale))", locale: locale)
		}

		// Keep the catalog’s plural and word order when replacing its displayed number.
		var phrase = pluralQuantity(amount, using: mapping, locale: locale)
		let renderedAmount = String(format: "%.15g", locale: locale, amount)
		guard let range = phrase.range(of: renderedAmount, options: .literal) else {
			return text(amount, mode: .friendly, using: mapping, locale: locale, exactDraft: exactDraft)
		}
		phrase.replaceSubrange(range, with: fraction)
		return phrase
	}

	private static func commonFraction(_ amount: Double, locale: Locale) -> String? {
		let whole = amount.rounded(.down)
		let remainder = amount - whole
		// Allow floating-point noise around common fractions while preserving deliberately rounded inputs.
		for denominator in [2, 3, 4, 6, 8, 12, 16] {
			let numerator = Int((remainder * Double(denominator)).rounded())
			guard numerator > 0, numerator < denominator,
				abs(remainder - Double(numerator) / Double(denominator)) <= 1e-9 else { continue }
			let fraction = String(localized: "\(numerator.formatted(.number.locale(locale)))/\(denominator.formatted(.number.locale(locale)))",
				locale: locale, comment: "A numerator and denominator in a fractional dose amount.")
			if whole == 0 { return fraction }
			return String(localized: "\(whole.formatted(.number.locale(locale))) \(fraction)", locale: locale,
				comment: "A whole dose amount followed by its remaining fraction.")
		}
		return nil
	}

	static func friendlyName(for mapping: Mapping, amount: Double, locale: Locale = .current) -> String {
		if mapping.friendlyUnit == .custom {
			return customName(for: mapping, amount: amount, locale: locale)
		}

		// Reuse the catalog’s plural rules. The amount field already shows the number,
		// so omit just that argument using the same localized format as the full phrase.
		var phrase = pluralQuantity(amount, using: mapping, locale: locale)
		let quantity = String(format: "%.15g", locale: locale, amount)
		if let range = phrase.range(of: quantity) {
			phrase.removeSubrange(range)
		}
		return phrase.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private static func customName(for mapping: Mapping, amount: Double, locale: Locale) -> String {
		(amount == 1 ? nil : mapping.customPlural) ?? mapping.customSingular ?? String(localized: "unit", locale: locale)
	}

	static func number(_ amount: Double, locale: Locale = .current) -> String {
		amount.formattedAmount(locale: locale)
	}

	private static func decimal(_ value: Double) -> Decimal? {
		guard value.isFinite, value > 0 else { return nil }
		return Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
	}

	private static func positiveDouble(_ value: Decimal) -> Double? {
		let result = NSDecimalNumber(decimal: value).doubleValue
		return result.isFinite && result > 0 ? result : nil
	}
}

extension ANFriendlyDoseConversion.MeasuredUnit {
	var symbol: String {
		switch self {
		case .milligram: String(localized: "mg")
		case .gram: String(localized: "g")
		case .microgram: String(localized: "µg")
		case .milliliter: String(localized: "mL")
		case .liter: String(localized: "L")
		case .ounce: String(localized: "oz (weight)")
		case .usFluidOunce: String(localized: "US fl oz")
		}
	}
}

extension ANFriendlyDoseConversion.FriendlyUnit {
	var pickerTitle: String {
		switch self {
		case .pill: String(localized: "Pill")
		case .capsule: String(localized: "Capsule")
		case .cup: String(localized: "Cup")
		case .shot: String(localized: "Shot")
		case .puff: String(localized: "Puff")
		case .patch: String(localized: "Patch")
		case .drop: String(localized: "Drop")
		case .spray: String(localized: "Spray")
		case .scoop: String(localized: "Scoop")
		case .application: String(localized: "Application")
		case .custom: String(localized: "Custom")
		}
	}
}
