// MedicationDetailViewModel.swift
// View model for medication detail operations via DataStore.

import ANModelKit
import DHLoggingKit
import Foundation

@MainActor
final class MedicationDetailViewModel: ObservableObject {
	struct SavedEdit {
		let medication: ANMedicationConcept
		let refillStockFeedback: RefillStockFeedback?
	}

	struct RefillStockFeedback: Identifiable {
		let id = UUID()
		let previousQuantity: Double?
		let currentQuantity: Double
		let unit: ANUnitConcept?

		func message(displayUnit: ANUnitConcept? = nil) -> String {
			let unit = unit.map { displayUnit ?? $0 }
			let currentStock = unit?.localizedAmount(for: currentQuantity)
				?? String(localized: "\(currentQuantity.formattedAmount) (unit not set)")
			if let previousQuantity, let unit {
				let previousStock = unit.localizedAmount(for: previousQuantity)
				return String(localized: "Refill saved. Last known stock was \(previousStock). Stock after save was \(currentStock).")
			}
			return String(localized: "Refill saved. Previous stock unavailable. Stock after save was \(currentStock).")
		}
	}

    private let dataStore: DataStore
    private let logger = DHLogger(category: "MedicationDetailViewModel")
    private var activeDoseLogOperationID: UUID?

    @Published var isLoading = false
    @Published var errorMessage: String?

    init(dataStore: DataStore = .shared) {
        self.dataStore = dataStore
        logger.debug("MedicationDetailViewModel initialized")
    }

	func currentMedication(id: UUID) -> ANMedicationConcept? { dataStore.medications.first { $0.id == id } }

	func label(for id: UUID) -> MedicationLabelDetails? { dataStore.medicationLabel(for: id) }

	func saveEdit(updated medication: ANMedicationConcept, original: ANMedicationConcept?, label: MedicationLabelDetails? = nil) async -> SavedEdit? {
		let previous = currentMedication(id: medication.id)
		guard await save(updated: medication, original: original, label: label) else { return nil }

		guard let saved = currentMedication(id: medication.id) else {
			return SavedEdit(medication: medication, refillStockFeedback: nil)
		}
		guard let original, let refillDate = medication.lastRefillDate,
			refillDate != original.lastRefillDate, refillDate != previous?.lastRefillDate,
			refillDate == saved.lastRefillDate, let savedQuantity = saved.quantity, savedQuantity.isFinite else {
			return SavedEdit(medication: saved, refillStockFeedback: nil)
		}

		let previousQuantity = saved.prescribedUnit != nil && previous?.prescribedUnit == saved.prescribedUnit
			? previous?.quantity.flatMap { $0.isFinite ? $0 : nil }
			: nil
		return SavedEdit(medication: saved, refillStockFeedback: RefillStockFeedback(
			previousQuantity: previousQuantity,
			currentQuantity: savedQuantity,
			unit: saved.prescribedUnit
		))
	}

    @discardableResult
    func save(updated medication: ANMedicationConcept, original: ANMedicationConcept? = nil, label: MedicationLabelDetails? = nil) async -> Bool {
        logger.logMedicationOperation("Saving", id: medication.id)
        isLoading = true
        errorMessage = nil

        defer { isLoading = false }

        do {
            try await dataStore.updateMedication(medication, original: original, label: label)
            logger.logMedicationOperation("Successfully saved", id: medication.id)
			return true
        } catch {
            logger.logPrivacySafeError("Failed to save medication", error: error)
            errorMessage = String(localized: "Failed to save medication: \(error.localizedDescription)")
			return false
        }
    }

    func delete(_ medication: ANMedicationConcept) async {
        logger.logMedicationOperation("Deleting", id: medication.id)
        isLoading = true
        errorMessage = nil

        defer { isLoading = false }

        do {
            try await dataStore.deleteMedication(medication)
            logger.logMedicationOperation("Successfully deleted", id: medication.id)
        } catch {
            logger.logPrivacySafeError("Failed to delete medication", error: error)
            errorMessage = String(localized: "Failed to delete medication: \(error.localizedDescription)")
        }
    }

    func logDose(
        medication: ANMedicationConcept,
        dose: ANDoseConcept,
        event: ANEventConcept,
        source: String,
        operationID: UUID = UUID()
    ) async -> Bool {
        guard activeDoseLogOperationID == nil else {
            logger.warning("Ignored dose log while another operation is in flight: activeOperationID=\(activeDoseLogOperationID?.uuidString ?? "unknown"), newOperationID=\(operationID.uuidString)")
            return false
        }

        activeDoseLogOperationID = operationID
        defer { activeDoseLogOperationID = nil }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

		guard let medication = dataStore.medications.first(where: { $0.id == medication.id }) else {
			errorMessage = String(localized: "This medication is no longer available. Close this sheet and review your medications.")
			return false
		}
        let eventCountBefore = dataStore.events.count

		if event.scheduledSlotID != nil, event.medication?.dailySchedule != medication.dailySchedule {
			errorMessage = String(localized: "The schedule changed. Reopen the medication to review this dose.")
			return false
		}
        var eventToSave = event
        if eventToSave.medication?.id != medication.id {
            logger.warning("Correcting mismatched dose log medication: source=\(source), operationID=\(operationID.uuidString), eventHadDifferentMedication=true")
        }
        eventToSave.medication = medication
		eventToSave.dose = dose

        logger.logDoseOperation(
            "Starting",
            source: source,
            operationID: operationID,
            eventCountBefore: eventCountBefore,
            details: quantityDetails(quantityWasPresent: medication.quantity != nil)
        )

        do {
			try await dataStore.recordDose(eventToSave)
            logger.logDoseOperation(
                "Succeeded",
                source: source,
                operationID: operationID,
                eventCountBefore: eventCountBefore,
                eventCountAfter: dataStore.events.count
            )
            return true
        } catch {
            logger.error("Failed dose log: source=\(source), operationID=\(operationID.uuidString), errorType=\(DHLogger.privacySafeErrorType(error))")
            errorMessage = String(localized: "Failed to log dose: \(error.localizedDescription)")
            return false
        }
    }

    func log(event: ANEventConcept) async {
        logger.logEventOperation("Logging", eventType: event.eventType.rawValue, medicationId: event.medication?.id)
        isLoading = true
        errorMessage = nil

        defer { isLoading = false }

        do {
            try await dataStore.addEvent(event)
            logger.info("Successfully logged event record")
        } catch {
            logger.logPrivacySafeError("Failed to log event", error: error)
            errorMessage = String(localized: "Failed to log event: \(error.localizedDescription)")
        }
    }

    private func quantityDetails(quantityWasPresent: Bool) -> String {
        "quantityUpdated=\(quantityWasPresent)"
    }
}
