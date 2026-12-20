// MedicationHistoryViewModel.swift
// View model for presenting and mutating medication dose history.

import ANModelKit
import DHLoggingKit
import Foundation
import SwiftUI
import UIKit

/// A homogeneous display total. Historical count units without a snapshot have their own group.
enum RecordedDoseGroup: Hashable {
	case friendly(ANFriendlyDoseConversion)
	case measured(ANUnitConcept)
	case original(ANUnitConcept)
	case recordedCount(ANFriendlyDoseConversion)

	static func usableMapping(for event: ANEventConcept) -> ANFriendlyDoseConversion? {
		guard let dose = event.dose, let mapping = event.friendlyDoseConversion,
			FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: mapping) != nil,
			FriendlyDoseConversionService.amount(for: dose, mode: .measured, using: mapping) != nil else { return nil }
		return mapping
	}

	/// A measured legacy dose can be expressed in today’s friendly unit for display.
	/// A legacy count does not establish the strength used when it was logged.
	static func currentEquivalentMapping(for event: ANEventConcept, using current: ANFriendlyDoseConversion?) -> ANFriendlyDoseConversion? {
		guard event.friendlyDoseConversion == nil, let dose = event.dose, let current,
			FriendlyDoseConversionService.measuredBaseDose(for: dose, using: nil) != nil,
			FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: current) != nil else { return nil }
		return current
	}

	static func project(_ dose: ANDoseConcept, mapping: ANFriendlyDoseConversion?, mode: DoseDisplayMode) -> (group: Self, amount: Double)? {
		guard dose.amount.isFinite, dose.amount > 0 else { return nil }
		if mode == .friendly, let mapping,
			let amount = FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: mapping),
			let strength = FriendlyDoseConversionService.baseStrength(of: mapping),
			let normalized = ANFriendlyDoseConversion(friendlyUnit: mapping.friendlyUnit,
				customSingular: mapping.customSingular, customPlural: mapping.customPlural,
				measuredAmount: strength.amount, measuredUnit: strength.unit == .milligram ? .milligram : .milliliter) {
			return (.friendly(normalized), amount)
		}
		if mode == .measured, let measured = FriendlyDoseConversionService.measuredBaseDose(for: dose, using: mapping) {
			return (.measured(measured.unit), measured.amount)
		}
		return (.original(dose.unit), dose.amount)
	}

	/// Keep the saved number and unit. Counted doses at different strengths still need separate totals.
	static func recordedGroup(for dose: ANDoseConcept, mapping: ANFriendlyDoseConversion?) -> Self {
		guard let mapping, dose.unit == mapping.linkedCountUnit,
			let strength = FriendlyDoseConversionService.baseStrength(of: mapping),
			let normalized = ANFriendlyDoseConversion(friendlyUnit: mapping.friendlyUnit,
				customSingular: mapping.customSingular, customPlural: mapping.customPlural,
				measuredAmount: strength.amount, measuredUnit: strength.unit == .milligram ? .milligram : .milliliter,
				linkedCountUnit: dose.unit) else { return .original(dose.unit) }
		return .recordedCount(normalized)
	}

	var isFriendly: Bool {
		if case .friendly = self { return true }
		return false
	}

	var title: String {
		switch self {
		case let .friendly(mapping): return FriendlyDoseConversionService.equation(mapping)
		case let .measured(unit), let .original(unit): return unit.localizedDisplayName
		case .recordedCount: return ANUnitConcept.unit.localizedDisplayName
		}
	}

	func historySubtotal(for amount: Double, includesStrength: Bool) -> String {
		guard case let .friendly(mapping) = self else { return text(for: amount) }
		let quantity = FriendlyDoseConversionService.compactFriendlyText(amount, using: mapping)
		guard includesStrength else { return quantity }
		let strength = FriendlyDoseConversionService.text(NSDecimalNumber(decimal: mapping.measuredAmount).doubleValue,
			mode: .measured, using: mapping)
		return String(localized: "\(quantity) · \(strength) each")
	}

	func text(for amount: Double) -> String {
		switch self {
		case let .friendly(mapping):
			return FriendlyDoseConversionService.text(amount, mode: .friendly, using: mapping)
		case let .measured(unit):
			let quantity = FriendlyDoseConversionService.number(amount)
			return String(localized: "\(quantity) \(unit.localizedAbbreviation)")
		case .recordedCount:
			return Self.original(.unit).text(for: amount)
		case let .original(unit):
			return unit.localizedCompactAmount(for: amount)
		}
	}
}

