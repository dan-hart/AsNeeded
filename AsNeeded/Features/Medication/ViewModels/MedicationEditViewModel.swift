// MedicationEditViewModel.swift
// View model for MedicationEditView: handles RxNorm suggestions, validation, and model building.

import ANModelKit
import Foundation
import SwiftUI

// Removed RxNorm search; VM now only handles form + validation.

@MainActor
final class MedicationEditViewModel: ObservableObject {
	// The presenting view owns this session so adaptive sheet rehosting keeps the draft.
	@MainActor
	final class Session: ObservableObject {
		private var medicationID: UUID?
		private var retainedDraft: MedicationEditViewModel?

		func draft(for medication: ANMedicationConcept?, medications: [ANMedicationConcept] = [], label: MedicationLabelDetails? = nil) -> MedicationEditViewModel {
			if let retainedDraft, medicationID == medication?.id { return retainedDraft }
			let draft = MedicationEditViewModel(medication: medication, medications: medications)
			if let label, let medication {
				draft.checkedLabel = .init(name: medication.clinicalName, details: label)
			}
			medicationID = medication?.id
			retainedDraft = draft
			return draft
		}

		func reset() {
			retainedDraft = nil
			medicationID = nil
		}
	}

	private struct UnitChange {
		let previousUnit: ANUnitConcept?
	}

	private struct QuantityLimitDraft {
		let daily: String
		let single: String
		let requiresReview: Bool

		var hasLimits: Bool {
			!daily.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
				!single.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
	}

	private var unitChange: UnitChange?
	private var quantityLimitDrafts: [ANUnitConcept?: QuantityLimitDraft] = [:]
	var originalDraft: [String]?
	@Published private(set) var isSaving = false
	@Published var showingSaveError = false
	// The editor owns these values across changes to presentation and appearance.
	@Published var dailySchedule: DailyPlan?
	@Published var scheduleDraft = DailyScheduleDraft()
	@Published var presentingSchedule = false
	@Published var scheduleItem: ScheduleItem?

	var scheduleConflict: String? {
		guard let plan = dailySchedule else { return nil }
		if let prescribedUnit, prescribedUnit != plan.unit {
			return String(localized: "The scheduled doses and the default dose must use the same unit.")
		}
		if tracksUnspecifiedStock, prescribedUnit == nil, plan.unit != .unit {
			return String(localized: "Set a matching dose unit before tracking stock with this schedule.")
		}
		if let limit = DoseAmountInput.decimalValue(from: maxDoseAmountText),
			plan.slots.contains(where: { $0.amount > limit }) {
			return String(localized: "A scheduled dose exceeds the maximum per dose. Check your directions.")
		}
		if let limit = DoseAmountInput.decimalValue(from: maxDailyAmountText), plan.dailyTotal > limit {
			return String(localized: "The schedule exceeds the maximum in 24 hours. Check your directions.")
		}
		if let hours = normalizedNumber(from: minimumHoursBetweenDosesText), let first = plan.slots.first {
			let minutes = plan.slots.map(\.minuteOfDay) + [first.minuteOfDay + 1440]
			if zip(minutes, minutes.dropFirst()).contains(where: { Double($1 - $0) < hours * 60 }) {
				return String(localized: "The schedule conflicts with the minimum time between doses. Check overnight spacing too.")
			}
		}
		return nil
	}

	@Published var presentingDirections = false
	@Published var directionsText = ""
	@Published var reviewingDirections = false
	@Published var checkedDirections: Set<String> = []
	@Published var appliedDirections: DirectionSuggestion?

	func clearDirectionsReview() {
		directionsText = ""
		reviewingDirections = false
		checkedDirections.removeAll()
	}
	// Form fields
	@Published private(set) var checkedLabel: MedicationLabelReview.Checked?
	var label: MedicationLabelDetails? { checkedLabel?.details }
	@Published var clinicalName: String

	func applyLabel(_ checked: MedicationLabelReview.Checked) {
		checkedLabel = checked
		clinicalName = checked.name
	}
	@Published var nickname: String
	@Published var initialQuantityText: String
	@Published var quantityText: String
	@Published var lastRefillDate: Date?
	@Published var nextRefillDate: Date?
	@Published var prescribedDoseText: String
	@Published var prescribedUnit: ANUnitConcept?
	@Published var displayColorHex: String?
	@Published var displaySymbol: String?
	@Published var isArchived: Bool
	@Published var nextDoseNotificationEnabled: Bool
	@Published var minimumHoursBetweenDosesText: String
	@Published var labelIntervalUpperHoursText: String
	@Published var maxDailyAmountText: String
	@Published var maxDoseAmountText: String
	@Published private(set) var requiresQuantityLimitReview = false
	@Published var lowStockThresholdText: String
	@Published var duplicateDoseWindowMinutes: Int
	@Published var refillLeadDays: Int
	@Published var friendlyUnit: ANFriendlyDoseConversion.FriendlyUnit?
	@Published var friendlyMeasuredUnit: ANFriendlyDoseConversion.MeasuredUnit
	@Published var friendlyMeasuredAmount: String
	@Published var friendlySingular: String
	@Published var friendlyPlural: String
	@Published var friendlyLinkedUnit: ANUnitConcept?

