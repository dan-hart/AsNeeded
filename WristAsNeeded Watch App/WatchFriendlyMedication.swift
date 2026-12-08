import ANModelKit
import Foundation

extension WatchMedication {
	var friendlyDoseConversion: ANFriendlyDoseConversion? {
		friendlyConversionData.flatMap { try? JSONDecoder().decode(ANFriendlyDoseConversion.self, from: $0) }
	}

	var friendlyStoredUnit: ANUnitConcept? {
		friendlyStorageUnitIdentifier.flatMap(ANUnitConcept.init(rawValue:))
	}

	var friendlyQuickLogAccessibilityLabel: String {
		guard friendlyDoseConversion != nil, friendlyHasDefault != false else { return quickLogAccessibilityLabel }
		let quantity = doseText(prescribedDoseAmount ?? 1, unit: prescribedUnit ?? "dose")
		return String(localized: "Log Dose") + ", " + displayName + ", " + quantity
	}

	func doseText(_ amount: Double, unit rawValue: String, mode: DoseDisplayMode = .friendly) -> String {
		if friendlyHasDefault != false, let unit = ANUnitConcept(rawValue: rawValue),
			let text = FriendlyDoseConversionService.text(for: .init(amount: amount, unit: unit), mode: mode, using: friendlyDoseConversion) {
			return text
		}
		return Self.localizedAmount(amount, unit: rawValue)
	}

	func dosePayload(amount: Double, unit: String,
		conversion: ANFriendlyDoseConversion? = nil) -> [String: Any] {
		var payload: [String: Any] = [
			SharedPlatformContracts.WatchMessage.medicationId: id.uuidString,
			SharedPlatformContracts.WatchMessage.doseAmount: amount,
			SharedPlatformContracts.WatchMessage.doseUnit: unit,
			SharedPlatformContracts.WatchMessage.quantityConsumed: amount,
		]
		if let conversion, let data = try? JSONEncoder().encode(conversion) {
			payload[SharedPlatformContracts.WatchMessage.friendlyDoseConversion] = data
		}
		return payload
	}

	var quickDosePayload: [String: Any] {
		let unit = prescribedUnit ?? "dose"
		let mapping = friendlyHasDefault != false && unit == friendlyStoredUnit?.rawValue ? friendlyDoseConversion : nil
		return dosePayload(amount: prescribedDoseAmount ?? 1, unit: unit, conversion: mapping)
	}
}
