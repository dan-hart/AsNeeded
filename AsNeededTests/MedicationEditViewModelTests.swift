// MedicationEditViewModelTests.swift
// Comprehensive unit tests for MedicationEditViewModel

import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@Suite("MedicationEditViewModel Tests", .tags(.medication, .viewModel, .edit, .unit))
struct MedicationEditViewModelTests {
	@Test @MainActor func historyMaximumIsOptionalAndRequiresExplicitUnitReview() {
		let medication = ANMedicationConcept(clinicalName: "Sample A", prescribedUnit: .tablet,
			prescribedDoseAmount: 1, maximumDailyDoseAmount: 4, maximumDoseAmount: 2)
		let model = MedicationEditViewModel(medication: medication, locale: Locale(identifier: "en_US"))
		#expect(model.buildMedication().maximumDoseAmount == 2)
		model.selectPrescribedUnit(.capsule)
		#expect(model.requiresQuantityLimitReview)
		#expect(!model.isFormValid)
		#expect(model.maxDailyAmountText.isEmpty)
		#expect(model.maxDoseAmountText.isEmpty)
		model.restorePreviousUnit()
		#expect(model.buildMedication().maximumDailyDoseAmount == 4)
		#expect(model.buildMedication().maximumDoseAmount == 2)
		#expect(model.isFormValid)

		model.selectPrescribedUnit(.capsule)
		model.maxDoseAmountText = "1.5"
		model.confirmQuantityLimitReview()
		#expect(model.isFormValid)
		#expect(model.buildMedication().maximumDoseAmount == 1.5)
		#expect(model.buildMedication().maximumDailyDoseAmount == nil)
		model.maxDoseAmountText = "0"
		#expect(!model.isFormValid)
		model.maxDoseAmountText = ""
		#expect(model.buildMedication().maximumDoseAmount == nil)
	}

	@Test("Restoring the prior unit preserves edits to amount, stock, and name")
	@MainActor
	func restorePriorUnitPreservesOtherDraftFields() {
		let medication = ANMedicationConcept(clinicalName: "Medication", quantity: 3, prescribedUnit: .tablet, prescribedDoseAmount: 1)
		let viewModel = MedicationEditViewModel(medication: medication)
		viewModel.selectPrescribedUnit(.capsule)
		viewModel.selectPrescribedUnit(.capsule) // A repeated selection leaves the restore action available.
		viewModel.nickname = "Edited Name"
		viewModel.quantityText = "12"
		viewModel.prescribedDoseText = "2"
		viewModel.maxDailyAmountText = "6"
		viewModel.maxDoseAmountText = "3"
		#expect(viewModel.canRestorePreviousUnit)

		viewModel.restorePreviousUnit()
		#expect(viewModel.prescribedUnit == .tablet)
		#expect(viewModel.nickname == "Edited Name")
		#expect(viewModel.quantityText == "12")
		#expect(viewModel.prescribedDoseText == "2")
		#expect(viewModel.maxDailyAmountText.isEmpty)
		#expect(viewModel.maxDoseAmountText.isEmpty)
		#expect(!viewModel.canRestorePreviousUnit)
		#expect(viewModel.originalMedication?.quantity == 3)
	}

	@Test @MainActor func reselectingAUnitRestoresItsOwnQuantityLimits() {
		let medication = ANMedicationConcept(clinicalName: "Sample A", prescribedUnit: .tablet,
			prescribedDoseAmount: 1, maximumDailyDoseAmount: 4, maximumDoseAmount: 2)
		let model = MedicationEditViewModel(medication: medication, locale: Locale(identifier: "en_US"))
		model.selectPrescribedUnit(.capsule)
		model.maxDoseAmountText = "3"
		model.selectPrescribedUnit(.milliliter)
		#expect(model.maxDoseAmountText.isEmpty)
		#expect(model.requiresQuantityLimitReview)
		model.selectPrescribedUnit(.tablet)
		#expect(!model.requiresQuantityLimitReview)
		#expect(model.buildMedication().maximumDailyDoseAmount == 4)
		#expect(model.buildMedication().maximumDoseAmount == 2)

		model.selectPrescribedUnit(.capsule)
		#expect(model.requiresQuantityLimitReview)
		#expect(model.buildMedication().maximumDoseAmount == 3)
	}