@MainActor
final class MedicationHistoryViewModel: ObservableObject {
	private enum EditError: Error {
		case reflectionsDisabled
		case conflict
	}

	struct Day {
		struct MedicationTotal: Identifiable {
			let medication: ANMedicationConcept
			var amounts: [ANUnitConcept: Double] = [:]
			var recordedAmounts: [RecordedDoseGroup: Double] = [:]
			var friendlyAmounts: [RecordedDoseGroup: Double] = [:]
			var measuredAmounts: [RecordedDoseGroup: Double] = [:]

			var hasConversion: Bool { friendlyAmounts.keys.contains { $0.isFriendly } }

			var id: UUID { medication.id }
		}

		let day: Date
		let entries: [ANEventConcept]
		let medicationTotals: [MedicationTotal]

		init(day: Date, entries: [ANEventConcept], currentMedications: [UUID: ANMedicationConcept] = [:]) {
			self.day = day
			self.entries = entries
			var totals: [UUID: MedicationTotal] = [:]
			for entry in entries {
				guard let medication = entry.medication, let dose = entry.dose,
					dose.amount.isFinite, dose.amount > 0 else { continue }
				let group = RecordedDoseGroup.recordedGroup(for: dose, mapping: entry.friendlyDoseConversion)
				totals[medication.id, default: MedicationTotal(medication: medication)].amounts[dose.unit, default: 0] += dose.amount
				totals[medication.id]?.recordedAmounts[group, default: 0] += dose.amount
			}
			var mappings: [UUID: ANFriendlyDoseConversion] = [:]
			var medicationsWithConversions: Set<UUID> = []
			for entry in entries {
				guard let id = entry.medication?.id,
					let mapping = RecordedDoseGroup.usableMapping(for: entry)
					?? RecordedDoseGroup.currentEquivalentMapping(for: entry, using: currentMedications[id]?.friendlyDoseConversion) else { continue }
				mappings[entry.id] = mapping
				medicationsWithConversions.insert(id)
			}
			if !mappings.isEmpty {
				for entry in entries {
					guard let id = entry.medication?.id, medicationsWithConversions.contains(id),
						let dose = entry.dose else { continue }
					let mapping = mappings[entry.id]
					if let friendly = RecordedDoseGroup.project(dose, mapping: mapping, mode: .friendly) {
						totals[id]?.friendlyAmounts[friendly.group, default: 0] += friendly.amount
					}
					if let measured = RecordedDoseGroup.project(dose, mapping: mapping, mode: .measured) {
						totals[id]?.measuredAmounts[measured.group, default: 0] += measured.amount
					}
				}
			}
			medicationTotals = totals.values.compactMap { total in
				var total = total
				total.amounts = total.amounts.filter { $0.value.isFinite }
				total.recordedAmounts = total.recordedAmounts.filter { $0.value.isFinite }
				total.friendlyAmounts = total.friendlyAmounts.filter { $0.value.isFinite }
				total.measuredAmounts = total.measuredAmounts.filter { $0.value.isFinite }
				return total.amounts.isEmpty && !total.hasConversion ? nil : total
			}
		}
	}

	struct JumpTarget {
		let requestedDay: Date
		let landedDay: Date?
	}

	enum SavedEntryLocation: Equatable {
		case visible(UUID)
		case outsideFilters(Date)
		case unavailable
	}

	struct SubtotalID: Hashable {
		let day: Date
		let medicationID: UUID
	}