	// Editing existing or adding new
	let originalMedication: ANMedicationConcept?
	private let safetyProfileStore: MedicationSafetyProfileStore
	private let locale: Locale
	private let legacyCautionHours: Double?

	init(
		medication: ANMedicationConcept?,
		medications: [ANMedicationConcept] = [],
		safetyProfileStore: MedicationSafetyProfileStore = .shared,
		locale: Locale = .current
	) {
		self.safetyProfileStore = safetyProfileStore
		self.locale = locale
		originalMedication = medication
		dailySchedule = medication?.dailySchedule
		let mapping = medication?.friendlyDoseConversion
		friendlyUnit = mapping?.friendlyUnit
		friendlyMeasuredUnit = mapping?.measuredUnit ?? .milligram
		friendlyMeasuredAmount = mapping.map { DoseAmountInput.text(for: $0.measuredAmount, locale: locale) } ?? ""
		friendlySingular = mapping?.customSingular ?? ""
		friendlyPlural = mapping?.customPlural ?? ""
		friendlyLinkedUnit = mapping?.linkedCountUnit
		clinicalName = medication?.clinicalName ?? ""
		nickname = medication?.nickname ?? ""
		initialQuantityText = medication?.initialQuantity.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		quantityText = medication?.quantity.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		// Set dates from existing medication or nil for new medication
		if let medication = medication {
			lastRefillDate = medication.lastRefillDate
			nextRefillDate = medication.nextRefillDate
		} else {
			lastRefillDate = nil
			nextRefillDate = nil
		}
		prescribedDoseText = medication?.prescribedDoseAmount.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		prescribedUnit = medication?.prescribedUnit
		if let medication {
			displayColorHex = medication.displayColorHex
			displaySymbol = medication.symbolInfo?.name
		} else {
			let suggestion = MedicationAppearanceSuggestion(medications: medications)
			displayColorHex = suggestion.colorHex
			displaySymbol = suggestion.symbol
		}
		isArchived = medication?.isArchived ?? false

		let safetyProfile = medication.map { safetyProfileStore.profile(for: $0.id) } ?? .empty
		nextDoseNotificationEnabled = medication?.nextDoseNotificationEnabled ?? false
		minimumHoursBetweenDosesText = (medication?.minimumHoursBetweenDoses ?? safetyProfile.minimumHoursBetweenDoses).map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		legacyCautionHours = safetyProfile.cautionHoursBetweenDoses
		labelIntervalUpperHoursText = safetyProfile.labelIntervalUpperHours.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		maxDailyAmountText = (medication?.maximumDailyDoseAmount ?? safetyProfile.maxDailyAmount).map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		maxDoseAmountText = medication?.maximumDoseAmount.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		lowStockThresholdText = safetyProfile.lowStockThreshold.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
		duplicateDoseWindowMinutes = safetyProfile.duplicateDoseWindowMinutes
		refillLeadDays = safetyProfile.refillLeadDays
	}

	var canRestorePreviousUnit: Bool { unitChange != nil }

	func selectPrescribedUnit(_ unit: ANUnitConcept?) {
		guard unit != prescribedUnit else { return }
		let previous = QuantityLimitDraft(daily: maxDailyAmountText, single: maxDoseAmountText,
			requiresReview: requiresQuantityLimitReview)
		quantityLimitDrafts[prescribedUnit] = previous
		unitChange = UnitChange(previousUnit: prescribedUnit)
		let next = quantityLimitDrafts[unit] ?? QuantityLimitDraft(daily: "", single: "",
			requiresReview: previous.hasLimits || previous.requiresReview)
		maxDailyAmountText = next.daily
		maxDoseAmountText = next.single
		requiresQuantityLimitReview = next.requiresReview
		prescribedUnit = unit
	}

	func restorePreviousUnit() {
		guard let unitChange else { return }
		selectPrescribedUnit(unitChange.previousUnit)
		self.unitChange = nil
	}

