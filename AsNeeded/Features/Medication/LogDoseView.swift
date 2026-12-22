// LogDoseView.swift
// SwiftUI view for logging a dose taken for a medication, using ANModelKit concepts.

import ANModelKit
import DHLoggingKit
import SFSafeSymbols
import SwiftUI
import TipKit

struct LogDoseView: View {
	@AppStorage(UserDefaultsKeys.doseStepPreferences) private var stepPreferences = DoseStepPreferences()
	@AppStorage(UserDefaultsKeys.hasSeenDoseStepTip) private var hasSeenDoseStepTip = false
	@State private var showingDoseStepTip = false
	@State private var showingDoseStepEditor = false

	enum StepDirection {
		case decrease
		case increase
	}

	@AppStorage(UserDefaultsKeys.disabledMedicationReflectionIDs) private var reflectionPreferences = MedicationReflectionPreferences()
	@ObservedObject private var demoMode = DemoModeState.shared
	private enum ScrollTarget {
		case guidance
	}
	enum PerDoseWarning: Equatable {
		case exceeded(maximum: Double, unit: ANUnitConcept)
		case incompatibleUnit(ANUnitConcept)
	}

	@MainActor
	final class Draft: ObservableObject {
		@Published private(set) var scheduledSlot: DailyPlan.Slot?
		@Published var showingScheduleConflict = false

		func prefill(_ slot: DailyPlan.Slot, unit: ANUnitConcept) {
			scheduledSlot = slot
			selectedUnit = unit
			amount = NSDecimalNumber(decimal: slot.amount).doubleValue
			initialAmount = amount
			initialUnit = unit
		}
		@Published var amount: Double
		@Published var selectedUnit: ANUnitConcept
		@Published var conversion: ANFriendlyDoseConversion?
		@Published private(set) var conversionStoredUnit: ANUnitConcept?
		@Published var displayMode: DoseDisplayMode?
		private(set) var initialUnit: ANUnitConcept = .unit
		private(set) var initialAmount: Double = 0
		@Published var selectedDate: Date
		@Published var reason = ""
		@Published var symptomSeverityBefore = 0
		@Published var symptomSeverityAfter = 0
		@Published var effectiveness = 0
		@Published var sideEffectsText = ""
		@Published var note = ""
		@Published var showingDatePicker = false
		@Published var showingLogError = false
		@Published var showingConversionChanged = false
		@Published var showingDiscardConfirmation = false
		@Published var selectedQuickOption: String? = "Now"
		@Published var isLogging = false

		func assessmentWhileEditing(_ assess: @autoclosure () -> MedicationDoseGuidanceService.Assessment)
			-> MedicationDoseGuidanceService.Assessment? {
			// Persistence may publish the newly saved dose before this sheet is dismissed.
			isLogging ? nil : assess()
		}

		init(medication: ANMedicationConcept, at date: Date = .now) {
			selectedDate = date
			// A name-only medication has no dose to suggest. Zero keeps submission disabled.
			amount = medication.prescribedUnit == nil ? 0 : medication.prescribedDoseAmount ?? 0
			selectedUnit = medication.prescribedUnit ?? .unit
			conversion = medication.friendlyDoseConversion
			if let conversion, let unit = storageUnit(for: medication, using: conversion) {
				conversionStoredUnit = unit
				selectedUnit = unit
				displayMode = .friendly
			}
			initialUnit = selectedUnit
			initialAmount = amount
		}

		func storageUnit(for medication: ANMedicationConcept, using conversion: ANFriendlyDoseConversion) -> ANUnitConcept? {
			FriendlyDoseConversionService.storageUnit(for: conversion, prescribedUnit: medication.prescribedUnit,
				tracksUnspecifiedStock: medication.quantity != nil || medication.initialQuantity != nil)
		}

		func refreshConversion(from medication: ANMedicationConcept) {
			conversion = medication.friendlyDoseConversion
			conversionStoredUnit = conversion.flatMap { storageUnit(for: medication, using: $0) }
			if let unit = conversionStoredUnit {
				if selectedUnit != unit { amount = 0 }
				selectedUnit = unit
				displayMode = displayMode ?? .friendly
			} else {
				displayMode = nil
			}
			showingConversionChanged = true
		}

		func selectDate(_ date: Date) {
			selectedDate = date
			selectedQuickOption = nil
		}

		func selectQuickTime(label: String, secondsAgo: TimeInterval, at date: Date = .now) {
			selectedDate = date.addingTimeInterval(-secondsAgo)
			selectedQuickOption = label
		}

		func toggleDatePicker(at date: Date = .now) {
			if !showingDatePicker, selectedQuickOption == "Now" { selectedDate = date }
			showingDatePicker.toggle()
		}

		func doseDate(at date: Date) -> Date {
			selectedQuickOption == "Now" ? date : selectedDate
		}

		func isBackdated(at date: Date) -> Bool {
			selectedQuickOption != "Now" && selectedDate < date
		}

		func steppedAmount(in direction: StepDirection, increment: Double = DoseStepPreferences.initialStep,
			usesFriendlyUnit: Bool) -> Double? {
			guard let increment = DoseStepPreferences.validated(increment) else { return nil }
			let step = direction == .increase ? increment : -increment
			if usesFriendlyUnit, let conversion {
				// Both presentations use the same physical increment in the stored unit.
				let dose = ANDoseConcept(amount: amount, unit: selectedUnit)
				let friendlyAmount = amount == 0
					? 0 : FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: conversion)
				guard let friendlyAmount, let next = DoseStepPreferences.adding(step, to: friendlyAmount),
					let stepped = FriendlyDoseConversionService.dose(next, mode: .friendly,
						using: conversion, storedUnit: selectedUnit), stepped.amount != amount else { return nil }
				return stepped.amount
			}

			// Preserve the original limits for the manual unit selector.
			guard let next = DoseStepPreferences.adding(step, to: amount),
				direction == .decrease || next <= 100 else { return nil }
			return next
		}

		/// Compare the stored amount, not the friendly or measured text being displayed.
		func perDoseWarning(for medication: ANMedicationConcept) -> PerDoseWarning? {
			guard amount.isFinite, amount > 0,
				let maximum = medication.maximumDoseAmount, maximum.isFinite, maximum > 0,
				let savedUnit = medication.prescribedUnit else { return nil }
			guard selectedUnit == savedUnit else { return .incompatibleUnit(savedUnit) }
			return SavedDoseLimits.quantityFits(amount, maximum: maximum) ? nil : .exceeded(maximum: maximum, unit: savedUnit)
		}