	@Published var selectedMedicationID: String? {
		didSet {
			cachedGroupedHistory = nil
			guard selectedMedicationID != storedSelection else { return }
			storedSelection = selectedMedicationID
			defaults.set(selectedMedicationID, forKey: UserDefaultsKeys.historySelectedMedicationID)
		}
	}

	@Published var dateFilter: HistoryDateFilter = .allTime {
		didSet { cachedGroupedHistory = nil }
	}

	@Published var medications: [ANMedicationConcept] = [] {
		didSet {
			cachedGroupedHistory = nil
			medicationsByID = Dictionary(medications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		}
	}
	@Published var events: [ANEventConcept] = [] {
		didSet { cachedGroupedHistory = nil }
	}
	@Published private(set) var doseWarnings: [UUID: MedicationHistoryDoseWarningService.Warning] = [:]
	@Published private(set) var isMutating = false
	@Published var mutationError: String?

	private let warningService = MedicationHistoryDoseWarningService()
	private var warningInput: MedicationHistoryDoseWarningService.Input?
	private var legacyProfileData: Data?
	private var legacyProfiles: [String: MedicationSafetyProfile] = [:]
	private let dataStore: DataStore
	private let defaults: UserDefaults
	private var storedSelection: String?
	private var storeObservationTasks: [Task<Void, Never>] = []
	private var isTabActive = true
	private let notificationCenter: NotificationCenter
	private var cachedGroupedHistory: [Day]?
	private var medicationsByID: [UUID: ANMedicationConcept] = [:]
	private var groupingCalendar = Calendar.current
	private var cachedDateRange: TrendsDateRange?
	private let calendarProvider: () -> Calendar
	private let now: () -> Date

	init(dataStore: DataStore = .shared, selectedMedicationID: String? = nil, notificationCenter: NotificationCenter = .default, defaults: UserDefaults = .standard, calendar: @escaping () -> Calendar = { .current }, now: @escaping () -> Date = Date.init) {
		self.defaults = defaults
		storedSelection = defaults.string(forKey: UserDefaultsKeys.historySelectedMedicationID)
		self.calendarProvider = calendar
		self.now = now
		self.dataStore = dataStore
		self.notificationCenter = notificationCenter

		self.selectedMedicationID = selectedMedicationID ?? storedSelection.flatMap { $0.isEmpty ? nil : $0 }

		// Register for commits before reading the bootstrap snapshot.
		observeStoreChanges()
		loadData()
		observeClockAndForegroundChanges()

		// Ensure we have a valid selection
		ensureValidSelection()
	}

	private func loadData() {
		// Reads, commits, and foreground refresh all use the newest stable publication.
		// A buffered earlier stream notification cannot restore an older warning.
		guard let committed = dataStore.latestCommittedState else { return }
		let snapshot = committed.snapshot
		if legacyProfileData != committed.legacySafetyProfileData {
			legacyProfileData = committed.legacySafetyProfileData
			legacyProfiles = MedicationSafetyProfileStore.decodeProfiles(legacyProfileData)
		}
		if medications != snapshot.medications { medications = snapshot.medications }
		if events != snapshot.events { events = snapshot.events }
		let input = MedicationHistoryDoseWarningService.Input(
			medications: snapshot.medications, events: snapshot.events, profiles: legacyProfiles
		)
		if input != warningInput {
			warningInput = input
			let warnings = warningService.warnings(for: input)
			if doseWarnings != warnings { doseWarnings = warnings }
		}
	}

	deinit {
		storeObservationTasks.forEach { $0.cancel() }
	}

	private func observeStoreChanges() {
		// Register before the bootstrap read so a concurrent write cannot be missed.
		// Boutique emits intermediate writes; only committed snapshots are safe to cache.
		let snapshots = dataStore.committedSnapshots()
		storeObservationTasks = [
			Task { [weak self] in
				for await _ in snapshots {
					guard !Task.isCancelled else { return }
					self?.applyCommittedState()
				}
			},
			Task { [dataStore] in
				do {
					try await dataStore.prepareForAccess()
				} catch is CancellationError {
					return
				} catch {
					DHLogger.data.logPrivacySafeError("Unable to load medication history", error: error)
				}
			}
		]
	}

	/// Keep the list and scroll position mounted while another tab is visible.
	/// On return, consume the latest stable state synchronously, even when its
	/// stream notification has not yet been delivered.
	func setTabActive(_ active: Bool) {
		guard isTabActive != active else { return }
		isTabActive = active
		if active {
			applyCommittedState()
			refreshForClockChange()
		}
	}

	/// Refreshes date-relative presentation even when no medication data changes.
	func refreshForClockChange() {
		guard isTabActive else { return }
		// The grouping cache checks its calendar and date bounds on the next read.
		objectWillChange.send()
	}

	/// Reconciles writes made by widgets or Siri while the app was inactive.
	func refreshAfterForeground() async {
		refreshForClockChange()
		do {
			try await dataStore.prepareForAccess()
			applyCommittedState()
		} catch {
			DHLogger.data.logPrivacySafeError("Unable to refresh medication data", error: error)
		}
	}

	private func applyCommittedState() {
		guard isTabActive else { return }
		// Imports can replace the preference and records in one commit.
		let restored = defaults.string(forKey: UserDefaultsKeys.historySelectedMedicationID)
		if storedSelection != restored {
			storedSelection = restored
			selectedMedicationID = restored
		}
		loadData()
		ensureValidSelection()
	}

	private func observeClockAndForegroundChanges() {
		let clockNotifications: [Notification.Name] = [
			.NSCalendarDayChanged,
			.NSSystemTimeZoneDidChange,
			UIApplication.significantTimeChangeNotification
		]
		for name in clockNotifications {
			storeObservationTasks.append(Task { [weak self, notificationCenter] in
				for await _ in notificationCenter.notifications(named: name) {
					guard !Task.isCancelled else { return }
					self?.refreshForClockChange()
				}
			})
		}
		storeObservationTasks.append(Task { [weak self, notificationCenter] in
			for await _ in notificationCenter.notifications(named: UIApplication.willEnterForegroundNotification) {
				guard !Task.isCancelled else { return }
				await self?.refreshAfterForeground()
			}
		})
	}

	/// Ensures we always have a valid medication selected
	/// This prevents picker errors when selection is nil
	func ensureValidSelection() {
		// If no medications are loaded yet, wait
		guard !medications.isEmpty else { return }

		// If we have a selection and it's valid, keep it
		if let selection = selectedMedicationID {
			// Check if it's "all" or a valid medication UUID
			if selection == "all" || medications.contains(where: { $0.id.uuidString == selection }) {
				return
			}
		}

		// Otherwise, set "all" as the default
		selectedMedicationID = "all"
	}

	var isShowingAllMedications: Bool {
		selectedMedicationID == "all"
	}

	/// The All view chooser follows the same active-medication rules as the Medication tab.
	var logDosePickerMedications: [ANMedicationConcept] {
		LogDosePickerModel.medications(from: medications)
	}

	var selectedMedication: ANMedicationConcept? {
		guard let selection = selectedMedicationID, selection != "all",
		      let uuid = UUID(uuidString: selection) else { return nil }
		return medicationsByID[uuid]
	}

	/// Eligibility follows the medication scope. The date filter only limits the displayed entries.
	var hasDoseDisplayOptions: Bool {
		let selected = selectedMedication
		let showsAll = isShowingAllMedications
		guard showsAll || selected != nil else { return false }
		if showsAll ? medications.contains(where: { $0.friendlyDoseConversion != nil }) : selected?.friendlyDoseConversion != nil {
			return true
		}
		return events.contains { event in
			event.eventType == .doseTaken && (showsAll || event.medication?.id == selected?.id)
				&& RecordedDoseGroup.usableMapping(for: event) != nil
		}
	}

	func presentedDose(for event: ANEventConcept, mode: DoseDisplayMode) -> String? {
		guard let dose = event.dose else { return nil }
		if mode == .friendly {
			let current = event.medication.flatMap { medicationsByID[$0.id]?.friendlyDoseConversion }
			if let mapping = event.friendlyDoseConversion ?? RecordedDoseGroup.currentEquivalentMapping(for: event, using: current),
				let amount = FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: mapping) {
				return FriendlyDoseConversionService.compactFriendlyText(amount, using: mapping)
			}
		} else if let measured = FriendlyDoseConversionService.text(for: dose, mode: .measured, using: event.friendlyDoseConversion) {
			return measured
		}
		return dose.unit.localizedCompactAmount(for: dose.amount)
	}