	@Test("Unit restoration returns to the preceding draft selection, including no unit")
	@MainActor
	func restorePreviousOptionalDraftUnit() {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.selectPrescribedUnit(.tablet)
		viewModel.selectPrescribedUnit(.capsule)
		viewModel.restorePreviousUnit()
		#expect(viewModel.prescribedUnit == .tablet)
		viewModel.selectPrescribedUnit(nil)
		viewModel.selectPrescribedUnit(.milliliter)
		viewModel.prescribedDoseText = "9"
		viewModel.restorePreviousUnit()
		#expect(viewModel.prescribedUnit == nil)
		#expect(viewModel.prescribedDoseText == "9")
		#expect(!viewModel.isFormValid)
	}

	@Test("Stock inputs reject invalid, negative and nonfinite numbers", arguments: ["word", "-1", "nan", "inf", "1e999"])
	@MainActor
	func invalidStockInputs(value: String) {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.quantityText = value
		#expect(!viewModel.isFormValid)
		#expect(viewModel.stockValidationMessage?.contains("Current stock") == true)
		viewModel.quantityText = ""
		viewModel.initialQuantityText = value
		#expect(!viewModel.isFormValid)
		#expect(viewModel.stockValidationMessage?.contains("Refill quantity") == true)
	}

	@Test("Stock stays optional and accepts finite fractional or large quantities", arguments: ["", "  ", "0", "0.25", "1e30"])
	@MainActor
	func validStockInputs(value: String) {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.quantityText = value
		viewModel.initialQuantityText = value
		#expect(viewModel.isFormValid)
	}

	@Test("Dose timing rejects invalid and nonfinite values", arguments: ["0", "-1", "nan", "inf", "word"])
	@MainActor
	func invalidDoseTiming(value: String) {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.minimumHoursBetweenDosesText = value
		#expect(!viewModel.isFormValid)
	}

	@Test("Rolling maximum requires a prescribed dose and unit")
	@MainActor
	func rollingMaximumRequiresDose() {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.maxDailyAmountText = "4"
		#expect(!viewModel.isFormValid)
		viewModel.prescribedDoseText = "5"
		viewModel.prescribedUnit = .tablet
		#expect(!viewModel.isFormValid)
		viewModel.prescribedDoseText = "2"
		#expect(viewModel.isFormValid)
	}

	@Test("Editing stores limits in the medication and preserves RxNorm metadata")
	@MainActor
	func editPreservesMetadataAndStoresLimits() {
		var original = ANMedicationConcept(clinicalName: "Medication")
		original.rxNormCode = "12345"
		original.symbolInfo = ANSymbolInfo(name: "pills", minimumVersion: "16.0", fallbackName: "circle")
		let viewModel = MedicationEditViewModel(medication: original)
		viewModel.minimumHoursBetweenDosesText = "4"
		viewModel.maxDailyAmountText = "8"
		viewModel.nextDoseNotificationEnabled = true
		let updated = viewModel.buildMedication()
		#expect(updated.rxNormCode == original.rxNormCode)
		#expect(updated.symbolInfo == original.symbolInfo)
		#expect(updated.minimumHoursBetweenDoses == 4)
		#expect(updated.maximumDailyDoseAmount == 8)
		#expect(updated.nextDoseNotificationEnabled == true)
	}

	@Test("Rolling maximum rejects invalid and nonfinite values", arguments: ["0", "-1", "nan", "inf", "word"])
	@MainActor
	func invalidRollingMaximum(value: String) {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.prescribedDoseText = "1"
		viewModel.prescribedUnit = .tablet
		viewModel.maxDailyAmountText = value
		#expect(!viewModel.isFormValid)
	}

	@Test("Nonfinite prescribed amounts cannot be saved", arguments: ["nan", "inf"])
	@MainActor
	func nonfinitePrescribedAmount(value: String) {
		let viewModel = MedicationEditViewModel(medication: nil)
		viewModel.clinicalName = "Medication"
		viewModel.prescribedDoseText = value
		viewModel.prescribedUnit = .tablet
		#expect(!viewModel.isFormValid)
		#expect(viewModel.buildMedication().prescribedDoseAmount == nil)
	}