		func previewText(at now: Date, calendar: Calendar = .current, locale: Locale = .current,
			displayUnit: ANUnitConcept? = nil, showsConversion: Bool = false, exactDraft: Bool = false) -> String? {
			guard amount.isFinite, amount > 0 else { return nil }
			let unit = displayUnit ?? selectedUnit
			let quantity: String
			let dose = ANDoseConcept(amount: amount, unit: selectedUnit)
			if showsConversion, let conversion,
				let friendlyAmount = FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: conversion),
				let measured = FriendlyDoseConversionService.text(for: dose, mode: .measured, using: conversion, locale: locale, exactDraft: exactDraft) {
				let friendly = FriendlyDoseConversionService.compactFriendlyText(friendlyAmount, using: conversion, locale: locale, exactDraft: exactDraft)
				quantity = String(localized: "\(friendly) (\(measured))", locale: locale,
					comment: "The friendly dose amount followed by its measured equivalent in the log dose summary.")
			} else {
				quantity = unit.localizedCompactAmount(for: amount, locale: locale, exactDraft: exactDraft)
			}

			let timing = previewTime(at: now, calendar: calendar, locale: locale)
			return String(localized: "\(quantity) · \(timing)", locale: locale)
		}

		private func previewTime(at now: Date, calendar: Calendar, locale: Locale) -> String {
			if selectedQuickOption == "Now" {
				return String(localized: "Now", locale: locale).lowercased(with: locale)
			}

			let isToday = calendar.isDate(selectedDate, inSameDayAs: now)
			let elapsed = now.timeIntervalSince(selectedDate)
			if isToday, elapsed >= 60 {
				let formatter = RelativeDateTimeFormatter()
				formatter.locale = locale
				let components = elapsed >= 3_600
					? DateComponents(hour: -Int(elapsed / 3_600))
					: DateComponents(minute: -Int(elapsed / 60))
				return formatter.localizedString(from: components)
			}

			let dateStyle = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
			let timeComponents = calendar.dateComponents([.hour, .minute], from: selectedDate)
			let time = timeComponents.hour == 12 && timeComponents.minute == 0
				? String(localized: "noon", locale: locale)
				: selectedDate.formatted(dateStyle.hour().minute())
			if isToday {
				return String(localized: "today at \(time)", locale: locale)
			}
			if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
				calendar.isDate(selectedDate, inSameDayAs: yesterday) {
				return String(localized: "yesterday at \(time)", locale: locale)
			}

			let monthAndDay = dateStyle.month(.abbreviated).day()
			let date = selectedDate.formatted(calendar.isDate(selectedDate, equalTo: now, toGranularity: .year)
				? monthAndDay : monthAndDay.year())
			return String(localized: "\(date) at \(time)", locale: locale)
		}
	}

	@MainActor
	final class Session: ObservableObject {
		private var medicationID: UUID?
		private var retainedDraft: Draft?

		func prepare(medication: ANMedicationConcept, slot: DailyPlan.Slot) {
			reset()
			guard let plan = medication.dailySchedule, plan.slots.contains(slot) else { return }
			draft(for: medication).prefill(slot, unit: plan.unit)
		}

		func draft(for medication: ANMedicationConcept) -> Draft {
			if let retainedDraft, medicationID == medication.id { return retainedDraft }
			let draft = Draft(medication: medication)
			medicationID = medication.id
			retainedDraft = draft
			return draft
		}

		func reset() {
			retainedDraft = nil
			medicationID = nil
		}
	}

	@StateObject private var draft: Draft
	@State private var amountInput: (text: String, demoModeEnabled: Bool)?
	@FocusState private var amountIsFocused: Bool
	@AccessibilityFocusState private var warningsHeadingIsFocused: Bool
    let medication: ANMedicationConcept
    let source: String
    var onLog: (ANDoseConcept, ANEventConcept, UUID, Bool) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption) private var stepperIconSize: CGFloat = 22
    @Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.locale) private var locale

    private let logger = DHLogger(category: "DoseLogView")
    private let hapticsManager = HapticsManager.shared
    private let dataStore = DataStore.shared
    private let safetyProfileStore = MedicationSafetyProfileStore.shared
    private let guidanceService = MedicationDoseGuidanceService()

	@ScaledMetric(relativeTo: .subheadline) private var medicationSymbolSize: CGFloat = 20
    private let topPadding: CGFloat = 8
    private let shadowY: CGFloat = 4
    private let sectionPadding: CGFloat = 20
    private let sectionSpacing: CGFloat = 16
    private let sectionCornerRadius: CGFloat = 20
    private let contentSpacing: CGFloat = 24
    private let doseSpacing: CGFloat = 20
    private let stepperSpacing: CGFloat = 16
    private let amountMinWidth: CGFloat = 120
    private let amountVerticalPadding: CGFloat = 12
    private let amountHorizontalPadding: CGFloat = 24
    private let amountCornerRadius: CGFloat = 16
    private let unitScrollSpacing: CGFloat = 12
    private let unitHorizontalPadding: CGFloat = 16
    private let unitVerticalPadding: CGFloat = 10
    private let unitScrollPadding: CGFloat = 4
    private let dateDisplayPadding: CGFloat = 16
    private let dateDisplayCornerRadius: CGFloat = 14
    private let quickButtonSpacing: CGFloat = 12
    private let quickButtonHorizontalPadding: CGFloat = 12
    private let quickButtonVerticalPadding: CGFloat = 8
    private let noteHorizontalPadding: CGFloat = 8
    private let noteVerticalPadding: CGFloat = 4
    private let noteTextFieldPadding: CGFloat = 12
    private let noteTextFieldCornerRadius: CGFloat = 12
    private let labelSpacing: CGFloat = 8
    private let standardPadding: CGFloat = 12
    private let buttonHorizontalPadding: CGFloat = 16
    private let buttonVerticalPadding: CGFloat = 16
    private let buttonCornerRadius: CGFloat = 16
    private let buttonShadowRadius: CGFloat = 8
    private let borderWidth: CGFloat = 1
    private let smallSpacing: CGFloat = 4
    private let mediumSpacing: CGFloat = 8
    private let bottomPadding: CGFloat = 20
    private let sectionShadowRadius: CGFloat = 8
    private let sectionShadowY: CGFloat = 2
	@ScaledMetric private var quickTimeOptionMinWidth: CGFloat = 100
    @ScaledMetric private var scaleButtonMinWidth: CGFloat = 36

	static let quickTimeSelections: [(label: String, secondsAgo: TimeInterval)] = [
		("Now", 0),
		("15 min ago", 900),
		("30 min ago", 1_800),
		("1 hour ago", 3_600),
		("4 hours ago", 14_400),
		("1 day ago", 86_400),
	]

	/// Keep selection identifiers stable while translating their display labels.
	private func quickTimeLabel(_ identifier: String) -> String {
		switch identifier {
		case "Now": String(localized: "Now")
		case "15 min ago": String(localized: "15 min ago")
		case "30 min ago": String(localized: "30 min ago")
		case "1 hour ago": String(localized: "1 hour ago")
		case "4 hours ago": String(localized: "4 hours ago")
		case "1 day ago": String(localized: "1 day ago")
		default: identifier
		}
	}

    private var safetyProfile: MedicationSafetyProfile {
        safetyProfileStore.profile(for: medication.id)
    }

    private var proposedDose: ANDoseConcept {
        ANDoseConcept(amount: draft.amount, unit: draft.selectedUnit)
    }

	private var presentedConversion: ANFriendlyDoseConversion? {
		guard !demoMode.isEnabled, draft.conversionStoredUnit != nil else { return nil }
		return draft.conversion
	}

	private var presentedDisplayMode: DoseDisplayMode? {
		presentedConversion == nil ? nil : draft.displayMode
	}

	private var presentedDoseAmount: Double? {
		guard let conversion = presentedConversion, let mode = presentedDisplayMode else { return nil }
		return FriendlyDoseConversionService.amount(for: proposedDose, mode: mode, using: conversion)
	}

	private var amountText: Binding<String> {
		let demoModeEnabled = demoMode.isEnabled
		let conversion = presentedConversion
		let mode = presentedDisplayMode
		return Binding(
			get: {
				if let amountInput, amountInput.demoModeEnabled == demoMode.isEnabled { return amountInput.text }
				if presentedDisplayMode != nil {
					return presentedDoseAmount.map { DoseAmountInput.text(for: $0, locale: locale) } ?? ""
				}
				return DoseAmountInput.text(for: draft.amount, locale: demoMode.isEnabled ? locale : .current)
			},
			set: { text in
				guard demoModeEnabled == demoMode.isEnabled, mode == presentedDisplayMode,
					conversion == presentedConversion else { return }
				amountInput = (text, demoModeEnabled)
				if let conversion, let mode {
					let entered = DoseAmountInput.parse(text, locale: locale)
					draft.amount = FriendlyDoseConversionService.dose(entered, mode: mode, using: conversion,
						storedUnit: draft.selectedUnit)?.amount ?? 0
				} else {
					draft.amount = DoseAmountInput.parse(text, locale: demoModeEnabled ? locale : .current)
				}
			}
		)
	}

	private var doseDate: Date { draft.doseDate(at: .now) }
	private var isBackdated: Bool { draft.isBackdated(at: .now) }
	private var customDateSelection: Binding<Date> {
		Binding(get: { draft.selectedDate }, set: { draft.selectDate($0) })
	}

    private var assessment: MedicationDoseGuidanceService.Assessment {
        guidanceService.assessment(
            for: medication,
            proposedDose: proposedDose,
            at: doseDate,
            events: dataStore.events,
            profile: safetyProfile,
            useLogDoseWarningCopy: true
        )
    }


	private var reflectionsEnabled: Bool {
		reflectionPreferences.isEnabled(for: medication.id)
	}

	private var hasChanges: Bool {
		let reflectionChanged = reflectionsEnabled && (!draft.reason.isEmpty || draft.symptomSeverityBefore != 0 ||
			draft.symptomSeverityAfter != 0 || draft.effectiveness != 0 || !draft.sideEffectsText.isEmpty)
		return draft.amount != draft.initialAmount || draft.selectedUnit != draft.initialUnit ||
			draft.selectedQuickOption != "Now" || reflectionChanged || !draft.note.isEmpty
	}

    init(
        medication: ANMedicationConcept,
        source: String = "unknown",
		draft: Draft? = nil,
        onLog: @escaping (ANDoseConcept, ANEventConcept, UUID, Bool) async -> Bool
    ) {
        self.medication = medication
        self.source = source
        self.onLog = onLog
		_draft = StateObject(wrappedValue: draft ?? Draft(medication: medication))
    }

    // MARK: - Private Methods

	@MainActor
	private func performLogDose() async {
		guard draft.amount.isFinite, draft.amount > 0 else { return }
		guard !refreshConversionIfNeeded() else { return }
        guard !draft.isLogging else {
            logger.warning("Ignored duplicate dose log tap while request is in flight: source=\(source)")
            return
        }

        let operationID = UUID()
        let dose = proposedDose
        let reflection = reflectionsEnabled ? DoseReflection(
            reason: draft.reason,
            symptomSeverityBefore: nilIfZero(draft.symptomSeverityBefore),
            symptomSeverityAfter: nilIfZero(draft.symptomSeverityAfter),
            effectiveness: nilIfZero(draft.effectiveness),
            sideEffects: DoseReflection.parseSideEffects(draft.sideEffectsText),
            note: draft.note
        ) : DoseReflection(note: draft.note)
        let encodedNote = (try? DoseReflectionCodec.encode(reflection)) ?? draft.note.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let submittedAt = Date()
		let historical = draft.isBackdated(at: submittedAt)
        var event = ANEventConcept(
            eventType: .doseTaken,
            medication: medication,
            dose: dose,
            date: draft.doseDate(at: submittedAt),
            note: encodedNote
        )
		if let slot = draft.scheduledSlot {
			guard let plan = medication.dailySchedule, plan.slots.contains(slot),
				let latest = dataStore.medications.first(where: { $0.id == medication.id }),
				latest.dailySchedule == plan, !latest.isArchived,
				ScheduledDay(plan: plan, medicationID: medication.id, events: dataStore.events,
					day: event.date).records(for: slot).isEmpty else {
				draft.showingScheduleConflict = true
				return
			}
			event.scheduledSlotID = slot.id
			event.scheduledDoseAmount = NSDecimalNumber(decimal: slot.amount).doubleValue
			event.scheduledDoseUnit = plan.unit
		}
		if draft.displayMode != nil, let conversion = draft.conversion,
			FriendlyDoseConversionService.supports(dose.unit, using: conversion) {
			event.friendlyDoseConversion = conversion
		}

        draft.isLogging = true
        logger.logDoseOperation(
            "Submitting",
            source: source,
            operationID: operationID
        )

        let success = await onLog(dose, event, operationID, historical)
        if success {
            logger.logDoseOperation(
                "Completed",
                source: source,
                operationID: operationID
            )
            hapticsManager.doseLogged()
            dismiss()
        } else {
            logger.error("Dose log failed: source=\(source), operationID=\(operationID.uuidString)")
            draft.isLogging = false
			if !refreshConversionIfNeeded() { draft.showingLogError = true }
        }
    }

	private func refreshConversionIfNeeded() -> Bool {
		guard let latest = dataStore.medications.first(where: { $0.id == medication.id }) else { return false }
		let latestUnit = latest.friendlyDoseConversion.flatMap { draft.storageUnit(for: latest, using: $0) }
		guard latest.friendlyDoseConversion != draft.conversion || latestUnit != draft.conversionStoredUnit else { return false }
		amountInput = nil
		draft.refreshConversion(from: latest)
		return true
	}

    private func nilIfZero(_ value: Int) -> Int? {
        value == 0 ? nil : value
    }

	private func dailyGuidanceText(maximum: Double, assessment: MedicationDoseGuidanceService.Assessment) -> String {
		let total = assessment.projectedDailyTotal
		if let unit = medication.prescribedUnit, let conversion = presentedConversion, let mode = draft.displayMode,
			proposedDose.unit == unit {
			let windowStart = SavedDoseLimits.windowStart(endingAt: doseDate)
			let hasDifferentStrength = unit == conversion.linkedCountUnit && dataStore.events.contains { event in
				event.eventType == .doseTaken && event.medication?.id == medication.id &&
					event.date > windowStart && event.date <= doseDate && event.dose?.unit == unit &&
					event.friendlyDoseConversion != conversion
			}
			if !hasDifferentStrength,
				let totalText = FriendlyDoseConversionService.text(for: .init(amount: total, unit: unit),
					mode: mode, using: conversion, locale: locale),
				let maximumText = FriendlyDoseConversionService.text(for: .init(amount: maximum, unit: unit),
					mode: mode, using: conversion, locale: locale) {
				return String(localized: "Daily total would be \(totalText) out of \(maximumText).")
			}
		}
		let limitUnit = presentedConversion.flatMap { _ in medication.prescribedUnit } ?? displayedUnit
		return String(localized: "Daily total would be \(total.formattedAmount) out of \(limitUnit.localizedCompactAmount(for: maximum)).")
	}

    // MARK: - View Components

	private var medicationIdentity: some View {
		HStack(alignment: .center, spacing: quickButtonSpacing) {
			Image(systemName: medication.demoDisplaySymbol)
				.resizable()
				.scaledToFit()
				.symbolRenderingMode(.monochrome)
				.foregroundStyle(medication.demoDisplayColor.dynamicFilledButtonForeground)
				.frame(width: medicationSymbolSize, height: medicationSymbolSize)
				.padding(mediumSpacing)
				.background(medication.demoDisplayColor.dynamicFilledButtonBackground, in: Circle())
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: smallSpacing) {
				Text(medication.demoDisplayName)
					.demoNameRedacted()
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					.noTruncate()

				if !medication.clinicalName.isEmpty && medication.clinicalName != medication.displayName {
					Text(medication.demoClinicalName)
						.demoNameRedacted()
						.font(.customFont(fontFamily, style: .footnote))
						.foregroundStyle(.secondary)
						.noTruncate()
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private var perDoseWarning: PerDoseWarning? {
		guard !demoMode.isEnabled else { return nil }
		let latestMedication = dataStore.medications.first { $0.id == medication.id } ?? medication
		return draft.perDoseWarning(for: latestMedication)
	}

	struct WarningNotice: Equatable {
		let title: String
		let detail: String?
	}

	struct WarningPresentation: Equatable {
		let notices: [WarningNotice]
		var inline: WarningNotice? { notices.first }
		var review: [WarningNotice] { notices.count > 1 ? notices : [] }
	}

	static func warningPresentation(
		perDoseWarning: PerDoseWarning?,
		guidanceReasons: [String],
		isBackdated: Bool,
		isDemoMode: Bool,
		locale: Locale
	) -> WarningPresentation {
		guard !isDemoMode else { return WarningPresentation(notices: []) }
		var notices = isBackdated ? [] : guidanceReasons.map { WarningNotice(title: $0, detail: nil) }
		switch perDoseWarning {
		case let .exceeded(maximum, unit):
			// Like the editable dose preview, the threshold must not round up or down.
			let amount = unit.localizedCompactAmount(for: maximum, locale: locale, exactDraft: true)
			notices.insert(WarningNotice(
				title: String(localized: "Check the dose amount"),
				detail: String(localized: "Logging this amount would exceed your per-dose limit of \(amount).")
			), at: 0)
		case let .incompatibleUnit(unit):
			notices.append(WarningNotice(
				title: String(localized: "Per-dose limit could not be checked"),
				detail: String(localized: "Your saved limit uses \(unit.localizedDisplayName).")
			))
		case nil:
			break
		}
		return WarningPresentation(notices: notices)
	}

	private var warningAccent: Color {
		colorScheme == .dark ? .yellow : Color(red: 0.43, green: 0.30, blue: 0.02)
	}

	private func warningRow(_ warning: WarningNotice) -> some View {
		HStack(alignment: .top, spacing: mediumSpacing) {
			Image(systemSymbol: .exclamationmarkTriangleFill)
				.foregroundStyle(warningAccent)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: smallSpacing) {
				Text(warning.title)
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
				if let detail = warning.detail {
					Text(detail)
						.font(.customFont(fontFamily, style: .footnote))
				}
			}
			.fixedSize(horizontal: false, vertical: true)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(standardPadding)
		.background(Color.yellow.opacity(colorScheme == .dark ? 0.20 : 0.24),
			in: RoundedRectangle(cornerRadius: amountCornerRadius))
		.accessibilityElement(children: .combine)
	}

	private var displayedUnit: ANUnitConcept { demoMode.displayUnit(draft.selectedUnit) }

	private var dosePreview: some View {
		TimelineView(.everyMinute) { _ in
			DoseLogPreview(summary: draft.previewText(at: .now, locale: locale, displayUnit: displayedUnit,
				showsConversion: presentedConversion != nil, exactDraft: showsExactDraftAmount))
		}
	}

	private var doseDisplayPicker: some View {
		Picker("Dose units", selection: Binding(
			get: { draft.displayMode ?? .friendly },
			set: { mode in
				guard presentedConversion != nil, draft.displayMode != mode else { return }
				amountIsFocused = false
				amountInput = nil
				draft.displayMode = mode
			}
		)) {
			ForEach(DoseDisplayMode.allCases, id: \.self) { mode in
				Text(mode.title).tag(mode)
			}
		}
		.pickerStyle(.segmented)
	}

	private var doseEntryUnitName: String {
		guard let conversion = presentedConversion, let mode = presentedDisplayMode else {
			return displayedUnit.localizedDisplayName
		}
		if mode == .measured { return conversion.measuredUnit.symbol }
		return FriendlyDoseConversionService.friendlyName(for: conversion, amount: presentedDoseAmount ?? 1, locale: locale)
	}

	private var showsExactDraftAmount: Bool {
		DoseStepPreferences.needsExactDraft(stepPreferences.step(for: medication.id))
	}

	private var doseStepperValue: String {
		guard let conversion = presentedConversion, let mode = presentedDisplayMode else {
			return displayedUnit.localizedCompactAmount(for: draft.amount, locale: locale, exactDraft: showsExactDraftAmount)
		}
		return FriendlyDoseConversionService.text(for: proposedDose, mode: mode, using: conversion, locale: locale, exactDraft: showsExactDraftAmount)
			?? FriendlyDoseConversionService.text(0, mode: mode, using: conversion, locale: locale)
	}

	private func amountStepButton(symbol: SFSymbol, label: LocalizedStringKey, direction: StepDirection) -> some View {
		let increment = stepPreferences.step(for: medication.id)
		let canStep = draft.steppedAmount(in: direction, increment: increment, usesFriendlyUnit: presentedDisplayMode != nil) != nil
		return Button {
			guard let nextAmount = draft.steppedAmount(in: direction, increment: increment, usesFriendlyUnit: presentedDisplayMode != nil) else { return }
			amountIsFocused = false
			amountInput = nil
			draft.amount = nextAmount
			hapticsManager.lightImpact()
		} label: {
			Image(systemSymbol: symbol)
				.font(.customFont(fontFamily, style: .caption, weight: .bold))
				.foregroundStyle(medication.demoDisplayColor.dynamicFilledButtonForeground)
				.frame(width: stepperIconSize, height: stepperIconSize)
				.background(medication.demoDisplayColor.dynamicFilledButtonBackground, in: Circle())
				.opacity(canStep ? 1 : 0.5)
				.scaleEffect(canStep ? 1.0 : 0.9)
		}
		.disabled(!canStep)
		.frame(minWidth: 44, minHeight: 44)
		.accessibilityLabel(label)
		.accessibilityValue(doseStepperValue)
	}

	private var doseStepControls: some View {
		VStack(alignment: .leading, spacing: showingDoseStepTip ? 8 : 0) {
			if showingDoseStepTip {
				HStack(alignment: .top, spacing: 8) {
					VStack(alignment: .leading, spacing: 4) {
						Label("Make the step yours", systemSymbol: .lightbulb)
							.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
							.accessibilityAddTraits(.isHeader)
						Text("Choose how much + and − change the amount for this medication.")
							.font(.customFont(fontFamily, style: .subheadline))
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					Button {
						showingDoseStepTip = false
					} label: {
						Image(systemSymbol: .xmark)
							.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
							.frame(width: 44, height: 44)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityLabel("Dismiss dose step tip")
				}
			}
			Button {
				amountIsFocused = false
				showingDoseStepTip = false
				showingDoseStepEditor = true
			} label: {
				DoseStepRow(title: "Dose Step", amount: stepPreferences.override(for: medication.id),
					fallback: stepPreferences.fallback, symbol: .pencil)
			}
			.buttonStyle(.plain)
			.disabled(draft.isLogging)
			.accessibilityHint("Change how much the plus and minus buttons adjust")
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 6)
		.background(showingDoseStepTip ? Color.accent.opacity(0.10) : Color(.tertiarySystemFill),
			in: RoundedRectangle(cornerRadius: 14))
	}

    private func doseSection(warnings: WarningPresentation, showsDemoWarning: Bool, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            Label("Dose Amount", systemSymbol: .pills)
                .font(.customFont(fontFamily, style: .headline))
                .foregroundStyle(.primary)

            VStack(spacing: doseSpacing) {
				if presentedDisplayMode != nil {
					doseDisplayPicker
				}

				let amountLayout = dynamicTypeSize.isAccessibilitySize
					? AnyLayout(VStackLayout(spacing: stepperSpacing))
					: AnyLayout(HStackLayout(spacing: stepperSpacing))
				amountLayout {
					amountStepButton(symbol: .minus, label: "Decrease dose amount", direction: .decrease)

					VStack(spacing: smallSpacing) {
						TextField("Amount", text: amountText)
							.font(.customFont(fontFamily, style: .title, weight: .semibold))
							.keyboardType(.decimalPad)
							.multilineTextAlignment(.center)
							.focused($amountIsFocused)
							.accessibilityLabel("Dose amount")
							.accessibilityHint("Enter the amount in \(doseEntryUnitName)")

						Text(doseEntryUnitName)
							.font(.customFont(fontFamily, style: .subheadline))
							.foregroundStyle(.secondary)
							.textCase(presentedDisplayMode == .measured ? nil : .uppercase)
					}
					.frame(minWidth: amountMinWidth)
					.padding(.vertical, amountVerticalPadding)
					.padding(.horizontal, amountHorizontalPadding)
					.background(
						RoundedRectangle(cornerRadius: amountCornerRadius, style: .continuous)
							.fill(medication.demoDisplayColor.opacity(0.1))
					)

					amountStepButton(symbol: .plus, label: "Increase dose amount", direction: .increase)
				}
				.accessibilityElement(children: .contain)

				if let warning = warnings.inline {
					VStack(alignment: .leading, spacing: smallSpacing) {
						warningRow(warning)
						MedicationCareNote()
						if !warnings.review.isEmpty {
							reviewGuidanceButton(count: warnings.review.count, proxy: proxy)
						}
					}
				} else if showsDemoWarning {
					demoGuidanceWarning
					MedicationCareNote()
				}

				doseStepControls

				if !demoMode.isEnabled, presentedDisplayMode == nil {
					// Unit Selector
					ScrollView(.horizontal, showsIndicators: false) {
						LazyHStack(spacing: unitScrollSpacing) {
							ForEach(ANUnitConcept.allCases, id: \.self) { unit in
								Button(action: {
									withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
										draft.selectedUnit = unit
										hapticsManager.selectionChanged()
									}
								}) {
									Text(unit.localizedDisplayName)
										.font(.customFont(fontFamily, style: .subheadline, weight: draft.selectedUnit == unit ? .semibold : .regular))
										.padding(.horizontal, unitHorizontalPadding)
										.padding(.vertical, unitVerticalPadding)
										.background {
											if draft.selectedUnit == unit {
												Capsule()
													.fill(medication.demoDisplayColor.dynamicFilledButtonBackground)
											} else {
												Capsule()
													.fill(.regularMaterial)
											}
										}
										.foregroundStyle(draft.selectedUnit == unit ? medication.demoDisplayColor.dynamicFilledButtonForeground : medication.demoDisplayColor)
								}
								.accessibilityLabel(unit.localizedDisplayName)
								.accessibilityValue(draft.selectedUnit == unit ? String(localized: "Selected") : String(localized: "Not selected"))
							}
						}
						.padding(.horizontal, unitScrollPadding)
					}
				}
            }
        }
        .padding(sectionPadding)
        .background(
            RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(uiColor: .secondarySystemBackground) : .white)
                .shadow(color: Color.black.opacity(0.04), radius: sectionShadowRadius, x: 0, y: sectionShadowY)
        )
        .padding(.horizontal)
    }

    private var dateTimeSection: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            Label("When", systemSymbol: .clockArrowTriangleheadCounterclockwiseRotate90)
                .font(.customFont(fontFamily, style: .headline))
                .foregroundStyle(.primary)

            VStack(spacing: quickButtonSpacing) {
                // Date Display Button
                Button(action: {
					DoseTimeTip().invalidate(reason: .actionPerformed)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        draft.toggleDatePicker()
                        hapticsManager.selectionChanged()
                    }
                }) {
                    HStack {
                        VStack(alignment: .leading, spacing: smallSpacing) {
                            Text(doseDate, format: .dateTime.weekday(.wide).month(.wide).day())
                                .font(.customFont(fontFamily, style: .subheadline))
                                .foregroundStyle(.secondary)

                            Text(doseDate, format: .dateTime.hour().minute())
                                .font(.customFont(fontFamily, style: .title3))
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                        }

                        Spacer()

                        Image(systemSymbol: .chevronUpChevronDown)
                            .font(.customFont(fontFamily, style: .caption))
                            .foregroundStyle(medication.demoDisplayColor)
                    }
                    .padding(dateDisplayPadding)
                    .background(
                        RoundedRectangle(cornerRadius: dateDisplayCornerRadius, style: .continuous)
                            .fill(medication.demoDisplayColor.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dose time")
                .accessibilityValue(doseDate.formatted(date: .abbreviated, time: .shortened))
                .accessibilityHint("Tap to show or hide the date picker")
				.popoverTip(AppTips.isConfigured && !showingDoseStepTip ? DoseTimeTip() : nil)

                if draft.showingDatePicker {
                    DatePicker(
                            "Dose date and time",
                        selection: customDateSelection,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .push(from: .top).combined(with: .opacity),
                        removal: .push(from: .bottom).combined(with: .opacity)
                    ))
                }

				LazyVGrid(
					columns: [GridItem(
						dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: quickTimeOptionMinWidth),
						spacing: quickButtonSpacing
					)],
					spacing: quickButtonSpacing
				) {
					ForEach(Self.quickTimeSelections, id: \.label) { label, secondsAgo in
                        Button(action: {
							DoseTimeTip().invalidate(reason: .actionPerformed)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                draft.selectQuickTime(label: label, secondsAgo: secondsAgo)
                                draft.showingDatePicker = false
                                hapticsManager.selectionChanged()
                            }
                        }) {
                            Text(quickTimeLabel(label))
                                .font(.customFont(fontFamily, style: .caption, weight: .medium))
                                .padding(.horizontal, quickButtonHorizontalPadding)
                                .padding(.vertical, quickButtonVerticalPadding)
								.frame(maxWidth: .infinity, minHeight: 44)
								.fixedSize(horizontal: false, vertical: true)
                                .background {
                                    if draft.selectedQuickOption == label {
                                        Capsule()
                                            .fill(medication.demoDisplayColor.dynamicFilledButtonBackground)
                                    } else {
                                        Capsule()
                                            .fill(.regularMaterial)
                                    }
                                }
                                .foregroundStyle(draft.selectedQuickOption == label ? medication.demoDisplayColor.dynamicFilledButtonForeground : medication.demoDisplayColor)
                        }
                        .accessibilityLabel(Text(quickTimeLabel(label)))
                        .accessibilityValue(draft.selectedQuickOption == label ? String(localized: "Selected") : String(localized: "Not selected"))
                    }
                }
            }
        }
        .padding(sectionPadding)
        .background(
            RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(uiColor: .secondarySystemBackground) : .white)
                .shadow(color: Color.black.opacity(0.04), radius: sectionShadowRadius, x: 0, y: sectionShadowY)
        )
        .padding(.horizontal)
    }

	private var sectionHeaderLayout: AnyLayout {
		dynamicTypeSize.isAccessibilitySize
			? AnyLayout(VStackLayout(alignment: .leading, spacing: labelSpacing))
			: AnyLayout(HStackLayout())
	}

	private func guidanceSection(warnings: WarningPresentation, assessment: MedicationDoseGuidanceService.Assessment,
		hasPerDoseIssue: Bool) -> some View {
		VStack(alignment: .leading, spacing: sectionSpacing) {
			if !warnings.review.isEmpty {
				Label("All dose warnings", systemSymbol: .exclamationmarkTriangleFill)
					.font(.customFont(fontFamily, style: .headline))
					.accessibilityAddTraits(.isHeader)
					.accessibilityFocused($warningsHeadingIsFocused)
				ForEach(Array(warnings.review.enumerated()), id: \.offset) { entry in
					warningRow(entry.element)
				}
			} else {
				Label("Dose Check", systemSymbol: .crossCaseFill)
					.font(.customFont(fontFamily, style: .headline))
					.accessibilityAddTraits(.isHeader)
				if warnings.inline == nil && assessment.severity == .clear {
					Text(assessment.headline)
						.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					Text(assessment.detail)
						.font(.customFont(fontFamily, style: .footnote))
						.foregroundStyle(.secondary)
				}
			}
			// Waiting cannot resolve an individual amount or a unit mismatch.
			if !hasPerDoseIssue, !isBackdated, let nextEligibleDate = assessment.nextEligibleDate, nextEligibleDate > doseDate {
				DoseTimestampButton(date: nextEligibleDate, context: .withinSavedLimits)
					.id(nextEligibleDate)
			}
			if !isBackdated, let maximum = assessment.maxDailyAmount {
				Label(dailyGuidanceText(maximum: maximum, assessment: assessment), systemSymbol: .chartBarFill)
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
			}
			if warnings.inline == nil {
				MedicationCareNote(showsBasis: true)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.fixedSize(horizontal: false, vertical: true)
		.padding(sectionPadding)
		.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: sectionCornerRadius))
		.padding(.horizontal)
	}

	private func reviewGuidanceButton(count: Int, proxy: ScrollViewProxy) -> some View {
		Button {
			amountIsFocused = false
			UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
			withAnimation(reduceMotion ? nil : .easeInOut) {
				proxy.scrollTo(ScrollTarget.guidance, anchor: .top)
			}
			warningsHeadingIsFocused = true
		} label: {
			HStack(spacing: mediumSpacing) {
				Text("View all \(count) warnings")
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					.noTruncate()
				Image(systemSymbol: .arrowDown)
					.accessibilityHidden(true)
			}
			.foregroundStyle(warningAccent)
			.padding(.horizontal, standardPadding)
			.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityHint("Jumps to the full list at the bottom of Log Dose")
	}

	private var demoGuidanceWarning: some View {
		Label {
			Text(demoMode.warningTitle)
				.noTruncate()
		} icon: {
			Image(systemSymbol: demoMode.warningSymbol)
				.foregroundStyle(demoMode.warningColor)
				.accessibilityHidden(true)
		}
		.font(.customFont(fontFamily, style: .headline, weight: .semibold))
		.frame(maxWidth: .infinity, alignment: .leading)
		.glassCard()
		.padding(.horizontal)
	}

    private var reflectionSection: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            sectionHeaderLayout {
                Label("How It Went", systemSymbol: .heartTextSquareFill)
                    .font(.customFont(fontFamily, style: .headline))
                    .foregroundStyle(.primary)

				if !dynamicTypeSize.isAccessibilitySize { Spacer() }

                Text("Optional")
                    .font(.customFont(fontFamily, style: .caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, noteHorizontalPadding)
                    .padding(.vertical, noteVerticalPadding)
                    .background(
                        Capsule()
                            .fill(Color.secondary.opacity(0.1))
                    )
            }

			DoseReflectionFields(
				reason: $draft.reason,
				symptomSeverityBefore: $draft.symptomSeverityBefore,
				symptomSeverityAfter: $draft.symptomSeverityAfter,
				effectiveness: $draft.effectiveness,
				sideEffectsText: $draft.sideEffectsText,
				tint: medication.demoDisplayColor
			)
        }
        .padding(sectionPadding)
        .background(
            RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(uiColor: .secondarySystemBackground) : .white)
                .shadow(color: Color.black.opacity(0.04), radius: sectionShadowRadius, x: 0, y: sectionShadowY)
        )
        .padding(.horizontal)
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: sectionSpacing) {
            sectionHeaderLayout {
                Label("Note", systemSymbol: .noteText)
                    .font(.customFont(fontFamily, style: .headline))
                    .foregroundStyle(.primary)

				if !dynamicTypeSize.isAccessibilitySize { Spacer() }

                Text("Optional")
                    .font(.customFont(fontFamily, style: .caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, noteHorizontalPadding)
                    .padding(.vertical, noteVerticalPadding)
                    .background(
                        Capsule()
                            .fill(Color.secondary.opacity(0.1))
                    )
            }

            // Use the new expandable note editor component
            ExpandableNoteEditorComponent(
                noteText: $draft.note,
                placeholder: String(localized: "How are you feeling? Any side effects?"),
                medicationName: medication.demoDisplayName,
				accentColor: medication.demoDisplayColor,
                onSave: {
                    // Haptic feedback when note is saved
                    hapticsManager.lightImpact()
                }
            )
        }
        .padding(sectionPadding)
        .background(
            RoundedRectangle(cornerRadius: sectionCornerRadius, style: .continuous)
                .fill(colorScheme == .dark ? Color(uiColor: .secondarySystemBackground) : .white)
                .shadow(color: Color.black.opacity(0.04), radius: sectionShadowRadius, x: 0, y: sectionShadowY)
        )
        .padding(.horizontal)
    }

	private func logButton(hasWarning: Bool) -> some View {
		Button {
			Task {
				await performLogDose()
			}
		} label: {
			HStack(spacing: quickButtonSpacing) {
				if draft.isLogging {
					ProgressView()
						.tint(medication.demoDisplayColor.dynamicFilledButtonForeground)
				} else {
					Image(systemSymbol: .checkmarkCircleFill)
						.font(.customFont(fontFamily, style: .title3))
				}

				Text(draft.isLogging ? String(localized: "Logging") : String(localized: "Log Dose"))
					.font(.customFont(fontFamily, style: .headline))
					.noTruncate()
			}
			.multilineTextAlignment(.center)
			.padding(.horizontal, buttonHorizontalPadding)
			.foregroundStyle(medication.demoDisplayColor.dynamicFilledButtonForeground)
			.frame(maxWidth: .infinity)
			.padding(.vertical, buttonVerticalPadding)
			.background(
				RoundedRectangle(cornerRadius: buttonCornerRadius, style: .continuous)
					.fill(
						LinearGradient(
							colors: [medication.demoDisplayColor.dynamicFilledButtonBackground, medication.demoDisplayColor.dynamicFilledButtonBackground],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						)
					)
					.shadow(color: medication.demoDisplayColor.opacity(0.3), radius: buttonShadowRadius, x: 0, y: shadowY)
			)
			.overlay(
				RoundedRectangle(cornerRadius: buttonCornerRadius, style: .continuous)
					.strokeBorder(
						LinearGradient(
							colors: [Color.white.opacity(0.2), Color.white.opacity(0.05)],
							startPoint: .topLeading,
							endPoint: .bottomTrailing
						),
						lineWidth: borderWidth
					)
			)
		}
		.disabled(!draft.amount.isFinite || draft.amount <= 0 || draft.isLogging)
		.opacity(draft.amount <= 0 || draft.isLogging ? 0.6 : 1.0)
		.accessibilityLabel(draft.isLogging ? String(localized: "Logging dose") : String(localized: "Log dose"))
		.accessibilityHint(hasWarning ? String(localized: "Saves this dose entry with the shown guidance warning") : String(localized: "Saves this dose entry"))
	}

    var body: some View {
		let doseAssessment = draft.assessmentWhileEditing(assessment)
		let perDoseIssue = doseAssessment == nil ? nil : perDoseWarning
		let warnings = doseAssessment.map {
			Self.warningPresentation(perDoseWarning: perDoseIssue, guidanceReasons: $0.reasons,
				isBackdated: isBackdated, isDemoMode: demoMode.isEnabled, locale: locale)
		} ?? WarningPresentation(notices: [])
		let showsDemoWarning = demoMode.isEnabled && !isBackdated &&
			(doseAssessment.map { $0.severity != .clear } ?? false)
        NavigationStack {
            VStack(spacing: 0) {
				ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: contentSpacing) {
						if !demoMode.isEnabled, let plan = medication.dailySchedule {
							ScheduledDosePicker(day: ScheduledDay(plan: plan, medicationID: medication.id,
								events: dataStore.events, day: doseDate), selected: draft.scheduledSlot) { slot in
								amountIsFocused = false
								amountInput = nil
								draft.prefill(slot, unit: plan.unit)
							}
							.padding(.horizontal, 16)
						}
						doseSection(warnings: warnings, showsDemoWarning: showsDemoWarning, proxy: proxy)

                        dateTimeSection

						if reflectionsEnabled {
							if demoMode.isEnabled {
								Text(demoMode.reflectionHiddenText)
									.font(.customFont(fontFamily, style: .body))
									.foregroundStyle(.secondary)
									.noTruncate()
									.frame(maxWidth: .infinity, alignment: .leading)
									.glassCard()
									.padding(.horizontal)
							} else {
								reflectionSection
							}
						}

                        noteSection

						if let doseAssessment, !demoMode.isEnabled && (!warnings.review.isEmpty || (!isBackdated &&
							(medication.minimumHoursBetweenDoses != nil || safetyProfile.minimumHoursBetweenDoses != nil ||
								doseAssessment.maxDailyAmount != nil))) {
							guidanceSection(warnings: warnings, assessment: doseAssessment, hasPerDoseIssue: perDoseIssue != nil)
								.id(ScrollTarget.guidance)
						}
                    }
					.padding(.top, topPadding)
                    .padding(.bottom, bottomPadding)
                }
                .background(
                    Color(uiColor: .systemGroupedBackground)
                        .ignoresSafeArea()
                )
                .scrollDismissesKeyboard(.interactively)
				.disabled(draft.isLogging)
				}

				VStack(spacing: 0) {
					Divider()
						.background(.separator.opacity(0.5))

					VStack(spacing: standardPadding) {
						VStack(alignment: .leading, spacing: mediumSpacing) {
							medicationIdentity
							dosePreview
						}
						logButton(hasWarning: warnings.inline != nil)
					}
					.padding(.horizontal, buttonHorizontalPadding)
					.padding(.top, standardPadding)
					.padding(.bottom, buttonVerticalPadding)
				}
				.background(.regularMaterial)
            }
            .navigationBarTitleDisplayMode(.inline)
			.customNavigationTitle("Log Dose", displayMode: .inline)
            .toolbar {
				ToolbarItemGroup(placement: .keyboard) {
					if amountIsFocused {
						Spacer()
						Button("Done") { amountIsFocused = false }
							.font(.customFont(fontFamily, style: .body))
					}
				}
				ToolbarItem(placement: .topBarTrailing) {
                Button(role: .close) {
					if hasChanges { draft.showingDiscardConfirmation = true } else { dismiss() }
                }
					.accessibilityLabel(Text("Close"))
				.disabled(draft.isLogging)
				.tint(medication.demoDisplayColor)
				}
            }
            .tint(medication.demoDisplayColor)
			.onAppear {
				guard !demoMode.isEnabled, !hasSeenDoseStepTip else { return }
				showingDoseStepTip = true
				hasSeenDoseStepTip = true
			}
			.sheet(isPresented: $showingDoseStepEditor) {
				NavigationStack {
					DoseStepEditor(title: "Dose Step", value: stepPreferences.override(for: medication.id),
						fallback: stepPreferences.fallback, allowsDefault: true, isSheet: true) { value in
						stepPreferences.setOverride(value, for: medication.id)
					}
				}
			}
			.onChange(of: warnings.inline?.title) { _, title in
				if let title { AccessibilityNotification.Announcement(title).post() }
			}
			.onChange(of: demoMode.isEnabled) { _, isEnabled in
				amountInput = nil
				if isEnabled {
					amountIsFocused = false
					UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
				}
			}
			.alert("Check Schedule", isPresented: $draft.showingScheduleConflict) {
				Button("OK", role: .cancel) {}
			} message: {
				Text("This schedule changed or the selected time already has a dose. Check History before logging again.")
			}
			.alert("Check Dose History", isPresented: $draft.showingLogError) {
				Button("Keep Editing", role: .cancel) {}
			} message: {
				Text("Some changes may already be saved. Your entry is still here. Check History before logging again.")
			}
			.alert(demoMode.isEnabled ? String(localized: "Review Dose") : String(localized: "Dose Conversion Changed"), isPresented: $draft.showingConversionChanged) {
				Button("Review Dose", role: .cancel) {}
			} message: {
				Text("Check the updated amount and unit before you save.")
			}
			.confirmationDialog("Discard this dose entry?", isPresented: $draft.showingDiscardConfirmation, titleVisibility: .visible) {
				Button("Discard Entry", role: .destructive) { dismiss() }
				Button("Keep Editing", role: .cancel) {}
			}
        }
        .interactiveDismissDisabled(draft.isLogging || hasChanges)
    }
}

#if DEBUG
    import SwiftUI

    #Preview {
        LogDoseView(
            medication: ANMedicationConcept(clinicalName: "Ibuprofen", nickname: "Pain Relief"),
            onLog: { _, _, _, _ in true }
        )
    }
#endif

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
