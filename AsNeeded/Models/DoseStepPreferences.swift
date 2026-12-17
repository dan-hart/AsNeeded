import Foundation

/// Device-local Log Dose controls. These preferences never change medication or dose records.
struct DoseStepPreferences: RawRepresentable, Equatable {
	static let initialStep: Double = 1
	static let presets: [Double] = [0.5, 1, 2]

	private(set) var fallback: Double = Self.initialStep
	private var overrides: [String: Double] = [:]

	private struct Stored: Codable {
		let fallback: Double
		let overrides: [String: Double]
	}

	init() {}

	init?(rawValue: String) {
		guard let saved = try? JSONDecoder().decode(Stored.self, from: Data(rawValue.utf8)) else { return nil }
		fallback = Self.validated(saved.fallback) ?? Self.initialStep
		overrides = saved.overrides.filter { Self.validated($0.value) != nil }
	}

	var rawValue: String {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		// String keys keep UUID overrides deterministic across encodes.
		guard let data = try? encoder.encode(Stored(fallback: fallback, overrides: overrides)) else { return "{}" }
		return String(decoding: data, as: UTF8.self)
	}

	/// Run after storage recovery, before the first editable screen. Never touch dose records.
	static func seedLegacySteps(for medicationIDs: [UUID], defaults: UserDefaults = .standard) {
		guard !defaults.bool(forKey: UserDefaultsKeys.didSeedLegacyDoseSteps) else { return }
		var preferences = defaults.string(forKey: UserDefaultsKeys.doseStepPreferences)
			.flatMap(Self.init(rawValue:)) ?? Self()
		for id in medicationIDs where preferences.override(for: id) == nil {
			preferences.setOverride(0.5, for: id)
		}
		// Persist the preferences first. If interrupted, repeating the seed preserves existing choices.
		defaults.set(preferences.rawValue, forKey: UserDefaultsKeys.doseStepPreferences)
		defaults.set(true, forKey: UserDefaultsKeys.didSeedLegacyDoseSteps)
	}

	func override(for medicationID: UUID) -> Double? { overrides[medicationID.uuidString] }

	func step(for medicationID: UUID) -> Double { override(for: medicationID) ?? fallback }

	mutating func setFallback(_ amount: Double) {
		if let amount = Self.validated(amount) { fallback = amount }
	}

	mutating func setOverride(_ amount: Double?, for medicationID: UUID) {
		if let amount {
			if let amount = Self.validated(amount) { overrides[medicationID.uuidString] = amount }
		} else {
			overrides.removeValue(forKey: medicationID.uuidString)
		}
	}

	static func validated(_ amount: Double) -> Double? {
		amount.isFinite && amount > 0 ? amount : nil
	}

	/// An editable dose preview must not round away a configured fine increment.
	static func needsExactDraft(_ step: Double) -> Bool {
		step != (step * 10).rounded() / 10
	}

	/// Use decimal addition to avoid turning a typed 0.2 plus 0.1 into 0.30000000000000004.
	static func adding(_ delta: Double, to amount: Double) -> Double? {
		let posix = Locale(identifier: "en_US_POSIX")
		guard amount.isFinite, delta.isFinite,
			let amountDecimal = Decimal(string: String(amount), locale: posix),
			let deltaDecimal = Decimal(string: String(delta), locale: posix) else { return nil }
		let result = NSDecimalNumber(decimal: amountDecimal + deltaDecimal).doubleValue
		return validated(result).flatMap { $0 != amount ? $0 : nil }
	}
}