	@Test("Model limits override legacy profile values and can be removed")
	@MainActor
	func modelLimitsTakePrecedenceAndCanBeRemoved() {
		let locale = Locale(identifier: "fr_FR")
		let defaults = UserDefaults(suiteName: "MedicationLimitPrecedence.\(UUID().uuidString)") ?? .standard
		let store = MedicationSafetyProfileStore(defaults: defaults)
		var medication = ANMedicationConcept(clinicalName: "Medication")
		medication.minimumHoursBetweenDoses = 6
		medication.maximumDailyDoseAmount = 10
		store.save(MedicationSafetyProfile(minimumHoursBetweenDoses: 4, maxDailyAmount: 8), for: medication.id)
		let viewModel = MedicationEditViewModel(medication: medication, safetyProfileStore: store, locale: locale)
		#expect(DoseAmountInput.value(from: viewModel.minimumHoursBetweenDosesText, locale: locale) == 6)
		#expect(DoseAmountInput.value(from: viewModel.maxDailyAmountText, locale: locale) == 10)
		#expect(!viewModel.nextDoseNotificationEnabled)
		viewModel.minimumHoursBetweenDosesText = ""
		viewModel.maxDailyAmountText = ""
		#expect(viewModel.buildMedication().minimumHoursBetweenDoses == nil)
		#expect(viewModel.buildMedication().maximumDailyDoseAmount == nil)
	}

	@Test("Failed medication persistence leaves the existing safety profile intact")
	@MainActor
	func failedSavePreservesSafetyProfile() async {
		let defaults = UserDefaults(suiteName: "MedicationEditFailedSave.\(UUID().uuidString)") ?? .standard
		let profiles = MedicationSafetyProfileStore(defaults: defaults)
		let medication = ANMedicationConcept(clinicalName: "Medication")
		let original = MedicationSafetyProfile(minimumHoursBetweenDoses: 4, cautionHoursBetweenDoses: 6, maxDailyAmount: 8)
		profiles.save(original, for: medication.id)
		let viewModel = MedicationEditViewModel(medication: medication, safetyProfileStore: profiles)
		viewModel.maxDailyAmountText = ""
		viewModel.labelIntervalUpperHoursText = "10"
		let saved = await viewModel.saveMedication { _ in false }
		#expect(!saved)
		#expect(profiles.profile(for: medication.id) == original)
	}

	@Test("Successful medication persistence precedes non-dose profile updates")
	@MainActor
	func successfulSaveOrdersProfileUpdateAfterMedication() async {
		let defaults = UserDefaults(suiteName: "MedicationEditSuccessfulSave.\(UUID().uuidString)") ?? .standard
		let profiles = MedicationSafetyProfileStore(defaults: defaults)
		let medication = ANMedicationConcept(clinicalName: "Medication", prescribedUnit: .tablet, prescribedDoseAmount: 1)
		let original = MedicationSafetyProfile(minimumHoursBetweenDoses: 4, cautionHoursBetweenDoses: 6, maxDailyAmount: 8)
		profiles.save(original, for: medication.id)
		let viewModel = MedicationEditViewModel(medication: medication, safetyProfileStore: profiles)
		viewModel.labelIntervalUpperHoursText = "10"
		let saved = await viewModel.saveMedication { updated in
			#expect(profiles.profile(for: medication.id) == original)
			#expect(updated.minimumHoursBetweenDoses == 4)
			#expect(updated.maximumDailyDoseAmount == 8)
			viewModel.labelIntervalUpperHoursText = "12"
			return true
		}
		#expect(saved)
		#expect(profiles.profile(for: medication.id).minimumHoursBetweenDoses == nil)
		#expect(profiles.profile(for: medication.id).maxDailyAmount == nil)
		#expect(profiles.profile(for: medication.id).labelIntervalUpperHours == 10)
		#expect(profiles.profile(for: medication.id).cautionHoursBetweenDoses == 6)
	}

    // MARK: - Initialization Tests
    @Test("Initialize with nil medication creates new medication")
    @MainActor
    func initWithNilMedication() {
        let viewModel = MedicationEditViewModel(medication: nil)

        #expect(viewModel.clinicalName == "")
        #expect(viewModel.nickname == "")
        #expect(viewModel.initialQuantityText == "")
        #expect(viewModel.quantityText == "")
        #expect(viewModel.prescribedDoseText == "")
        #expect(viewModel.prescribedUnit == nil)
        #expect(viewModel.lastRefillDate == nil)
        #expect(viewModel.nextRefillDate == nil)
    }