	func currentMedication(for snapshot: ANMedicationConcept) -> ANMedicationConcept {
		medicationsByID[snapshot.id] ?? snapshot
	}

	func rollingWarningEntries(for event: ANEventConcept) -> [MedicationHistoryDoseWarningService.Dose] {
		guard let medicationID = event.medication?.id,
			let doses = warningInput?.timelines[medicationID] else { return [] }
		let cutoff = SavedDoseLimits.windowStart(endingAt: event.date)
		return doses.filter { $0.date > cutoff && $0.date <= event.date }
			.sorted(by: MedicationHistoryDoseWarningService.Dose.ordered)
	}

	var groupedHistory: [Day] {
		let calendar = calendarProvider()
		let range = dateFilter.range(calendar: calendar, now: now())
		if groupingCalendar != calendar || cachedDateRange != range {
			cachedDateRange = range
			groupingCalendar = calendar
			cachedGroupedHistory = nil
		}
		if let cachedGroupedHistory { return cachedGroupedHistory }
		let filteredEvents: [ANEventConcept]

		if isShowingAllMedications {
			// Show all dose events for all medications
			filteredEvents = events.filter { $0.eventType == .doseTaken }
		} else {
			// Show events for selected medication only
			guard let selection = selectedMedicationID,
			      let uuid = UUID(uuidString: selection) else { return [] }
			filteredEvents = events.filter { $0.medication?.id == uuid && $0.eventType == .doseTaken }
		}

		guard !filteredEvents.isEmpty else {
			cachedGroupedHistory = []
			return []
		}
		let endExclusive = range.flatMap { calendar.dateInterval(of: .day, for: $0.end)?.end }
		let rangeEvents = filteredEvents.filter { event in
			guard let range else { return dateFilter == .allTime }
			guard let endExclusive else { return false }
			return event.date >= range.start && event.date < endExclusive
		}
		let grouped = Dictionary(grouping: rangeEvents) { event in
			calendar.startOfDay(for: event.date)
		}
		let result = grouped
			.map { Day(day: $0.key, entries: $0.value.sorted { $0.date > $1.date }, currentMedications: medicationsByID) }
			.sorted { $0.day > $1.day }
		cachedGroupedHistory = result
		return result
	}