	func confirmQuantityLimitReview() {
		requiresQuantityLimitReview = false
	}

	// Computed property for display color
	var displayColor: Color {
		if let hex = displayColorHex, let color = Color(hex: hex) {
			return color
		}
		return .accent
	}

	var isFormValid: Bool {
		if let checkedLabel, checkedLabel.name != clinicalName || !checkedLabel.details.isValid { return false }
		guard scheduleConflict == nil else { return false }
		let nameOK = !clinicalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		let doseText = prescribedDoseText.trimmingCharacters(in: .whitespacesAndNewlines)

		// Validate date logic: last refill can't be future, next refill can't be past
		if let lastRefill = lastRefillDate, lastRefill > Date() {
			return false // Last refill date cannot be in the future
		}
		if let nextRefill = nextRefillDate, nextRefill < Calendar.current.startOfDay(for: Date()) {
			return false // Next refill date cannot be in the past (allowing today)
		}

		guard !requiresQuantityLimitReview, stockValidationMessage == nil, doseLimitValidationMessage == nil, friendlyValidationMessage == nil else { return false }
		if doseText.isEmpty && prescribedUnit == nil { return nameOK }
		guard let amount = DoseAmountInput.value(from: doseText, locale: locale), amount.isFinite, amount > 0 else { return false }
		return nameOK && prescribedUnit != nil
	}

	var stockValidationMessage: String? {
		for (text, label) in [
			(quantityText, String(localized: "Current stock")),
			(initialQuantityText, String(localized: "Refill quantity"))
		] {
			let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmed.isEmpty else { continue }
			guard let value = DoseAmountInput.value(from: trimmed, locale: locale), value.isFinite, value >= 0 else {
				return String(localized: "\(label) must be zero or a positive, finite number. Leave it blank if unknown.")
			}
		}
		return nil
	}

	var doseLimitValidationMessage: String? {
		for (text, label) in [
			(minimumHoursBetweenDosesText, String(localized: "Minimum hours between doses")),
			(maxDailyAmountText, String(localized: "Maximum amount in 24 hours")),
			(maxDoseAmountText, String(localized: "Maximum amount per dose"))
		] {
			if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
			   normalizedNumber(from: text) == nil {
				return String(localized: "\(label) must be a positive, finite number.")
			}
		}
		if !labelIntervalUpperHoursText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			guard let minimum = normalizedNumber(from: minimumHoursBetweenDosesText),
				let upper = normalizedNumber(from: labelIntervalUpperHoursText), upper >= minimum else {
				return String(localized: "The longer interval must be at least the shorter interval.")
			}
		}
		if normalizedNumber(from: maxDoseAmountText) != nil,
			normalizedNumber(from: prescribedDoseText) == nil || prescribedUnit == nil {
			return String(localized: "Add a prescribed dose and unit to use a maximum amount per dose.")
		}
		if let maximum = normalizedNumber(from: maxDailyAmountText) {
			guard let dose = normalizedNumber(from: prescribedDoseText), prescribedUnit != nil else {
				return String(localized: "Add a prescribed dose and unit to use a maximum amount in 24 hours.")
			}
			if dose > maximum {
				return String(localized: "The prescribed dose cannot exceed the maximum amount in 24 hours.")
			}
		}
		return nil
	}

	var friendlyTrackedUnit: ANUnitConcept? {
		prescribedUnit ?? (tracksUnspecifiedStock ? .unit : nil)
	}

	private var tracksUnspecifiedStock: Bool {
		!quantityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
			!initialQuantityText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
			!lowStockThresholdText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var friendlyConversion: ANFriendlyDoseConversion? {
		guard let friendlyUnit,
			let amount = DoseAmountInput.decimalValue(from: friendlyMeasuredAmount, locale: locale) else { return nil }
		return ANFriendlyDoseConversion(friendlyUnit: friendlyUnit, customSingular: friendlySingular,
			customPlural: friendlyPlural, measuredAmount: amount, measuredUnit: friendlyMeasuredUnit,
			linkedCountUnit: friendlyTrackedUnit == friendlyLinkedUnit ? friendlyLinkedUnit : nil)
	}

	var friendlyValidationMessage: String? {
		guard friendlyUnit != nil else { return nil }
		if friendlyUnit == .custom && friendlySingular.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return String(localized: "Enter a name for your friendly unit.")
		}
		guard let mapping = friendlyConversion else {
			return String(localized: "Enter a positive, finite amount for one friendly unit.")
		}
		guard FriendlyDoseConversionService.storageUnit(for: mapping, prescribedUnit: prescribedUnit,
			tracksUnspecifiedStock: tracksUnspecifiedStock) != nil else {
			return String(localized: "Choose a measurement compatible with the tracked dose unit, or confirm how it maps to the tracked unit.")
		}
		return nil
	}

