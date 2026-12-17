import Foundation

/// Device-local opt-outs keyed by medication identity. Existing medications default to on.
struct MedicationReflectionPreferences: RawRepresentable {
	private var disabledMedicationIDs: Set<UUID>

	init() {
		disabledMedicationIDs = []
	}

	init?(rawValue: String) {
		guard let ids = [String](rawValue: rawValue) else { return nil }
		disabledMedicationIDs = Set(ids.compactMap(UUID.init(uuidString:)))
	}

	var rawValue: String {
		disabledMedicationIDs.map(\.uuidString).sorted().rawValue
	}

	func isEnabled(for medicationID: UUID?) -> Bool {
		guard let medicationID else { return false }
		return !disabledMedicationIDs.contains(medicationID)
	}

	mutating func setEnabled(_ isEnabled: Bool, for medicationID: UUID) {
		if isEnabled {
			disabledMedicationIDs.remove(medicationID)
		} else {
			disabledMedicationIDs.insert(medicationID)
		}
	}

	static func read(from defaults: UserDefaults) -> Self {
		defaults.string(forKey: UserDefaultsKeys.disabledMedicationReflectionIDs)
			.flatMap(Self.init(rawValue:)) ?? Self()
	}
}