    @Test("Initialize with existing medication populates fields")
    @MainActor
    func initWithExistingMedication() {
        let locale = Locale(identifier: "fr_FR")
        let lastRefill = Date().addingTimeInterval(-86400 * 7) // 7 days ago
        let nextRefill = Date().addingTimeInterval(86400 * 23) // 23 days from now

        let medication = ANMedicationConcept(
            clinicalName: "Ibuprofen",
            nickname: "Pain Relief",
            quantity: 100,
            initialQuantity: 200,
            lastRefillDate: lastRefill,
            nextRefillDate: nextRefill,
            prescribedUnit: ANUnitConcept.milligram,
            prescribedDoseAmount: 200
        )

        let viewModel = MedicationEditViewModel(medication: medication, locale: locale)

        #expect(viewModel.clinicalName == "Ibuprofen")
        #expect(viewModel.nickname == "Pain Relief")
        #expect(DoseAmountInput.value(from: viewModel.initialQuantityText, locale: locale) == 200)
        #expect(DoseAmountInput.value(from: viewModel.quantityText, locale: locale) == 100)
        #expect(DoseAmountInput.value(from: viewModel.prescribedDoseText, locale: locale) == 200)
        #expect(viewModel.prescribedUnit == ANUnitConcept.milligram)
        #expect(viewModel.lastRefillDate == lastRefill)
        #expect(viewModel.nextRefillDate == nextRefill)

        let saved = viewModel.buildMedication()
        #expect(saved.id == medication.id)
        #expect(saved.prescribedDoseAmount == medication.prescribedDoseAmount)
        #expect(saved.quantity == medication.quantity)
        #expect(saved.initialQuantity == medication.initialQuantity)
    }

    // MARK: - Form Validation Tests
    @Test("Form valid with minimal required fields")
    @MainActor
    func formValidMinimal() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Aspirin"

