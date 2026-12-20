// MedicationHistoryViewModelTests.swift
// Unit tests for MedicationHistoryViewModel dose editing functionality

import ANModelKit
@testable import AsNeeded
import Foundation
import Combine
import Testing

@MainActor
@Suite("MedicationHistoryViewModel Dose Editing Tests", .serialized)
struct MedicationHistoryViewModelTests {
	init() throws { preferences = try IsolatedTestPreferences() }

	private let preferences: IsolatedTestPreferences
	private var defaults: UserDefaults { preferences.defaults }

	// MARK: - Test Setup Helpers
	private func clearStoredSelection() {
		defaults.removeObject(forKey: UserDefaultsKeys.historySelectedMedicationID)
	}

	private func createTestMedication(quantity: Double = 10.0) -> ANMedicationConcept {
		ANMedicationConcept(
			clinicalName: "Ibuprofen",
			nickname: "Pain Relief",
			quantity: quantity,
			prescribedUnit: .tablet,
			prescribedDoseAmount: 2.0
		)
	}

	private func createTestEvent(medication: ANMedicationConcept, amount: Double, unit: ANUnitConcept) -> ANEventConcept {
		let dose = ANDoseConcept(amount: amount, unit: unit)
		return ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: dose,
			date: Date()
		)
	}

	@Test func historyProjectsStrengthsBeforeAddingDoseAmounts() throws {
		let medication = createTestMedication()
		let old = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let same = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: Decimal(1) / 2,
			measuredUnit: .gram, linkedCountUnit: .tablet))
		let current = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 250,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let day = Date(timeIntervalSince1970: 1_800_000_000)
		let entries = [
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet),
				date: day, friendlyDoseConversion: old),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 0.5, unit: .tablet),
				date: day, friendlyDoseConversion: same),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet),
				date: day, friendlyDoseConversion: current),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 0.1, unit: .gram), date: day),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 2, unit: .tablet), date: day)
		]
		let group = MedicationHistoryViewModel.Day(day: day, entries: entries)
		let friendly = try #require(group.medicationTotals.first?.friendlyAmounts)
		#expect(friendly.count == 4)
		#expect(friendly.values.sorted() == [0.1, 1, 1.5, 2])
		let measured = try #require(group.medicationTotals.first?.measuredAmounts)
		#expect(measured == [.measured(.milligram): 1100, .original(.tablet): 2])
		let recorded = try #require(group.medicationTotals.first?.recordedAmounts)
		#expect(recorded.values.sorted() == [0.1, 1, 1.5, 2])
		#expect(group.entries.map(\.id) == entries.map(\.id))
	}

	@Test func historicalDosesAndTotalsUseCurrentEquivalentsOnlyForLegacyMeasuredAmounts() throws {
		var medication = createTestMedication()
		let old = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let current = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 250,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		medication.friendlyDoseConversion = current
		let day = Date(timeIntervalSince1970: 1_800_000_000)
		let measured = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 250, unit: .milligram), date: day)
		let count = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 2, unit: .tablet), date: day)
		let recorded = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet),
			date: day, friendlyDoseConversion: old)
		let differentDimension = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 10, unit: .milliliter), date: day)
		let store = DataStore(testIdentifier: "History-Legacy-Equivalents-\(UUID())")
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults)
		model.medications = [medication]
		model.events = [measured, count, recorded, differentDimension]

		#expect(model.presentedDose(for: measured, mode: .friendly) == "1 pill")
		#expect(model.presentedDose(for: measured, mode: .measured) == "250 mg")
		#expect(model.presentedDose(for: count, mode: .friendly) == "2 tablets")
		#expect(model.presentedDose(for: count, mode: .measured) == "2 tablets")
		#expect(model.presentedDose(for: recorded, mode: .friendly) == "1 pill")
		#expect(model.presentedDose(for: recorded, mode: .measured) == "500 mg")
		#expect(model.presentedDose(for: differentDimension, mode: .friendly) == "10 mL")

		let totals = try #require(model.groupedHistory.first?.medicationTotals.first)
		#expect(totals.friendlyAmounts.filter { $0.key.isFriendly }.values.sorted() == [1, 1])
		#expect(totals.measuredAmounts == [.measured(.milligram): 750, .measured(.milliliter): 10, .original(.tablet): 2])

		medication.friendlyDoseConversion = nil
		model.medications = [medication]
		#expect(model.presentedDose(for: measured, mode: .friendly) == "250 mg")
		#expect(model.groupedHistory.first?.medicationTotals.first?.friendlyAmounts.filter { $0.key.isFriendly }.values.sorted() == [1])
	}

	@Test func historyEntriesAndDailyTotalsShowFriendlyFractions() throws {
		var medication = createTestMedication()
		let cup = try #require(ANFriendlyDoseConversion(friendlyUnit: .cup, measuredAmount: 30, measuredUnit: .milliliter))
		medication.friendlyDoseConversion = cup
		let store = DataStore(testIdentifier: "History-Fractions-\(UUID())")
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults)
		let day = Date(timeIntervalSince1970: 1_800_000_000)
		let legacy = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 20, unit: .milliliter), date: day)
		let recorded = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 20, unit: .milliliter), date: day, friendlyDoseConversion: cup)
		model.medications = [medication]
		model.events = [legacy, recorded]

		for event in [legacy, recorded] {
			#expect(model.presentedDose(for: event, mode: .friendly) == "2/3 cups")
			#expect(model.presentedDose(for: event, mode: .measured) == "20 mL")
		}
		let total = try #require(model.groupedHistory.first?.medicationTotals.first)
		let friendly = total.friendlyAmounts.map { $0.key.historySubtotal(for: $0.value, includesStrength: false) }
		#expect(friendly == ["1 1/3 cups"])
		#expect(total.measuredAmounts == [.measured(.milliliter): 40])
	}

	@Test func editsPreserveTheRecordedStrength() async throws {
		let store = DataStore(testIdentifier: "History-Strength-\(UUID())")
		var medication = createTestMedication()
		medication.friendlyDoseConversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 250, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let old = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let entry = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet),
			date: Date(timeIntervalSince1970: 1_800_000_000), friendlyDoseConversion: old)
		try await store.addMedication(medication)
		try await store.addEvent(entry)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		#expect(await model.updateEvent(entry, newDate: entry.date.addingTimeInterval(-60)))
		let moved = try #require(model.events.first { $0.id == entry.id })
		#expect(moved.dose == entry.dose)
		#expect(await model.updateEvent(moved, newAmount: 250, inputMode: .measured))
		let edited = try #require(model.events.first { $0.id == entry.id })
		#expect(edited.dose?.amount == 0.5)
		#expect(edited.dose?.unit == .tablet)
		#expect(edited.dose?.id == entry.dose?.id)
		#expect(edited.friendlyDoseConversion == old)
	}

	@Test("Returning to History applies current limits, entries and selection before navigation")
	func historyCatchesUpOnTabReturn() async throws {
		let store = DataStore(testIdentifier: "History-Tab-\(UUID())")
		var medication = createTestMedication()
		medication.maximumDailyDoseAmount = 3
		try await store.addMedication(medication)
		let first = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		var second = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		second.date = first.date.addingTimeInterval(60)
		try await store.recordDose(first)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults)
		await model.refreshAfterForeground()
		#expect(model.events.map(\.id) == [first.id])
		model.setTabActive(false)
		try await store.recordDose(second)
		defaults.set(medication.id.uuidString, forKey: UserDefaultsKeys.historySelectedMedicationID)
		await model.refreshAfterForeground()
		#expect(model.events.map(\.id) == [first.id])
		model.setTabActive(true)
		#expect(model.selectedMedicationID == medication.id.uuidString)
		#expect(model.groupedHistory.flatMap(\.entries).map(\.id) == [second.id, first.id])
		#expect(model.doseWarnings[second.id]?.rolling == .exceeded(4))
		model.setTabActive(false)
		try await store.deleteEvents(ids: [second.id])
		model.setTabActive(true)
		#expect(model.events.map(\.id) == [first.id])
		#expect(model.doseWarnings.isEmpty)
		#expect(model.selectedMedication?.quantity == 8)
	}

	@Test func historyWarningsFollowCommittedEditsAndIgnoreTheDisplayFilter() async throws {
		let store = DataStore(testIdentifier: "History-Warnings-\(UUID())")
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
		var medication = createTestMedication()
		medication.minimumHoursBetweenDoses = 4
		medication.maximumDailyDoseAmount = 3
		let earlier = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 2, unit: .tablet), date: today.addingTimeInterval(-3_600))
		let later = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 2, unit: .tablet), date: today.addingTimeInterval(3_600))
		try await store.addMedication(medication)
		try await store.addEvent(later)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults,
			calendar: { calendar }, now: { today.addingTimeInterval(6 * 3_600) })
		model.dateFilter = .custom(try #require(TrendsDateRange(start: today, end: today,
			calendar: calendar, now: today.addingTimeInterval(6 * 3_600), includingToday: true)))
		#expect(model.doseWarnings.isEmpty)
		try await store.addEvent(earlier)
		await model.refreshAfterForeground()
		#expect(model.groupedHistory.flatMap(\.entries).map(\.id) == [later.id])
		#expect(model.doseWarnings[later.id]?.spacing?.previous.id == earlier.id)
		#expect(model.doseWarnings[later.id]?.rolling == .exceeded(4))
		#expect(model.rollingWarningEntries(for: later).map(\.id) == [earlier.id, later.id])

		#expect(await model.updateEvent(later, newDate: today.addingTimeInterval(5 * 3_600), newAmount: 1))
		#expect(model.doseWarnings[later.id] == nil)
		medication.maximumDoseAmount = 0.5
		try await store.updateMedication(medication)
		await model.refreshAfterForeground()
		#expect(model.doseWarnings[later.id]?.singleDose == .exceeded(1))
		let updated = try #require(model.events.first { $0.id == later.id })
		#expect(await model.deleteEvent(updated))
		#expect(model.doseWarnings[later.id] == nil)

		try await store.addEvent(updated)
		await model.refreshAfterForeground()
		#expect(model.doseWarnings[later.id]?.singleDose == .exceeded(1))
		let logCoordinator = MedicationListViewModel(dataStore: store, defaults: defaults)
		#expect(await logCoordinator.undoLastQuickLog(eventID: later.id))
		await model.refreshAfterForeground()
		#expect(model.doseWarnings[later.id] == nil)
	}

	@Test func importAndRestartPreserveLimitsAndUseLocalSettingsOnMerge() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let source = DataStore(testIdentifier: "History-Limits-Export")
		var medication = createTestMedication()
		medication.maximumDoseAmount = 1
		let entry = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await source.addMedication(medication)
		try await source.addEvent(entry)
		let exported = try await source.exportDataAsJSON(redactNames: true, includeSettings: false)

		let destination = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		var existing = medication
		existing.maximumDoseAmount = 3
		try await destination.addMedication(existing)
		try await destination.importDataFromJSON(exported, mergeExisting: true)
		let model = MedicationHistoryViewModel(dataStore: destination, defaults: defaults)
		#expect(model.doseWarnings[entry.id] == nil)

		try await destination.importDataFromJSON(exported)
		await model.refreshAfterForeground()
		#expect(model.doseWarnings[entry.id]?.singleDose == .exceeded(2))
		let reopened = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		let reopenedModel = MedicationHistoryViewModel(dataStore: reopened, defaults: defaults)
		#expect(reopenedModel.doseWarnings.isEmpty)
		await reopenedModel.refreshAfterForeground()
		#expect(reopenedModel.doseWarnings[entry.id]?.singleDose == .exceeded(2))
	}

	@Test func rolledBackDoseDoesNotCreateHistoryWarning() async throws {
		enum InjectedError: Error { case rollback }
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		var failNextCommit = false
		let store = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name, transactionFault: { phase in
			if failNextCommit, phase == .beforeCommit { throw InjectedError.rollback }
		})
		var medication = createTestMedication()
		medication.maximumDoseAmount = 1
		try await store.addMedication(medication)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		let entry = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		failNextCommit = true
		await #expect(throws: InjectedError.rollback) { try await store.addEvent(entry) }
		#expect(model.doseWarnings.isEmpty)
		await model.refreshAfterForeground()
		#expect(model.doseWarnings.isEmpty)
		#expect(model.events.isEmpty)
	}

	@Test func rejectedHistoryEditRefreshesWarningsFromAnExternalCommit() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let store = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		let other = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		var medication = createTestMedication()
		medication.maximumDoseAmount = 1
		let entry = createTestEvent(medication: medication, amount: 1, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(entry)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		await model.refreshAfterForeground()
		#expect(model.doseWarnings.isEmpty)

		try await other.editEvent(id: entry.id) { $0.dose?.amount = 2 }
		#expect(model.doseWarnings.isEmpty)
		#expect(await model.updateEvent(entry, newAmount: 3) == false)
		#expect(model.events.first(where: { $0.id == entry.id })?.dose?.amount == 2)
		#expect(model.doseWarnings[entry.id]?.singleDose == .exceeded(2))
	}

	@Test func historyBootstrapCannotSeeLegacyLimitsFromAnUncommittedImport() async throws {
		enum InjectedError: Error { case rollback }
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let medication = createTestMedication()
		let entry = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		let defaults = defaults
		var duringCommit: (() throws -> Void)?
		let store = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name, transactionFault: { phase in
			if phase == .beforeCommit { try duringCommit?() }
		})
		try await store.addMedication(medication)
		try await store.addEvent(entry)
		duringCommit = { [weak store] in
			#expect(defaults.data(forKey: UserDefaultsKeys.medicationSafetyProfiles) != nil)
			let store = try #require(store)
			let fresh = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
			#expect(fresh.events.count == 1)
			#expect(fresh.doseWarnings.isEmpty)
			throw InjectedError.rollback
		}
		var settings = AppSettings()
		settings.medicationSafetyProfiles = [medication.id.uuidString: MedicationSafetyProfile(maxDailyAmount: 1)]
		let encoded = JSONEncoder()
		encoded.dateEncodingStrategy = .iso8601
		let backup = try encoded.encode(DataExport(medications: [medication], events: [entry], exportDate: .now,
			appVersion: "1.3.0", dataVersion: nil, settings: settings))
		await #expect(throws: InjectedError.rollback) {
			try await store.importDataFromJSON(backup, mergeExisting: true, applySettings: true)
		}
		#expect(defaults.data(forKey: UserDefaultsKeys.medicationSafetyProfiles) == nil)

		duringCommit = nil
		try await store.importDataFromJSON(backup, mergeExisting: true, applySettings: true)
		let fresh = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		#expect(fresh.doseWarnings[entry.id]?.rolling == .exceeded(2))
	}

	@Test("EnsureValidSelection defaults to all medications")
	func ensureValidSelectionDefaultsToAll() async throws {
		clearStoredSelection()
		let medication = createTestMedication()
		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-SelectionAll")
		try? await dataStore.addMedication(medication)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		#expect(viewModel.selectedMedicationID == "all")
		#expect(viewModel.isShowingAllMedications)
	}

	@Test("Selected medication resolves when a medication ID is provided")
	func selectedMedicationResolvesProvidedID() async throws {
		clearStoredSelection()
		let medication = createTestMedication()
		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-SelectionSpecific")
		try? await dataStore.addMedication(medication)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		#expect(viewModel.selectedMedication?.id == medication.id)
		#expect(viewModel.isShowingAllMedications == false)
	}

	@Test("Grouped history filters to selected medication and sorts newest day first")
	func groupedHistoryFiltersAndSorts() async throws {
		clearStoredSelection()
		let med1 = createTestMedication(quantity: 8)
		let med2 = ANMedicationConcept(
			clinicalName: "Cetirizine",
			quantity: 20,
			prescribedUnit: .tablet,
			prescribedDoseAmount: 1
		)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-GroupedHistory")
		try? await dataStore.addMedication(med1)
		try? await dataStore.addMedication(med2)

		let todayEvent = createTestEvent(medication: med1, amount: 1.0, unit: .tablet)
		let yesterdayEvent = ANEventConcept(
			eventType: .doseTaken,
			medication: med1,
			dose: ANDoseConcept(amount: 1.0, unit: .tablet),
			date: Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
		)
		let otherMedicationEvent = createTestEvent(medication: med2, amount: 1.0, unit: .tablet)

		try? await dataStore.addEvent(todayEvent)
		try? await dataStore.addEvent(yesterdayEvent)
		try? await dataStore.addEvent(otherMedicationEvent)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: med1.id.uuidString, defaults: defaults)

		#expect(viewModel.groupedHistory.count == 2)
		#expect(viewModel.groupedHistory.first?.entries.first?.medication?.id == med1.id)
		#expect(viewModel.groupedHistory.allSatisfy { $0.entries.allSatisfy { $0.medication?.id == med1.id } })
	}

	@Test("All medication history totals positive recorded amounts by day, medication ID, and unit")
	func dailyTotalsFollowDisplayedHistory() throws {
		let first = createTestMedication()
		let second = createTestMedication()
		let third = createTestMedication()
		let unused = createTestMedication()
		let store = DataStore(testIdentifier: "History-Totals-\(UUID().uuidString)")
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let now = Date(timeIntervalSince1970: 1_800_000_000)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults,
			calendar: { calendar }, now: { now })
		let dates = try (0...2).map { offset in
			try #require(calendar.date(byAdding: .day, value: -offset, to: now))
		}

		func entry(_ medication: ANMedicationConcept, _ amount: Double, _ unit: ANUnitConcept, day: Int) -> ANEventConcept {
			var event = createTestEvent(medication: medication, amount: amount, unit: unit)
			event.date = dates[day]
			return event
		}

		let editedEntry = entry(first, 2.5, .milligram, day: 0)
		var noDose = entry(unused, 4, .milligram, day: 0)
		noDose.dose = nil
		model.events = [
			editedEntry,
			entry(first, 2.5, .milligram, day: 0),
			entry(unused, 0, .milligram, day: 0),
			entry(unused, -1, .milligram, day: 0),
			entry(unused, .infinity, .milligram, day: 0),
			noDose,
			entry(first, 2.5, .milligram, day: 1),
			entry(second, 10, .milligram, day: 1),
			entry(second, 1, .tablet, day: 1),
			entry(first, 5, .milligram, day: 2),
			entry(second, 10, .milligram, day: 2),
			entry(third, 3, .milligram, day: 2)
		]

		let groups = model.groupedHistory
		#expect(groups.map { $0.medicationTotals.count } == [1, 2, 3])
		#expect(groups.first?.medicationTotals.first?.amounts == [.milligram: 5])
		let secondDay = try #require(groups.dropFirst().first)
		#expect(secondDay.medicationTotals.first { $0.id == second.id }?.amounts == [.milligram: 10, .tablet: 1])
		#expect(secondDay.medicationTotals.first { $0.id == first.id }?.amounts == [.milligram: 2.5])

		var edited = editedEntry
		edited.dose = ANDoseConcept(amount: 5, unit: .milligram)
		model.events = model.events.map { $0.id == edited.id ? edited : $0 }
		#expect(model.groupedHistory.first?.medicationTotals.first?.amounts == [.milligram: 7.5])
		model.events.removeAll { $0.id == edited.id }
		#expect(model.groupedHistory.first?.medicationTotals.first?.amounts == [.milligram: 2.5])
		model.selectedMedicationID = second.id.uuidString
		#expect(model.groupedHistory.map { $0.medicationTotals.map(\.id) } == [[second.id], [second.id]])
	}

	@Test("A moved entry keeps its saved identity and highlights only changed visible medication subtotals")
	func movedEntryFeedback() throws {
		let store = DataStore(testIdentifier: "History-Feedback-\(UUID().uuidString)")
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let now = Date(timeIntervalSince1970: 1_800_000_000)
		let today = calendar.startOfDay(for: now)
		let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
		let medication = ANMedicationConcept(clinicalName: "Synthetic A")
		let other = ANMedicationConcept(clinicalName: "Synthetic B")
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults,
			calendar: { calendar }, now: { now })
		var entry = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 2, unit: .tablet), date: today)
		let remaining = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 1, unit: .tablet), date: today)
		let unrelated = ANEventConcept(eventType: .doseTaken, medication: other, dose: ANDoseConcept(amount: 1, unit: .tablet), date: yesterday)
		model.events = [entry, remaining, unrelated]
		let before = model.groupedHistory

		entry.date = yesterday
		model.events = [entry, remaining, unrelated]

		#expect(model.savedEntryLocation(id: entry.id) == .visible(entry.id))
		#expect(model.changedSubtotals(since: before, for: entry.id) == [
			.init(day: today, medicationID: medication.id),
			.init(day: yesterday, medicationID: medication.id)
		])

		let beforeNote = model.groupedHistory
		entry.note = "Synthetic note"
		model.events = [entry, remaining, unrelated]
		#expect(model.changedSubtotals(since: beforeNote, for: entry.id).isEmpty)

		let beforeDelete = model.groupedHistory
		model.events.removeAll { $0.id == entry.id }
		#expect(model.changedSubtotals(since: beforeDelete, for: entry.id).isEmpty)
		#expect(model.savedEntryLocation(id: entry.id) == .unavailable)
	}

	@Test("Saved entry outside the current date filter reports its actual saved date")
	func filteredSavedEntryFeedback() throws {
		let store = DataStore(testIdentifier: "History-Filtered-Feedback-\(UUID().uuidString)")
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let now = Date(timeIntervalSince1970: 1_800_000_000)
		let outside = try #require(calendar.date(byAdding: .day, value: -20, to: now))
		let medication = ANMedicationConcept(clinicalName: "Synthetic")
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults,
			calendar: { calendar }, now: { now })
		model.dateFilter = .period(.fourteenDays)
		var entry = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 2, unit: .tablet), date: now)
		let remaining = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 1, unit: .tablet), date: now)
		model.events = [entry, remaining]
		let before = model.groupedHistory

		entry.date = outside
		model.events = [entry, remaining]

		#expect(model.savedEntryLocation(id: entry.id) == .outsideFilters(outside))
		#expect(model.changedSubtotals(since: before, for: entry.id) == [
			.init(day: calendar.startOfDay(for: now), medicationID: medication.id)
		])
		#expect(model.dateFilter == .period(.fourteenDays))

		let second = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 3, unit: .tablet), date: now)
		model.events.append(second)
		let beforeDelete = model.groupedHistory
		model.events.removeAll { $0.id == remaining.id }
		#expect(model.changedSubtotals(since: beforeDelete, for: remaining.id) == [
			.init(day: calendar.startOfDay(for: now), medicationID: medication.id)
		])
	}

	@Test("History cache follows selection changes and replacements with the same event identity")
	func groupedHistoryInvalidatesForSelectionAndEventEdits() async throws {
		let first = createTestMedication()
		let second = createTestMedication()
		let store = DataStore(testIdentifier: "History-Cache-\(UUID().uuidString)")
		try await store.addMedication(first)
		try await store.addMedication(second)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: first.id.uuidString, defaults: defaults)
		let event = createTestEvent(medication: first, amount: 1, unit: .tablet)
		let secondEvent = createTestEvent(medication: second, amount: 2, unit: .tablet)
		model.events = [event, secondEvent]
		#expect(model.groupedHistory.flatMap(\.entries).map(\.id) == [event.id])
		model.selectedMedicationID = second.id.uuidString
		#expect(model.groupedHistory.flatMap(\.entries).map(\.id) == [secondEvent.id])
		var edited = secondEvent
		edited.date = Calendar.current.date(byAdding: .day, value: -2, to: event.date) ?? event.date
		edited.dose = ANDoseConcept(amount: 3, unit: .tablet)
		model.events = [event, edited]
		#expect(model.groupedHistory.first?.day == Calendar.current.startOfDay(for: edited.date))
		#expect(model.groupedHistory.first?.entries.first?.dose?.amount == 3)
		model.selectedMedicationID = "all"
		#expect(model.groupedHistory.flatMap(\.entries).count == 2)
	}

	@Test("History observes newly saved doses without polling", .timeLimit(.minutes(1)))
	func historyObservesSavedDose() async throws {
		let medication = createTestMedication(quantity: 10)
		let store = DataStore(testIdentifier: "History-ObservedDose-\(UUID().uuidString)")
		try await store.addMedication(medication)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: medication.id.uuidString, defaults: defaults)
		#expect(model.groupedHistory.isEmpty)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		let updates = AsyncStream<[ANEventConcept]>.makeStream(bufferingPolicy: .bufferingNewest(1))
		let subscription = model.$events.sink { updates.continuation.yield($0) }
		let observation = Task { @MainActor in
			for await events in updates.stream {
				if events.contains(where: { $0.id == event.id }) { return }
			}
		}
		defer {
			observation.cancel()
			subscription.cancel()
			updates.continuation.finish()
		}
		try await store.recordDose(event)
		await observation.value
		#expect(model.groupedHistory.first?.entries.first?.id == event.id)
		#expect(model.medications.first?.quantity == 8)
	}

	@Test("History receives a cold store load and keeps the requested medication", .timeLimit(.minutes(1)))
	func historyObservesColdStoreLoad() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-ColdLoad-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let medication = createTestMedication()
		let writer = DataStore(storageDirectory: directory)
		try await writer.addMedication(medication)
		let event = createTestEvent(medication: medication, amount: 1, unit: .tablet)
		try await writer.addEvent(event)
		let reader = DataStore(storageDirectory: directory)
		let model = MedicationHistoryViewModel(dataStore: reader, selectedMedicationID: medication.id.uuidString, defaults: defaults)
		let updates = AsyncStream<[ANEventConcept]>.makeStream(bufferingPolicy: .bufferingNewest(1))
		let subscription = model.$events.sink { updates.continuation.yield($0) }
		defer {
			subscription.cancel()
			updates.continuation.finish()
		}
		for await events in updates.stream {
			if events.contains(where: { $0.id == event.id }) { break }
		}
		#expect(model.selectedMedicationID == medication.id.uuidString)
		#expect(model.groupedHistory.first?.entries.first?.id == event.id)
	}

	@Test("History clock refresh redraws date labels without a store mutation")
	func clockRefreshPublishesPresentationChange() async throws {
		let store = DataStore(testIdentifier: "History-Clock-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: medication.id.uuidString, notificationCenter: NotificationCenter(), defaults: defaults)
		var refreshes = 0
		let subscription = model.objectWillChange.sink { refreshes += 1 }
		defer { subscription.cancel() }
		model.refreshForClockChange()
		#expect(refreshes == 1)
		#expect(model.groupedHistory.isEmpty)
	}

	@Test("History foreground refresh loads doses saved by another store")
	func foregroundRefreshLoadsExternalDose() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-Foreground-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let reader = DataStore(storageDirectory: directory)
		let medication = createTestMedication(quantity: 10)
		try await reader.addMedication(medication)
		let model = MedicationHistoryViewModel(dataStore: reader, selectedMedicationID: medication.id.uuidString, notificationCenter: NotificationCenter(), defaults: defaults)
		await model.refreshAfterForeground()
		#expect(model.groupedHistory.isEmpty)
		let writer = DataStore(storageDirectory: directory)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await writer.recordDose(event)
		await model.refreshAfterForeground()
		#expect(model.groupedHistory.first?.entries.first?.id == event.id)
		#expect(model.medications.first?.quantity == 8)
	}

	@Test("A retained History model adopts the medication selection restored with an import")
	func liveRestoreReconcilesSelection() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-Restore-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		let previous = createTestMedication()
		let restored = createTestMedication()
		try await store.addMedication(previous)
		defaults.set(previous.id.uuidString, forKey: UserDefaultsKeys.historySelectedMedicationID)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		#expect(model.selectedMedication?.id == previous.id)

		var settings = AppSettings()
		settings.historySelectedMedicationID = restored.id.uuidString
		let export = DataExport(medications: [restored], events: [], exportDate: .now,
			appVersion: "1.3", dataVersion: "1.0", settings: settings)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		try await store.importDataFromJSON(encoder.encode(export), applySettings: true)
		await model.refreshAfterForeground()

		#expect(model.selectedMedication?.id == restored.id)
		#expect(defaults.string(forKey: UserDefaultsKeys.historySelectedMedicationID) == restored.id.uuidString)
	}

	@Test("Date-only edits preserve a missing amount and tracked stock")
	func dateEditPreservesMissingDose() async throws {
		let store = DataStore(testIdentifier: "History-Sparse-\(UUID().uuidString)")
		let medication = ANMedicationConcept(clinicalName: "Example", quantity: 10, prescribedUnit: .unit)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, date: .now)
		try await store.addMedication(medication)
		try await store.addEvent(event)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults)
		let newDate = event.date.addingTimeInterval(-3600)

		#expect(await model.updateEvent(event, newDate: newDate))
		let saved = try #require(store.events.first)
		#expect(saved.date == newDate)
		#expect(saved.dose == nil)
		#expect(store.medications.first?.quantity == 10)
		#expect(model.groupedHistory.first?.medicationTotals.isEmpty == true)
	}

	@Test("Date and note edits preserve exact fractional stock", .tags(.coreDataIntegrity, .persistence, .unit))
	func dateAndNoteEditsDoNotRoundStock() async throws {
		let store = DataStore(testIdentifier: "History-Fractional-Stock-\(UUID().uuidString)")
		let medication = createTestMedication(quantity: 0.3)
		let event = createTestEvent(medication: medication, amount: 0.1, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(event)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)

		#expect(await model.updateEvent(event, newDate: event.date.addingTimeInterval(-60)))
		#expect(await model.updateEventNote(event, text: "Updated note"))
		#expect(store.medications.first?.quantity == 0.3)
		#expect(store.events.first?.dose == event.dose)
	}

	@Test("A stale amount edit cannot be combined with a concurrently changed unit", .tags(.coreDataIntegrity, .persistence, .unit))
	func staleAmountCannotAdoptNewUnit() async throws {
		let store = DataStore(testIdentifier: "History-StaleAmount-\(UUID().uuidString)")
		let medication = createTestMedication()
		let original = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(original)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		var concurrent = original
		concurrent.dose?.unit = .milligram
		try await store.updateEvent(concurrent)
		let stock = store.medications.first?.quantity

		let requestedDate = original.date.addingTimeInterval(-60)
		#expect(!(await model.updateEvent(original, newDate: requestedDate, newAmount: 3)))
		#expect(model.mutationError != nil)
		#expect(store.events.first == concurrent)
		#expect(store.medications.first?.quantity == stock)
	}

	@Test("A stale History editor cannot overwrite a concurrently changed note or date")
	func overlappingDateAndNoteEditsConflict() async throws {
		let store = DataStore(testIdentifier: "History-StaleNoteAndDate-\(UUID().uuidString)")
		let medication = createTestMedication()
		let original = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(original)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		var concurrent = original
		concurrent.date = original.date.addingTimeInterval(-60)
		concurrent.note = "Other writer"
		try await store.updateEvent(concurrent)

		#expect(!(await model.updateEvent(original, newDate: original.date.addingTimeInterval(-120))))
		#expect(!(await model.updateEventNote(original, text: "Stale draft")))
		#expect(store.events.first == concurrent)
	}

	@Test("A stale History delete cannot remove a same-ID replacement", .tags(.coreDataIntegrity, .persistence, .unit))
	func staleDeleteLeavesReplacementIntact() async throws {
		let store = DataStore(testIdentifier: "History-StaleDelete-\(UUID().uuidString)")
		let medication = createTestMedication()
		let original = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(original)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		var replacement = original
		replacement.dose?.amount = 4
		try await store.updateEvent(replacement)
		let stock = store.medications.first?.quantity

		#expect(!(await model.deleteEvent(original)))
		#expect(store.events.first == replacement)
		#expect(store.medications.first?.quantity == stock)
	}

	@Test("History can edit the date and note of a legacy zero dose without inventing stock", .tags(.coreDataIntegrity, .persistence, .unit))
	func editingLegacyZeroDosePreservesIt() async throws {
		let store = DataStore(testIdentifier: "History-LegacyZero-\(UUID().uuidString)")
		let medication = createTestMedication(quantity: 10)
		let original = createTestEvent(medication: medication, amount: 0, unit: .tablet)
		try await store.addMedication(medication)
		try await store.addEvent(original)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		let newDate = original.date.addingTimeInterval(-60)

		#expect(await model.updateEvent(original, newDate: newDate))
		#expect(await model.updateEventNote(original, text: "Correction"))
		#expect(!(await model.updateEvent(original, newAmount: -1)))
		let saved = try #require(store.events.first)
		#expect(saved.date == newDate)
		#expect(saved.note == "Correction")
		#expect(saved.dose == original.dose)
		#expect(store.medications.first?.quantity == 10)
	}

	@Test("History patches the latest saved fields when a second store changes the same entry")
	func editPreservesUnchangedFieldsFromOtherStore() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("History-Edit-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let reader = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		let medication = createTestMedication()
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await reader.addMedication(medication)
		try await reader.recordDose(event)
		let model = MedicationHistoryViewModel(dataStore: reader, selectedMedicationID: "all", defaults: defaults)
		await model.refreshAfterForeground()
		let writer = DataStore(storageDirectory: directory, defaults: defaults, defaultsDomainName: preferences.name)
		var concurrent = event
		concurrent.dose?.amount = 3.25
		concurrent.note = try DoseReflectionCodec.encode(DoseReflection(reason: "New context", note: "Other writer"))
		try await writer.updateEvent(concurrent)

		let movedDate = event.date.addingTimeInterval(-60)
		#expect(await model.updateEvent(event, newDate: movedDate))
		let moved = try #require(reader.events.first)
		#expect(moved.date == movedDate)
		#expect(moved.dose == concurrent.dose)
		#expect(moved.note == concurrent.note)

		concurrent = moved
		concurrent.dose?.amount = 4
		concurrent.note = try DoseReflectionCodec.encode(DoseReflection(reason: "New context", effectiveness: 4, note: "Other writer"))
		try await writer.updateEvent(concurrent)
		#expect(await model.updateEventNote(moved, text: "My note"))
		#expect(await model.updateEventNote(moved, text: "My note"))
		let saved = try #require(reader.events.first)
		#expect(saved.dose == concurrent.dose)
		#expect(saved.date == movedDate)
		#expect(DoseReflectionCodec.reflection(from: saved.note)?.reason == "New context")
		#expect(DoseReflectionCodec.reflection(from: saved.note)?.effectiveness == 4)
		#expect(DoseReflectionCodec.displayNote(from: saved.note) == "My note")
		#expect(reader.medications.first?.quantity == 6)
	}

	// MARK: - Dose Increase Tests
	@Test("A missing history entry reports failure without changing medication quantity")
	func missingEntryCannotChangeQuantity() async throws {
		let medication = createTestMedication(quantity: 10)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		let dataStore = DataStore(testIdentifier: "History-MissingEntry-\(UUID().uuidString)")
		try await dataStore.addMedication(medication)
		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		let saved = await viewModel.updateEvent(event, newDate: event.date, newAmount: 3, newUnit: .tablet)

		#expect(!saved)
		#expect(viewModel.mutationError != nil)
		#expect(!viewModel.isMutating)
		#expect(dataStore.events.isEmpty)
		#expect(dataStore.medications.first(where: { $0.id == medication.id })?.quantity == 10)
	}

	@Test("Deleting an entry twice restores quantity only once and reports the second failure")
	func duplicateDeleteCannotRestoreQuantityTwice() async throws {
		let medication = createTestMedication(quantity: 5)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		let dataStore = DataStore(testIdentifier: "History-DuplicateDelete-\(UUID().uuidString)")
		try await dataStore.addMedication(medication)
		try await dataStore.addEvent(event)
		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		let firstDeletion = await viewModel.deleteEvent(event)
		let secondDeletion = await viewModel.deleteEvent(event)

		#expect(firstDeletion)
		#expect(!secondDeletion)
		#expect(viewModel.mutationError != nil)
		#expect(!viewModel.isMutating)
		#expect(dataStore.events.isEmpty)
		#expect(dataStore.medications.first(where: { $0.id == medication.id })?.quantity == 7)
	}

	@Test("Update event with increased dose decreases medication quantity")
	func updateEventIncreaseDoseDecreasesQuantity() async throws {
		// Given: medication with quantity 10, event with dose 2
		let medication = createTestMedication(quantity: 10.0)
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event dose from 2 to 3
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 3.0, newUnit: .tablet)

		// Then: medication quantity should decrease by 1 (10 - 1 = 9)
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == 9.0, "Quantity should decrease from 10 to 9 when dose increases from 2 to 3")
	}

	// MARK: - Dose Decrease Tests
	@Test("Update event with decreased dose increases medication quantity")
	func updateEventDecreaseDoseIncreasesQuantity() async throws {
		// Given: medication with quantity 10, event with dose 3
		let medication = createTestMedication(quantity: 10.0)
		let event = createTestEvent(medication: medication, amount: 3.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event dose from 3 to 2
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 2.0, newUnit: .tablet)

		// Then: medication quantity should increase by 1 (10 + 1 = 11)
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == 11.0, "Quantity should increase from 10 to 11 when dose decreases from 3 to 2")
	}

	// MARK: - No Dose Change Tests
	@Test("Update event with same dose keeps quantity unchanged")
	func updateEventSameDoseKeepsQuantityUnchanged() async throws {
		// Given: medication with quantity 10, event with dose 2
		let medication = createTestMedication(quantity: 10.0)
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event with same dose (2.0)
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 2.0, newUnit: .tablet)

		// Then: medication quantity should remain 10
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == 10.0, "Quantity should remain 10 when dose doesn't change")
	}

	// MARK: - Date Change Tests
	@Test("Update event changes date correctly")
	func updateEventChangesDate() async throws {
		// Given: event with current date
		let medication = createTestMedication()
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event with new date
		let newDate = Date().addingTimeInterval(-3600) // 1 hour ago
		await viewModel.updateEvent(event, newDate: newDate, newAmount: 2.0, newUnit: .tablet)

		// Then: event date should be updated
		let updatedEvent = dataStore.events.first { $0.id == event.id }
		#expect(updatedEvent?.date.timeIntervalSince1970 == newDate.timeIntervalSince1970, "Event date should be updated to new date")
	}

	// MARK: - Unit Change Tests
	@Test("Update event changes unit correctly")
	func updateEventChangesUnit() async throws {
		// Given: event with tablet unit
		let medication = createTestMedication()
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event to use milliliter unit
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 2.0, newUnit: .milliliter)

		// Then: event unit should be updated
		let updatedEvent = dataStore.events.first { $0.id == event.id }
		#expect(updatedEvent?.dose?.unit == .milliliter, "Event unit should be updated to milliliter")
	}

	// MARK: - Edge Case Tests
	@Test("Update event with nil medication quantity doesn't crash")
	func updateEventWithNilQuantity() async throws {
		// Given: medication with nil quantity
		var medication = createTestMedication()
		medication.quantity = nil
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event dose
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 3.0, newUnit: .tablet)

		// Then: should not crash and medication quantity should remain nil
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == nil, "Quantity should remain nil when original quantity is nil")
	}

	@Test("Update event with large dose increase")
	func updateEventLargeDoseIncrease() async throws {
		// Given: medication with quantity 100, event with dose 1
		let medication = createTestMedication(quantity: 100.0)
		let event = createTestEvent(medication: medication, amount: 1.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event dose from 1 to 50
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 50.0, newUnit: .tablet)

		// Then: medication quantity should decrease by 49 (100 - 49 = 51)
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == 51.0, "Quantity should decrease from 100 to 51 when dose increases from 1 to 50")
	}

	@Test("Update event with fractional dose amounts")
	func updateEventFractionalDoses() async throws {
		// Given: medication with quantity 10.5, event with dose 0.5
		let medication = createTestMedication(quantity: 10.5)
		let event = createTestEvent(medication: medication, amount: 0.5, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)

		// When: update event dose from 0.5 to 1.5
		await viewModel.updateEvent(event, newDate: event.date, newAmount: 1.5, newUnit: .tablet)

		// Then: medication quantity should decrease by 1.0 (10.5 - 1.0 = 9.5)
		let updatedMedication = dataStore.medications.first { $0.id == medication.id }
		#expect(updatedMedication?.quantity == 9.5, "Quantity should decrease from 10.5 to 9.5 when dose increases from 0.5 to 1.5")
	}

	@Test("Turning off reflections persists for one medication and can be reversed")
	func perMedicationReflectionPreference() {
		let target = UUID()
		let other = UUID()
		var preferences = MedicationReflectionPreferences()
		#expect(preferences.isEnabled(for: target))
		preferences.setEnabled(false, for: target)
		defaults.set(preferences.rawValue, forKey: UserDefaultsKeys.disabledMedicationReflectionIDs)
		let reloaded = MedicationReflectionPreferences.read(from: defaults)
		#expect(!reloaded.isEnabled(for: target))
		#expect(reloaded.isEnabled(for: other))
		#expect(!reloaded.isEnabled(for: nil))
		preferences.setEnabled(true, for: target)
		#expect(preferences.isEnabled(for: target))
	}

	@Test("Disabling reflections rejects a stale reflection draft but leaves dose corrections available")
	func disabledMedicationRejectsReflectionDraft() async throws {
		let store = DataStore(testIdentifier: "History-DisabledReflection-\(UUID())")
		let medication = createTestMedication(quantity: 10)
		var event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		event.note = "Existing note"
		try await store.addMedication(medication)
		try await store.recordDose(event)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		let saved = try #require(store.events.first)

		var preferences = MedicationReflectionPreferences()
		preferences.setEnabled(false, for: medication.id)
		defaults.set(preferences.rawValue, forKey: UserDefaultsKeys.disabledMedicationReflectionIDs)
		let reflection = DoseReflection(reason: "New reason", note: "Existing note")

		#expect(!(await model.updateEvent(saved, newAmount: 3, newReflection: reflection)))
		#expect(store.events.first == saved)
		#expect(store.medications.first?.quantity == 8)
		#expect(await model.updateEvent(saved, newAmount: 3))
		#expect(store.events.first?.note == "Existing note")
		#expect(store.medications.first?.quantity == 7)
	}

	@Test("Reflecting on a dose preserves the legacy note, dose, stock, totals, and warnings")
	func reflectionOnlyPreservesDose() async throws {
		let store = DataStore(testIdentifier: "History-Reflection-\(UUID())")
		var medication = createTestMedication(quantity: 10)
		medication.maximumDailyDoseAmount = 1
		let conversion = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 250,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		medication.friendlyDoseConversion = conversion
		var event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		event.note = "Took with dinner"
		event.friendlyDoseConversion = conversion
		try await store.addMedication(medication)
		try await store.recordDose(event)
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", defaults: defaults)
		await model.refreshAfterForeground()
		let warnings = model.doseWarnings
		let totals = model.groupedHistory.flatMap(\.medicationTotals).map(\.amounts)
		let original = try #require(store.events.first)
		var reflection = try #require(DoseReflectionCodec.reflection(from: original.note))
		reflection.effectiveness = 4

		#expect(await model.updateEvent(original, newReflection: reflection))
		let saved = try #require(store.events.first)
		#expect(saved.id == original.id)
		#expect(saved.date == original.date)
		#expect(saved.dose == original.dose)
		#expect(saved.friendlyDoseConversion == conversion)
		#expect(DoseReflectionCodec.reflection(from: saved.note) == reflection)
		#expect(store.medications.first?.quantity == 8)
		#expect(!warnings.isEmpty)
		#expect(model.doseWarnings == warnings)
		#expect(model.groupedHistory.flatMap(\.medicationTotals).map(\.amounts) == totals)
	}

	@Test("A History edit commits the dose and reflection together and can retry safely")
	func combinedReflectionEditIsAtomic() async throws {
		let store = DataStore(testIdentifier: "History-CombinedReflection-\(UUID())")
		let medication = createTestMedication(quantity: 10)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		try await store.addMedication(medication)
		try await store.recordDose(event)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		let original = try #require(store.events.first)
		let reflection = DoseReflection(reason: "Headache", symptomSeverityAfter: 2)
		let newDate = original.date.addingTimeInterval(-60)

		#expect(!(await model.updateEvent(original, newDate: newDate, newAmount: -3, newReflection: reflection)))
		#expect(store.events.first == original)
		#expect(store.medications.first?.quantity == 8)
		#expect(await model.updateEvent(original, newDate: newDate, newAmount: 3, newReflection: reflection))
		#expect(await model.updateEvent(original, newDate: newDate, newAmount: 3, newReflection: reflection))
		let saved = try #require(store.events.first)
		#expect(saved.date == newDate)
		#expect(saved.dose?.amount == 3)
		#expect(DoseReflectionCodec.reflection(from: saved.note) == reflection)
		#expect(store.medications.first?.quantity == 7)
	}

	@Test("Reflection edits merge unrelated fields and reject an overlapping edit without changing the dose")
	func reflectionPatchPreservesConcurrentChanges() async throws {
		let store = DataStore(testIdentifier: "History-ReflectionConflict-\(UUID())")
		let medication = createTestMedication(quantity: 10)
		var event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		event.note = try DoseReflectionCodec.encode(DoseReflection(reason: "Original", note: "Keep this"))
		try await store.addMedication(medication)
		try await store.recordDose(event)
		let model = MedicationHistoryViewModel(dataStore: store, defaults: defaults)
		let original = try #require(store.events.first)
		#expect(await model.updateEvent(original, newReflection: DoseReflection(reason: "New reason", note: "Keep this")))
		let clearedNote = DoseReflection(reason: "Original")
		#expect(await model.updateEvent(original, newReflection: clearedNote))
		let latest = try #require(store.events.first)
		#expect(DoseReflectionCodec.reflection(from: latest.note) == DoseReflection(reason: "New reason"))

		let conflicting = DoseReflection(reason: "Another reason", note: "Keep this")
		#expect(!(await model.updateEvent(original, newAmount: 3, newReflection: conflicting)))
		#expect(store.events.first == latest)
		#expect(store.medications.first?.quantity == 8)
		#expect(model.mutationError != nil)
		#expect(await model.updateEvent(latest, newReflection: DoseReflection()))
		#expect(store.events.first?.note == nil)
	}

	@Test("Updating a history note preserves structured reflection data")
	func updateEventNotePreservesStructuredReflectionData() async throws {
		clearStoredSelection()
		let medication = createTestMedication(quantity: 10.0)
		var event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)
		event.note = try DoseReflectionCodec.encode(
			DoseReflection(
				reason: "Headache",
				symptomSeverityBefore: 6,
				symptomSeverityAfter: 2,
				effectiveness: 4,
				sideEffects: ["Sleepy"],
				note: "Original note"
			)
		)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-StructuredNote")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, defaults: defaults)
		await viewModel.updateEventNote(event, text: "Updated note")

		let storedEvent = try #require(dataStore.events.first { $0.id == event.id })
		let reflection = try #require(DoseReflectionCodec.reflection(from: storedEvent.note))
		#expect(reflection.reason == "Headache")
		#expect(reflection.effectiveness == 4)
		#expect(reflection.note == "Updated note")
	}

	@Test("Bulk deletion restores every dose for the same medication")
	func bulkDeleteRestoresEveryDoseForOneMedication() async throws {
		let medication = createTestMedication(quantity: 10)
		let today = Calendar.current.startOfDay(for: .now)
		let dataStore = DataStore(testIdentifier: "History-BulkSameMedication-\(UUID().uuidString)")
		try await dataStore.addMedication(medication)
		for (index, amount) in [2.0, 3.0].enumerated() {
			try await dataStore.addEvent(ANEventConcept(
				eventType: .doseTaken,
				medication: medication,
				dose: ANDoseConcept(amount: amount, unit: .tablet),
				date: today.addingTimeInterval(Double(index + 1) * 60)
			))
		}
		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		let deleted = await viewModel.deleteEvents(at: IndexSet([0, 1]), in: today)

		#expect(deleted)
		#expect(dataStore.events.isEmpty)
		#expect(dataStore.medications.first(where: { $0.id == medication.id })?.quantity == 15)
		#expect(viewModel.mutationError == nil)
	}

	@Test("Editing an event and its note keeps one record with the original identity", .tags(.coreDataIntegrity, .persistence, .unit))
	func eventUpdatesReplaceTheSameIDWithoutDuplicates() async throws {
		let medication = createTestMedication(quantity: 10)
		let event = createTestEvent(medication: medication, amount: 2, unit: .tablet)
		let dataStore = DataStore(testIdentifier: "History-UpsertIdentity-\(UUID().uuidString)")
		try await dataStore.addMedication(medication)
		try await dataStore.addEvent(event)
		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)
		let newDate = event.date.addingTimeInterval(-60)

		#expect(await viewModel.updateEvent(event, newDate: newDate, newAmount: 3, newUnit: .tablet))
		// A retry of the same change must neither duplicate the event nor adjust stock again.
		#expect(await viewModel.updateEvent(event, newDate: newDate, newAmount: 3, newUnit: .tablet))
		let refreshed = try #require(dataStore.events.first)
		#expect(await viewModel.updateEvent(refreshed, newAmount: 4))
		#expect(await viewModel.updateEventNote(event, text: "Updated note"))

		let storedEvent = try #require(dataStore.events.first)
		#expect(dataStore.events.count == 1)
		#expect(storedEvent.id == event.id)
		#expect(storedEvent.date == newDate)
		#expect(storedEvent.dose?.amount == 4)
		#expect(storedEvent.note == "Updated note")
		#expect(dataStore.medications.first(where: { $0.id == medication.id })?.quantity == 8)
	}

	@Test("Deleting an event restores medication quantity")
	func deleteEventRestoresMedicationQuantity() async throws {
		clearStoredSelection()
		let medication = createTestMedication(quantity: 5.0)
		let event = createTestEvent(medication: medication, amount: 2.0, unit: .tablet)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-DeleteEvent")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(event)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		await viewModel.deleteEvent(event)

		#expect(dataStore.events.isEmpty)
		#expect(dataStore.medications.first?.quantity == 7.0)
	}

	@Test("Deleting events by offset restores only the targeted event quantities")
	func deleteEventsByOffsetRestoresTargetedQuantities() async throws {
		clearStoredSelection()
		let medication = createTestMedication(quantity: 10.0)
		let today = Calendar.current.startOfDay(for: .now)
		let firstEvent = ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: ANDoseConcept(amount: 1.0, unit: .tablet),
			date: today.addingTimeInterval(3600)
		)
		let secondEvent = ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: ANDoseConcept(amount: 2.0, unit: .tablet),
			date: today.addingTimeInterval(7200)
		)

		let dataStore = DataStore(testIdentifier: "MedicationHistoryViewModelTests-DeleteOffsets")
		try? await dataStore.addMedication(medication)
		try? await dataStore.addEvent(firstEvent)
		try? await dataStore.addEvent(secondEvent)

		let viewModel = MedicationHistoryViewModel(dataStore: dataStore, selectedMedicationID: medication.id.uuidString, defaults: defaults)

		await viewModel.deleteEvents(at: IndexSet(integer: 0), in: today)

		#expect(dataStore.events.count == 1)
		#expect(dataStore.medications.first?.quantity == 12.0)
	}
	@Test("All History chooser excludes archived medications and keeps list order")
	func allHistoryLogChoices() {
		let previousSelection = defaults.object(forKey: UserDefaultsKeys.historySelectedMedicationID)
		defer { defaults.set(previousSelection, forKey: UserDefaultsKeys.historySelectedMedicationID) }
		let store = DataStore(testIdentifier: "History-Chooser-\(UUID().uuidString)")
		let model = MedicationHistoryViewModel(dataStore: store, selectedMedicationID: "all", notificationCenter: NotificationCenter(), defaults: defaults)
		let first = ANMedicationConcept(clinicalName: "Synthetic Z")
		let second = ANMedicationConcept(clinicalName: "Synthetic A")
		var archived = ANMedicationConcept(clinicalName: "Synthetic archived")
		archived.isArchived = true
		model.medications = [first, archived, second]
		#expect(model.isShowingAllMedications)
		#expect(model.logDosePickerMedications.map(\.id) == [first.id, second.id])
		model.medications = [archived]
		#expect(model.logDosePickerMedications.isEmpty)
	}

}