	var activeDateRange: TrendsDateRange? {
		dateFilter.range(calendar: calendarProvider(), now: now())
	}

	var dateFilterTitle: String {
		switch dateFilter {
		case .allTime: String(localized: "All Time")
		case let .period(period): period.displayName
		case .custom: activeDateRange?.displayName ?? String(localized: "Custom Range")
		}
	}

	func clearDateFilter() {
		dateFilter = .allTime
	}

	/// Jumping out of the selected range clears only the date filter. Choose an existing row anchor.
	func jumpTarget(for date: Date) -> JumpTarget {
		let calendar = calendarProvider()
		let day = calendar.startOfDay(for: date)
		let outsideRange = activeDateRange.map { day < $0.start || day > $0.end } ?? (dateFilter != .allTime)
		if outsideRange { clearDateFilter() }
		// Civil noon gives both days a common wall-clock time even if midnight was skipped.
		func noon(on date: Date) -> Date {
			calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
		}
		let target = noon(on: day)
		func distance(to date: Date) -> Int {
			abs(calendar.dateComponents([.day], from: target, to: noon(on: date)).day ?? 0)
		}
		let landedDay = groupedHistory.min { left, right in
			let leftDistance = distance(to: left.day)
			let rightDistance = distance(to: right.day)
			return leftDistance == rightDistance ? left.day < right.day : leftDistance < rightDistance
		}?.day
		return JumpTarget(requestedDay: day, landedDay: landedDay)
	}