        #expect(viewModel.isFormValid == true)
    }

    @Test("Form invalid with empty clinical name")
    @MainActor
    func formInvalidEmptyName() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = ""

        #expect(viewModel.isFormValid == false)

        // Also test with whitespace only
        viewModel.clinicalName = "   "
        #expect(viewModel.isFormValid == false)
    }

    @Test("Form valid with dose and unit")
    @MainActor
    func formValidWithDose() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "100"
        viewModel.prescribedUnit = .milligram

        #expect(viewModel.isFormValid == true)
    }

    @Test("Form invalid with dose but no unit")
    @MainActor
    func formInvalidDoseNoUnit() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "100"
        viewModel.prescribedUnit = nil

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with unit but no dose")
    @MainActor
    func formInvalidUnitNoDose() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = ""
        viewModel.prescribedUnit = .milligram

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with negative dose")
    @MainActor
    func formInvalidNegativeDose() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "-10"
        viewModel.prescribedUnit = .milligram

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with zero dose")
    @MainActor
    func formInvalidZeroDose() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "0"
        viewModel.prescribedUnit = .milligram

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with non-numeric dose")
    @MainActor
    func formInvalidNonNumericDose() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "abc"
        viewModel.prescribedUnit = .milligram

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with future last refill date")
    @MainActor
    func formInvalidFutureLastRefill() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.lastRefillDate = Date().addingTimeInterval(86400) // Tomorrow

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form invalid with past next refill date")
    @MainActor
    func formInvalidPastNextRefill() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.nextRefillDate = Calendar.current.date(byAdding: .day, value: -2, to: Date()) // 2 days ago

        #expect(viewModel.isFormValid == false)
    }

    @Test("Form valid with today as next refill date")
    @MainActor
    func formValidTodayNextRefill() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.nextRefillDate = Calendar.current.startOfDay(for: Date()) // Today

        #expect(viewModel.isFormValid == true)
    }

    // MARK: - Build Medication Tests
    @Test("Build medication with all fields")
    @MainActor
    func buildMedicationAllFields() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "  Ibuprofen  " // With whitespace
        viewModel.nickname = "  Pain Relief  "
        viewModel.quantityText = "100"
        viewModel.prescribedDoseText = "200"
        viewModel.prescribedUnit = .milligram

        let lastRefill = Date().addingTimeInterval(-86400)
        let nextRefill = Date().addingTimeInterval(86400)
        viewModel.lastRefillDate = lastRefill
        viewModel.nextRefillDate = nextRefill

        let medication = viewModel.buildMedication()

        #expect(medication.clinicalName == "Ibuprofen") // Trimmed
        #expect(medication.nickname == "Pain Relief") // Trimmed
        #expect(medication.quantity == 100)
        #expect(medication.prescribedDoseAmount == 200)
        #expect(medication.prescribedUnit == .milligram)
        #expect(medication.lastRefillDate == lastRefill)
        #expect(medication.nextRefillDate == nextRefill)
    }

    @Test("Build medication with minimal fields")
    @MainActor
    func buildMedicationMinimalFields() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Aspirin"

        let medication = viewModel.buildMedication()

        #expect(medication.clinicalName == "Aspirin")
        #expect(medication.nickname == "")
        #expect(medication.quantity == nil)
        #expect(medication.prescribedDoseAmount == nil)
        #expect(medication.prescribedUnit == nil)
    }

    @Test("Build medication preserves existing ID when editing")
    @MainActor
    func buildMedicationPreservesID() {
        let existingMedication = ANMedicationConcept(clinicalName: "Original")
        let originalID = existingMedication.id

        let viewModel = MedicationEditViewModel(medication: existingMedication)
        viewModel.clinicalName = "Updated"

        let updatedMedication = viewModel.buildMedication()

        #expect(updatedMedication.id == originalID)
        #expect(updatedMedication.clinicalName == "Updated")
    }

    @Test("Build medication creates new ID when adding")
    @MainActor
    func buildMedicationNewID() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "New Medication"

        let medication = viewModel.buildMedication()

        #expect(medication.id != UUID()) // Should have a valid UUID
        #expect(medication.clinicalName == "New Medication")
    }

    @Test("Build medication handles invalid quantity")
    @MainActor
    func buildMedicationInvalidQuantity() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.quantityText = "invalid"

        let medication = viewModel.buildMedication()

        #expect(medication.quantity == nil)
    }

    @Test("Build medication handles negative quantity")
    @MainActor
    func buildMedicationNegativeQuantity() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.quantityText = "-50"

        let medication = viewModel.buildMedication()

        #expect(medication.quantity == -50) // Note: The model allows negative quantities
    }

    @Test("Build medication ignores unit when dose is invalid")
    @MainActor
    func buildMedicationInvalidDoseIgnoresUnit() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.prescribedDoseText = "invalid"
        viewModel.prescribedUnit = .milligram

        let medication = viewModel.buildMedication()

        #expect(medication.prescribedDoseAmount == nil)
        #expect(medication.prescribedUnit == nil) // Unit is ignored when dose is invalid
    }

    @Test("Initialize with stored safety profile populates guidance fields")
    @MainActor
    func initWithStoredSafetyProfile() {
        let locale = Locale(identifier: "fr_FR")
        let defaults = UserDefaults(suiteName: "MedicationEditViewModelTests.\(UUID().uuidString)") ?? .standard
        let profileStore = MedicationSafetyProfileStore(defaults: defaults)
        let medication = ANMedicationConcept(clinicalName: "Tracked Medication")

        profileStore.save(
            MedicationSafetyProfile(
                minimumHoursBetweenDoses: 4,
                cautionHoursBetweenDoses: 6,
                maxDailyAmount: 8,
                duplicateDoseWindowMinutes: 45,
                lowStockThreshold: 10,
                refillLeadDays: 7
            ),
            for: medication.id
        )

        let viewModel = MedicationEditViewModel(medication: medication, safetyProfileStore: profileStore, locale: locale)

        #expect(DoseAmountInput.value(from: viewModel.minimumHoursBetweenDosesText, locale: locale) == 4)
        #expect(viewModel.labelIntervalUpperHoursText.isEmpty) // Legacy caution is not a label direction.
        #expect(DoseAmountInput.value(from: viewModel.maxDailyAmountText, locale: locale) == 8)
        #expect(viewModel.duplicateDoseWindowMinutes == 45)
        #expect(DoseAmountInput.value(from: viewModel.lowStockThresholdText, locale: locale) == 10)
        #expect(viewModel.refillLeadDays == 7)
    }

    @Test("Build safety profile normalizes empty values")
    @MainActor
    func buildSafetyProfileNormalizesEmptyValues() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.minimumHoursBetweenDosesText = " 4 "
        viewModel.labelIntervalUpperHoursText = ""
        viewModel.maxDailyAmountText = "8"
        viewModel.lowStockThresholdText = " "
        viewModel.duplicateDoseWindowMinutes = 35
        viewModel.refillLeadDays = 6

        let profile = viewModel.buildSafetyProfile()

        #expect(profile.minimumHoursBetweenDoses == nil)
        #expect(profile.cautionHoursBetweenDoses == nil)
        #expect(profile.maxDailyAmount == nil)
        #expect(profile.lowStockThreshold == nil)
        #expect(profile.duplicateDoseWindowMinutes == 35)
        #expect(profile.refillLeadDays == 6)
    }

	@Test("Label directions use the selected unit and round-trip the optional upper end")
	@MainActor
	func liquidLabelDirections() async throws {
		let preferences = try IsolatedTestPreferences()
		let profiles = MedicationSafetyProfileStore(defaults: preferences.defaults)
		let locale = Locale(identifier: "en_US")
		let med = ANMedicationConcept(clinicalName: "Synthetic liquid", prescribedUnit: .milliliter,
			prescribedDoseAmount: 2.5, minimumHoursBetweenDoses: 4, maximumDailyDoseAmount: 12)
		let draft = MedicationEditViewModel(medication: med, safetyProfileStore: profiles, locale: locale)
		draft.labelIntervalUpperHoursText = "3"
		#expect(!draft.isFormValid)
		draft.labelIntervalUpperHoursText = "6"
		#expect(draft.isFormValid)
		#expect(draft.doseDirectionsPreview.count == 3)
		#expect(draft.doseDirectionsPreview.contains("Label interval: 4–6 hours"))
		#expect(draft.doseDirectionsPreview.last?.contains("12 mL") == true)
		let stored = draft.buildMedication()
		#expect(await draft.saveMedication { _ in true })
		let reopenedProfiles = MedicationSafetyProfileStore(defaults: preferences.defaults)
		let reopened = MedicationEditViewModel(medication: stored, safetyProfileStore: reopenedProfiles, locale: locale)
		#expect(reopened.labelIntervalUpperHoursText == "6")
		#expect(stored.minimumHoursBetweenDoses == 4)
		#expect(stored.prescribedUnit == .milliliter)
	}

    // MARK: - Edge Cases
    @Test("Whitespace trimming in all text fields")
    @MainActor
    func whitespaceTrimming() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "\n\t Medication \n\t"
        viewModel.nickname = "  Nickname  "
        viewModel.quantityText = "  100  "
        viewModel.prescribedDoseText = "  200  "
        viewModel.prescribedUnit = .milligram

        let medication = viewModel.buildMedication()

        #expect(medication.clinicalName == "Medication")
        #expect(medication.nickname == "Nickname")
        #expect(medication.quantity == 100)
        #expect(medication.prescribedDoseAmount == 200)
    }

    @Test("Empty nickname becomes empty string not nil")
    @MainActor
    func emptyNickname() {
        let viewModel = MedicationEditViewModel(medication: nil)
        viewModel.clinicalName = "Medication"
        viewModel.nickname = ""

        let medication = viewModel.buildMedication()

        #expect(medication.nickname == "")
    }

    // MARK: - Performance Tests
	@Test("Medication edits parse localized dose, stock and limits without changing their values")
	@MainActor
	func localizedMedicationEdit() {
		let viewModel = MedicationEditViewModel(medication: nil, locale: Locale(identifier: "fr_FR"))
		viewModel.clinicalName = "Medication"
		viewModel.prescribedUnit = .tablet
		viewModel.prescribedDoseText = "0,25"
		viewModel.quantityText = "10,5"
		viewModel.initialQuantityText = "20,5"
		viewModel.minimumHoursBetweenDosesText = "1,5"
		viewModel.maxDailyAmountText = "2,5"
		#expect(viewModel.isFormValid)
		let medication = viewModel.buildMedication()
		#expect(medication.prescribedDoseAmount == 0.25)
		#expect(medication.quantity == 10.5)
		#expect(medication.initialQuantity == 20.5)
		#expect(medication.minimumHoursBetweenDoses == 1.5)
		#expect(medication.maximumDailyDoseAmount == 2.5)
	}

	@Test("Opening and saving a localized edit preserves dose precision and medication identity")
	@MainActor
	func localizedEditRoundTrip() {
		var original = ANMedicationConcept(clinicalName: "Medication")
		original.prescribedDoseAmount = 0.12345678901234566
		original.prescribedUnit = .tablet
		original.quantity = 123456.78901234567
		let viewModel = MedicationEditViewModel(medication: original, locale: Locale(identifier: "ar_EG"))
		#expect(viewModel.isFormValid)
		let edited = viewModel.buildMedication()
		#expect(edited.id == original.id)
		#expect(edited.prescribedDoseAmount == original.prescribedDoseAmount)
		#expect(edited.prescribedUnit == original.prescribedUnit)
		#expect(edited.quantity == original.quantity)
	}
}