	func buildMedication() -> ANMedicationConcept {
		let initialQuantity = DoseAmountInput.value(from: initialQuantityText, locale: locale)
		let quantity = DoseAmountInput.value(from: quantityText, locale: locale)
		let doseText = prescribedDoseText.trimmingCharacters(in: .whitespacesAndNewlines)
		let amount = (DoseAmountInput.value(from: doseText, locale: locale).flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
		let unit = (amount != nil) ? prescribedUnit : nil
		var medication = originalMedication ?? ANMedicationConcept(clinicalName: "")
		medication.clinicalName = clinicalName.trimmingCharacters(in: .whitespacesAndNewlines)
		medication.nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
		medication.quantity = quantity
		medication.initialQuantity = initialQuantity
		medication.lastRefillDate = lastRefillDate
		medication.nextRefillDate = nextRefillDate
		medication.prescribedUnit = unit
		medication.prescribedDoseAmount = amount
		medication.dailySchedule = dailySchedule
		medication.friendlyDoseConversion = friendlyConversion
		medication.minimumHoursBetweenDoses = normalizedNumber(from: minimumHoursBetweenDosesText)
		medication.maximumDailyDoseAmount = normalizedNumber(from: maxDailyAmountText)
		medication.maximumDoseAmount = normalizedNumber(from: maxDoseAmountText)
		medication.nextDoseNotificationEnabled = nextDoseNotificationEnabled
		medication.displayColorHex = displayColorHex
		if medication.symbolInfo?.name != displaySymbol {
			medication.symbolInfo = ANMedicationConcept.createSymbolInfo(from: displaySymbol)
		}
		medication.isArchived = isArchived
		return medication
	}

	/// Plain-language readback of what the person entered, not a recommendation.
	var doseDirectionsPreview: [String] {
		guard doseLimitValidationMessage == nil else { return [] }
		var lines: [String] = []
		if let dose = normalizedNumber(from: prescribedDoseText), let unit = prescribedUnit {
			let amount = unit.localizedCompactAmount(for: dose, locale: locale, exactDraft: true)
			lines.append(String(localized: "Prescribed: \(amount)", locale: locale))
		}
		if let minimum = normalizedNumber(from: minimumHoursBetweenDosesText) {
			let shorter = DoseAmountInput.text(for: minimum, locale: locale)
			if let upper = normalizedNumber(from: labelIntervalUpperHoursText), upper > minimum {
				let longer = DoseAmountInput.text(for: upper, locale: locale)
				let range = "\(shorter)–\(longer)"
				lines.append(String(localized: "Label interval: \(range) hours", locale: locale))
			} else {
				lines.append(String(localized: "At least \(shorter) hours between doses", locale: locale))
			}
		}
		if let maximum = normalizedNumber(from: maxDailyAmountText), let unit = prescribedUnit {
			let amount = unit.localizedCompactAmount(for: maximum, locale: locale, exactDraft: true)
			lines.append(String(localized: "Maximum in any 24 hours: \(amount)", locale: locale))
		}
		return lines
	}

	func buildSafetyProfile() -> MedicationSafetyProfile {
		MedicationSafetyProfile(
			cautionHoursBetweenDoses: legacyCautionHours,
			labelIntervalUpperHours: normalizedNumber(from: labelIntervalUpperHoursText),
			duplicateDoseWindowMinutes: max(5, duplicateDoseWindowMinutes),
			lowStockThreshold: normalizedNumber(from: lowStockThresholdText),
			refillLeadDays: max(1, refillLeadDays)
		)
	}

	func saveMedication(using persist: (ANMedicationConcept) async -> Bool) async -> Bool {
		guard !isSaving, isFormValid else { return false }
		isSaving = true
		defer { isSaving = false }
		let updated = buildMedication()
		let profile = buildSafetyProfile()
		guard await persist(updated) else { return false }
		safetyProfileStore.save(profile, for: updated.id)
		return true
	}

	func saveSafetyProfile(for medicationID: UUID) {
		safetyProfileStore.save(buildSafetyProfile(), for: medicationID)
	}

	private func normalizedNumber(from text: String) -> Double? {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let value = DoseAmountInput.value(from: trimmed, locale: locale), value.isFinite, value > 0 else {
			return nil
		}

		return value
	}
}