	func savedEntryLocation(id: UUID) -> SavedEntryLocation {
		guard let saved = events.first(where: { $0.id == id }) else { return .unavailable }
		let savedDay = calendarProvider().startOfDay(for: saved.date)
		if groupedHistory.first(where: { $0.day == savedDay })?.entries.contains(where: { $0.id == id }) == true {
			return .visible(id)
		}
		return .outsideFilters(saved.date)
	}

	/// Compare the affected medication on the day the entry left and the day it joined.
	func changedSubtotals(since previousGroups: [Day], for eventID: UUID) -> Set<SubtotalID> {
		let currentGroups = groupedHistory
		func subtotalID(in groups: [Day]) -> SubtotalID? {
			for group in groups {
				if let medicationID = group.entries.first(where: { $0.id == eventID })?.medication?.id {
					return SubtotalID(day: group.day, medicationID: medicationID)
				}
			}
			return nil
		}
		func amounts(of subtotal: SubtotalID, in groups: [Day]) -> [ANUnitConcept: Double]? {
			groups.first(where: { $0.day == subtotal.day })?.medicationTotals
				.first(where: { $0.id == subtotal.medicationID })?.amounts
		}
		let affected = Set([subtotalID(in: previousGroups), subtotalID(in: currentGroups)].compactMap { $0 })
		return affected.filter { subtotal in
			guard let current = amounts(of: subtotal, in: currentGroups) else { return false }
			return amounts(of: subtotal, in: previousGroups) != current
		}
	}

	@discardableResult
	func deleteEvents(at offsets: IndexSet, in groupDay: Date) async -> Bool {
		guard !isMutating else { return false }
		isMutating = true
		mutationError = nil
		defer { isMutating = false }
		let entries = groupedHistory.first { $0.day == groupDay }?.entries ?? []
		let toDelete = offsets.compactMap { entries[doesExistAt: $0] }
		guard !toDelete.isEmpty else {
			mutationError = String(localized: "This entry is no longer available. Review History before trying again.")
			return false
		}
		do {
			try await dataStore.deleteEvents(matching: toDelete)
			loadData()
			return true
		} catch {
			loadData()
			mutationError = String(localized: "Couldn’t finish deleting the entries. Some changes may have been saved. Review History and the medication quantity before trying again.")
			return false
		}
	}

	@discardableResult
	func updateEvent(
		_ event: ANEventConcept, newDate: Date? = nil, newAmount: Double? = nil,
		newUnit: ANUnitConcept? = nil, inputMode: DoseDisplayMode? = nil, newReflection: DoseReflection? = nil
	) async -> Bool {
		await editEvent(event, failureMessage: String(localized: "Couldn’t finish saving the entry. Some changes may have been saved. Review History and the medication quantity before trying again.")) { saved in
			if let newReflection {
				guard MedicationReflectionPreferences.read(from: self.defaults).isEnabled(for: saved.medication?.id) else {
					throw EditError.reflectionsDisabled
				}
				try Self.applyReflectionEdit(newReflection, originalNote: event.note, to: &saved)
			}
			if let newDate, newDate != saved.date {
				guard saved.date == event.date else { throw EditError.conflict }
				saved.date = newDate
			}
			if newAmount != nil || newUnit != nil {
				guard var requested = event.dose ?? newAmount.map({ ANDoseConcept(amount: $0, unit: newUnit ?? .unit) }) else {
					throw PersistenceTransactionError.invalidDose
				}
				if let inputMode, let newAmount {
					guard let mapping = event.friendlyDoseConversion,
						let updated = FriendlyDoseConversionService.dose(newAmount, mode: inputMode,
							using: mapping, storedUnit: requested.unit) else {
						throw PersistenceTransactionError.invalidDose
					}
					guard saved.friendlyDoseConversion == mapping else { throw EditError.conflict }
					requested.amount = updated.amount
				} else {
					if let newAmount { requested.amount = newAmount }
					if let newUnit { requested.unit = newUnit }
					if newUnit != nil, let mapping = saved.friendlyDoseConversion,
						!FriendlyDoseConversionService.supports(requested.unit, using: mapping) {
						throw PersistenceTransactionError.invalidDose
					}
				}
				// An amount and its unit are one change. Preserve an already-applied retry.
				if saved.dose?.amount == requested.amount, saved.dose?.unit == requested.unit { return }
				guard saved.dose == event.dose else { throw EditError.conflict }
				saved.dose = requested
			}
		}
	}

	@discardableResult
	func updateEventNote(_ event: ANEventConcept, text: String?) async -> Bool {
		await editEvent(event, failureMessage: String(localized: "Couldn’t finish saving the note. Some changes may have been saved. Review History before trying again.")) { saved in
			let requested = DoseReflection(note: text).sanitized().note
			let current = DoseReflectionCodec.displayNote(from: saved.note)
			guard current != requested else { return }
			guard current == DoseReflectionCodec.displayNote(from: event.note) else { throw EditError.conflict }
			saved.note = try DoseReflectionCodec.updatingNote(in: saved.note, with: requested)
		}
	}

	private static func applyReflectionEdit(_ draft: DoseReflection, originalNote: String?, to event: inout ANEventConcept) throws {
		let original = DoseReflectionCodec.reflection(from: originalNote) ?? DoseReflection()
		let requested = draft.sanitized()
		let saved = DoseReflectionCodec.reflection(from: event.note) ?? DoseReflection()
		var merged = saved

		func apply<Field: Equatable>(_ field: WritableKeyPath<DoseReflection, Field>) throws {
			let before = original[keyPath: field]
			let after = requested[keyPath: field]
			let current = saved[keyPath: field]
			guard before != after, current != after else { return }
			guard current == before else { throw EditError.conflict }
			merged[keyPath: field] = after
		}

		try apply(\.reason)
		try apply(\.symptomSeverityBefore)
		try apply(\.symptomSeverityAfter)
		try apply(\.effectiveness)
		try apply(\.sideEffects)
		try apply(\.note)
		if merged != saved {
			event.note = try DoseReflectionCodec.encode(merged)
		}
	}

	private func editEvent(_ event: ANEventConcept, failureMessage: String, edit: (inout ANEventConcept) throws -> Void) async -> Bool {
		guard !isMutating else { return false }
		isMutating = true
		mutationError = nil
		defer { isMutating = false }
		do {
			try await dataStore.editEvent(id: event.id) { saved in
				guard saved.medication?.id == event.medication?.id, saved.eventType == event.eventType else {
					throw PersistenceTransactionError.recordUnavailable
				}
				try edit(&saved)
			}
			loadData()
			return true
		} catch EditError.reflectionsDisabled {
			loadData()
			mutationError = String(localized: "Dose reflections are turned off for this medication.")
			return false
		} catch EditError.conflict {
			loadData()
			mutationError = String(localized: "This entry changed while you were editing. Close the editor and reopen it to review the latest values.")
			return false
		} catch PersistenceTransactionError.recordUnavailable {
			loadData()
			mutationError = String(localized: "This entry is no longer available. Close the editor and review History.")
			return false
		} catch {
			loadData()
			mutationError = failureMessage
			return false
		}
	}

	@discardableResult
	func deleteEvent(_ event: ANEventConcept) async -> Bool {
		guard !isMutating else { return false }
		isMutating = true
		mutationError = nil
		defer { isMutating = false }
		do {
			try await dataStore.deleteEvents(matching: [event])
			loadData()
			return true
		} catch PersistenceTransactionError.recordUnavailable {
			loadData()
			mutationError = String(localized: "This entry changed or is no longer available. Review History before trying again.")
			return false
		} catch {
			loadData()
			mutationError = String(localized: "Couldn’t finish deleting the entry. Some changes may have been saved. Review History and the medication quantity before trying again.")
			return false
		}
	}
}
