// MedicationTrendsViewModelTests.swift
// Comprehensive unit tests for MedicationTrendsViewModel

import ANModelKit
@testable import AsNeeded
import Foundation
import Combine
import Testing

@MainActor
@Suite("MedicationTrendsViewModel Tests", .tags(.medication, .viewModel, .trends, .unit))
struct MedicationTrendsViewModelTests {
	// MARK: - Activity and automatic visualization
	@Test("Automatic compares recorded dates within the selected window", arguments: [
		[1], [1, 1], [1, 2], [1, 1, 2, 2, 3, 3], [1, 1, 2, 2, 3, 4], Array(1...10) + Array(1...8)
	])
	func activityBoundary(offsets: [Int]) async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
		let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
		let store = DataStore(testIdentifier: UUID().uuidString)
		let med = createTestMedication()
		try await store.addMedication(med)
		for (index, offset) in offsets.enumerated() {
			let date = try #require(calendar.date(byAdding: .day, value: -offset, to: today))
			try await store.addEvent(createTestEvent(medication: med, date: date.addingTimeInterval(Double(index) * 60),
				amount: 0.5, unit: .tablet))
		}
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: med.id,
			calendar: { calendar }, now: { today })
		let range = try #require(TrendsPeriod.fourteenDays.range(calendar: calendar, now: today))
		let result = model.activity(in: range, mode: .friendly)
		#expect(result.entryCount == offsets.count)
		#expect(result.days.count == Set(offsets).count)
		#expect(result.days.map(\.date) == result.days.map(\.date).sorted(by: >))
		for day in result.days {
			#expect(day.entries.map(\.date) == day.entries.map(\.date).sorted(by: >))
		}
		let series = try #require(result.series.first)
		#expect(series.totals.count == 14)
		#expect(series.totals.filter { $0.total > 0 }.count == result.days.count)
		#expect(series.totals.reduce(0.0) { $0 + $1.total } == Double(offsets.count) / 2)
		#expect(result.presentation(for: .automatic) == (Set(offsets).count >= 4 ? .chart : .timeline))
		for preference in [VisualizationType.timeline, .chart, .heatmap] {
			#expect(result.presentation(for: preference) == preference)
		}
		let yesterday = try #require(TrendsDateRange(start: range.end, end: range.end, calendar: calendar, now: today))
		let narrowed = model.activity(in: yesterday, mode: .friendly)
		#expect(narrowed.days.count == 1)
		#expect(narrowed.presentation(for: .automatic) == .timeline)
	}

	@Test("No history, today and other dates remain distinct across medication switches and deletes")
	func activityEmptyAndUndo() async throws {
		let calendar = Calendar.current
		let today = calendar.startOfDay(for: .now)
		let range = try #require(TrendsPeriod.fourteenDays.range(calendar: calendar, now: today))
		let store = DataStore(testIdentifier: UUID().uuidString)
		let first = createTestMedication()
		let other = createTestMedication(name: "Other")
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, now: { today })
		#expect(model.selectedMedication == nil)
		try await store.addMedication(first)
		try await store.addMedication(other)
		try await store.addEvent(.init(eventType: .reconcile, medication: first, dose: nil, date: range.end))
		try await store.addEvent(createTestEvent(medication: other, date: range.end, amount: 3, unit: .tablet))
		await model.refreshAfterForeground()
		model.selectedMedicationID = first.id
		#expect(model.emptyState == .noHistory)
		#expect(model.activity(in: range, mode: .friendly).days.isEmpty)
		let older = createTestEvent(medication: first, date: range.start.addingTimeInterval(-1), amount: 1, unit: .tablet)
		try await store.addEvent(older)
		await model.refreshAfterForeground()
		#expect(model.emptyState == .outsideRange)
		#expect(model.activity(in: range, mode: .friendly).days.isEmpty)
		let current = createTestEvent(medication: first, date: today, amount: 1, unit: .tablet)
		try await store.addEvent(current)
		await model.refreshAfterForeground()
		#expect(model.emptyState == .today)
		#expect(model.activity(in: range, mode: .friendly).days.isEmpty)
		let earliest = createTestEvent(medication: first, date: range.start, amount: 2, unit: .tablet)
		let latest = createTestEvent(medication: first, date: today.addingTimeInterval(-1), amount: 1, unit: .tablet)
		try await store.addEvent(latest)
		try await store.addEvent(earliest)
		await model.refreshAfterForeground()
		#expect(model.activity(in: range, mode: .friendly).days.map(\.date) == [range.end, range.start])
		model.selectedMedicationID = other.id
		#expect(model.activity(in: range, mode: .friendly).entryCount == 1)
		model.selectedMedicationID = first.id
		#expect(model.activity(in: range, mode: .friendly).entryCount == 2)
		try await store.deleteEvents(ids: [earliest.id, latest.id, current.id, older.id])
		await model.refreshAfterForeground()
		#expect(model.activity(in: range, mode: .friendly).days.isEmpty)
		#expect(model.emptyState == .noHistory)
	}

	@Test("Separate original units never contribute to the same bar or force an automatic chart")
	func incompatibleSeriesStayOnTimeline() async throws {
		let calendar = Calendar.current
		let today = calendar.startOfDay(for: .now)
		let store = DataStore(testIdentifier: UUID().uuidString)
		let med = createTestMedication()
		try await store.addMedication(med)
		let range = try #require(TrendsPeriod.thirtyDays.range(calendar: calendar, now: today))
		for index in 1...5 {
			let date = try #require(calendar.date(byAdding: .day, value: -index, to: today))
			try await store.addEvent(createTestEvent(medication: med, date: date, amount: 1, unit: index == 1 ? .puff : .tablet))
		}
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: med.id)
		for demo in [false, true] {
			let result = model.activity(in: range, mode: .friendly, recordedOnly: demo)
			#expect(result.presentation(for: .automatic) == .timeline)
			#expect(result.presentation(for: .chart) == .chart)
			#expect(result.series.map(\.entryCount).sorted() == [1, 4])
			#expect(!result.hasConversions)
		}
	}

	@Test("Refill notices never prompt for more logs when no stock is tracked")
	func refillNoticeRequiresActualSignal() async throws {
		let store = DataStore(testIdentifier: UUID().uuidString)
		let noStock = ANMedicationConcept(clinicalName: "Untracked")
		let lowStock = createTestMedication(quantity: 1)
		try await store.addMedication(noStock)
		try await store.addMedication(lowStock)
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: noStock.id)
		#expect(model.refillNotice == nil)
		model.selectedMedicationID = lowStock.id
		#expect(model.refillNotice?.lowStock == true)
	}

	@Test("Refill estimates follow the effective dose cutoff and calendar even after a chart change")
	func refillUsageClockAndCalendar() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
		let midnight = try #require(calendar.date(from: DateComponents(year: 2025, month: 4, day: 3)))
		var now = midnight
		let store = DataStore(testIdentifier: UUID().uuidString)
		let medication = createTestMedication()
		try await store.addMedication(medication)
		for (offset, amount) in [(-1800.0, 2.0), (1800.0, 4.0)] {
			try await store.addEvent(createTestEvent(medication: medication,
				date: midnight.addingTimeInterval(offset), amount: amount, unit: .tablet))
		}
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id,
			calendar: { calendar }, now: { now })
		#expect(model.refillProjection?.averageDailyUsage == 2)
		now = midnight.addingTimeInterval(1800)
		#expect(model.refillProjection?.averageDailyUsage == 3)
		let range = try #require(TrendsPeriod.fourteenDays.range(calendar: calendar, now: now))
		_ = model.activity(in: range, mode: .friendly)
		#expect(model.refillProjection?.averageDailyUsage == 3)
		now = midnight
		#expect(model.refillProjection?.averageDailyUsage == 2)
		now = midnight.addingTimeInterval(3600)
		#expect(model.refillProjection?.averageDailyUsage == 3)
		calendar.timeZone = try #require(TimeZone(secondsFromGMT: 7200))
		#expect(model.refillProjection?.averageDailyUsage == 6)
	}

	@Test("Refill notices use current stock, saved thresholds and time when usage is unchanged")
	func refillUsageRefreshesNotice() async throws {
		let store = DataStore(testIdentifier: UUID().uuidString)
		let safety = MedicationSafetyProfileStore(defaults: defaults, mirrorToSharedDefaults: false)
		var medication = createTestMedication()
		try await store.addMedication(medication)
		var now = Date(timeIntervalSince1970: 1_737_374_400)
		try await store.addEvent(createTestEvent(medication: medication, date: now.addingTimeInterval(-3600),
			amount: 1, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id,
			safetyProfileStore: safety, now: { now })
		let first = try #require(model.refillProjection?.projectedRunOutDate)
		#expect(model.refillNotice == nil)
		now = now.addingTimeInterval(60)
		#expect(model.refillProjection?.projectedRunOutDate == first.addingTimeInterval(60))
		safety.save(.init(lowStockThreshold: 120), for: medication.id)
		#expect(model.refillNotice?.lowStock == true)
		safety.save(.empty, for: medication.id)
		#expect(model.refillNotice == nil)
		medication.quantity = 1
		model.medications = [medication]
		#expect(model.refillNotice?.urgent == true)
	}

	@Test("An entry with no amount remains in the timeline without a fabricated bar")
	func missingAmount() throws {
		let event = ANEventConcept(eventType: .doseTaken, medication: createTestMedication(), dose: nil, date: .now)
		let result = MedicationTrendsViewModel.Activity(days: [.init(date: event.date, entries: [event])],
			entryCount: 1, series: [], hasConversions: false)
		#expect(!result.canPlot)
		#expect(result.presentation(for: .chart) == .timeline)
		#expect(event.recordedAmountText(mode: .friendly, demo: false) == String(localized: "No usable amount recorded"))
	}

	@Test("Last logged amount uses the recorded conversion and respects Demo Mode")
	func recordedAmount() throws {
		let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let event = ANEventConcept(eventType: .doseTaken, medication: createTestMedication(),
			dose: .init(amount: 1, unit: .tablet), date: .now, friendlyDoseConversion: mapping)
		#expect(event.recordedAmountText(mode: .friendly, demo: false) == "1 pill")
		#expect(event.recordedAmountText(mode: .measured, demo: false) == "500 mg")
		#expect(event.recordedAmountText(mode: .friendly, demo: true) == ANUnitConcept.unit.localizedCompactAmount(for: 1))
	}

	init() throws { preferences = try IsolatedTestPreferences() }

	@Test("Trends catches up with committed doses and Undo before showing the chart again")
	func hiddenTrendsCatchUp() async throws {
		let store = DataStore(testIdentifier: "Hidden-Trends-\(UUID())")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		let today = Calendar.current.startOfDay(for: .now)
		let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: today))
		let range = try #require(TrendsDateRange(start: yesterday, end: yesterday, calendar: .current, now: today))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id)
		await model.refreshAfterForeground()
		#expect(model.doseSeries(in: range, mode: .friendly, recordedOnly: true).isEmpty)
		#expect(model.refillProjection?.averageDailyUsage == 0)
		model.setTabActive(false)
		let event = createTestEvent(medication: medication, date: yesterday, amount: 2, unit: .tablet)
		try await store.addEvent(event)
		await model.refreshAfterForeground()
		#expect(model.events.isEmpty)
		model.setTabActive(true)
		#expect(model.events.map(\.id) == [event.id])
		#expect(model.refillProjection?.averageDailyUsage == 2)
		#expect(model.doseSeries(in: range, mode: .friendly, recordedOnly: true).first?.totals.first?.total == 2)
		model.setTabActive(false)
		try await store.deleteEvents(ids: [event.id])
		model.setTabActive(true)
		#expect(model.doseSeries(in: range, mode: .friendly, recordedOnly: true).isEmpty)
		#expect(model.refillProjection?.averageDailyUsage == 0)
	}

	@Test("Chart bars format repeated amounts once per render without reusing labels across units")
	func chartBarAccessibilityValues() {
		let group = RecordedDoseGroup.original(.tablet)
		let amounts = [0.0, 1.5, 1.5, 0.0, 1.5.nextUp, 1.0]
		let dates = amounts.indices.map { Date(timeIntervalSinceReferenceDate: Double($0) * 86400) }
		let series = MedicationTrendsViewModel.DoseSeries(group: group, totals: Array(zip(dates, amounts)), entryCount: 4)
		var calls: [Double] = []
		let bars = series.chartBars { amount in
			calls.append(amount)
			return group.text(for: amount)
		}
		#expect(calls == [0, 1.5, 1.5.nextUp, 1])
		#expect(bars.map(\.day) == dates)
		#expect(bars.map(\.total) == amounts)
		#expect(bars.map(\.amount) == amounts.map { group.text(for: $0) })

		let demo = RecordedDoseGroup.original(.unit)
		let refreshed = series.chartBars { demo.text(for: $0) }
		#expect(refreshed.map(\.amount) == amounts.map { demo.text(for: $0) })
	}

	@Test("Chart selection maps to the plotted local day across the spring clock change")
	func chartSelectionUsesPlottedDay() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
		let march8 = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
		let march9 = try #require(calendar.date(byAdding: .day, value: 1, to: march8))
		let noon = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: march8))
		let data = [(day: march8, total: 0.0), (day: march9, total: 1.25)]

		#expect(MedicationTrendsViewModel.chartPoint(at: noon, in: data, calendar: calendar)?.total == 0)
		#expect(MedicationTrendsViewModel.chartPoint(at: march9, in: data, calendar: calendar)?.total == 1.25)
		#expect(MedicationTrendsViewModel.chartPoint(at: march8.addingTimeInterval(-1), in: data, calendar: calendar) == nil)
		#expect(MedicationTrendsViewModel.chartPoint(at: nil, in: data, calendar: calendar) == nil)
	}

	@Test("Chart buckets retain both dates when the first midnight is skipped", .tags(.coreDataIntegrity))
	func chartBucketsAfterSkippedMidnight() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
		let localCalendar = calendar
		let start = try #require(calendar.date(from: DateComponents(year: 2018, month: 11, day: 4, hour: 12)))
		let end = try #require(calendar.date(byAdding: .day, value: 1, to: start))
		let now = try #require(calendar.date(byAdding: .day, value: 1, to: end))
		let range = try #require(TrendsDateRange(start: start, end: end, calendar: calendar, now: now))
		let store = DataStore(testIdentifier: "Trends-SkippedMidnight")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		try await store.addEvent(createTestEvent(medication: medication, date: end, amount: 2, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id,
			calendar: { localCalendar }, now: { now })
		let data = model.dailyTotals(in: range)
		#expect(data.map(\.day) == [calendar.startOfDay(for: start), calendar.startOfDay(for: end)])
		#expect(MedicationTrendsViewModel.chartPoint(at: end, in: data, calendar: calendar)?.total == 2)
	}

	@Test func conversionSeriesKeepDaysAndEntryCountsAcrossModes() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
		let yesterday = today.addingTimeInterval(-86_400)
		let previousDay = yesterday.addingTimeInterval(-86_400)
		let range = try #require(TrendsDateRange(start: previousDay, end: yesterday, calendar: calendar, now: today))
		let old = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let current = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 250,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let medication = createTestMedication()
		let store = DataStore(testIdentifier: "Trends-Series-\(UUID())")
		try await store.addMedication(medication)
		try await store.addEvent(.init(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 1, unit: .tablet), date: previousDay, friendlyDoseConversion: old))
		try await store.addEvent(.init(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 1, unit: .tablet), date: yesterday, friendlyDoseConversion: current))
		try await store.addEvent(createTestEvent(medication: medication, date: yesterday, amount: 1, unit: .capsule))
		try await store.addEvent(createTestEvent(medication: medication, date: today, amount: 8, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id,
			calendar: { calendar }, now: { today })
		let friendly = model.doseSeries(in: range, mode: .friendly)
		let measured = model.doseSeries(in: range, mode: .measured)
		#expect(friendly.count == 3)
		#expect(friendly.reduce(0) { $0 + $1.entryCount } == 3)
		#expect(measured.reduce(0) { $0 + $1.entryCount } == 3)
		for series in friendly + measured {
			#expect(series.totals.map(\.day) == [previousDay, yesterday])
		}
		#expect(measured.first { $0.group == .measured(.milligram) }?.totals.map(\.total) == [500, 250])
		#expect(measured.first { $0.group == .original(.capsule) }?.totals.map(\.total) == [0, 1])
	}

	@Test func recordedSeriesKeepOriginalNumbersAndSeparateIncompatibleTotals() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
		let yesterday = today.addingTimeInterval(-86_400)
		let range = try #require(TrendsDateRange(start: yesterday, end: yesterday, calendar: calendar, now: today))
		let original = try #require(ANFriendlyDoseConversion(friendlyUnit: .custom,
			customSingular: "Synthetic measure", customPlural: "Synthetic measures", measuredAmount: 500,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let updated = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 250,
			measuredUnit: .milligram, linkedCountUnit: .tablet))
		let medication = createTestMedication()
		let store = DataStore(testIdentifier: "Trends-Recorded-Series-\(UUID())")
		try await store.addMedication(medication)
		let entries = [
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 0.5, unit: .tablet),
				date: yesterday, friendlyDoseConversion: original),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet),
				date: yesterday, friendlyDoseConversion: updated),
			ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 0.25, unit: .gram),
				date: yesterday, friendlyDoseConversion: updated),
			createTestEvent(medication: medication, date: yesterday, amount: 2, unit: .capsule),
		]
		for event in entries { try await store.addEvent(event) }
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id,
			calendar: { calendar }, now: { today })

		for mode in DoseDisplayMode.allCases {
			let series = model.doseSeries(in: range, mode: mode, recordedOnly: true)
			#expect(series.compactMap { $0.totals.first?.total }.sorted() == [0.25, 0.5, 1, 2])
			#expect(series.map(\.entryCount) == [1, 1, 1, 1])
		}
		#expect(model.doseSeries(in: range, mode: .measured)
			.first { $0.group == .measured(.milligram) }?.totals.first?.total == 750)
	}

	private let preferences: IsolatedTestPreferences
	private var defaults: UserDefaults { preferences.defaults }

    // MARK: - Test Helpers
    private func clearStoredSelection() {
		defaults.removeObject(forKey: UserDefaultsKeys.trendsSelectedMedicationID)
    }

    private func createTestMedication(
        name: String = "TestMed",
        quantity: Double = 100.0,
        initialQuantity: Double? = nil,
        lastRefill: Date? = nil,
        nextRefill: Date? = nil,
        unit: ANUnitConcept = .tablet
    ) -> ANMedicationConcept {
        ANMedicationConcept(
            clinicalName: name,
            nickname: nil,
            quantity: quantity,
            initialQuantity: initialQuantity,
            lastRefillDate: lastRefill,
            nextRefillDate: nextRefill,
            prescribedUnit: unit,
            prescribedDoseAmount: 2.0
        )
    }

    private func createTestEvent(
        medication: ANMedicationConcept,
        date: Date,
        amount: Double,
        unit: ANUnitConcept
    ) -> ANEventConcept {
        let dose = ANDoseConcept(amount: amount, unit: unit)
        return ANEventConcept(
            eventType: .doseTaken,
            medication: medication,
            dose: dose,
            date: date
        )
    }

    // MARK: - Initialization Tests
    @Test("ViewModel initializes with empty medication list")
    func initializationEmpty() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-Empty")
		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults)

        #expect(viewModel.medications.isEmpty)
        #expect(viewModel.selectedMedicationID == nil)
    }

    @Test("ViewModel initializes with medications and selects first")
    func initializationWithMedications() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-Init")
        let medication = createTestMedication(name: "Aspirin")
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults)

        #expect(viewModel.medications.count == 1)
        #expect(viewModel.selectedMedicationID == medication.id)
    }

    @Test("ViewModel initializes with specific medication ID")
    func initializationWithSpecificID() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-SpecificID")
        let med1 = createTestMedication(name: "Med1")
        let med2 = createTestMedication(name: "Med2")
        try await dataStore.addMedication(med1)
        try await dataStore.addMedication(med2)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: med2.id)

        #expect(viewModel.selectedMedicationID == med2.id)
        #expect(viewModel.selectedMedication?.clinicalName == "Med2")
    }

    // MARK: - Selection Management Tests
    @Test("EnsureValidSelection selects first medication when none selected")
    func ensureValidSelectionNoneSelected() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-SelectFirst")
        let medication = createTestMedication(name: "FirstMed")
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults)
        viewModel.selectedMedicationIDString = "" // Clear selection

        viewModel.ensureValidSelection()

        #expect(viewModel.selectedMedicationID == medication.id)
    }

    @Test("EnsureValidSelection keeps valid selection")
    func ensureValidSelectionKeepsValid() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-KeepValid")
        let med1 = createTestMedication(name: "Med1")
        let med2 = createTestMedication(name: "Med2")
        try await dataStore.addMedication(med1)
        try await dataStore.addMedication(med2)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: med2.id)

        viewModel.ensureValidSelection()

        #expect(viewModel.selectedMedicationID == med2.id)
    }

    @Test("EnsureValidSelection changes invalid selection to first")
    func ensureValidSelectionInvalidToFirst() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-InvalidToFirst")
        let medication = createTestMedication(name: "ValidMed")
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults)
        viewModel.selectedMedicationIDString = UUID().uuidString // Invalid ID

        viewModel.ensureValidSelection()

        #expect(viewModel.selectedMedicationID == medication.id)
    }

    // MARK: - Event Filtering Tests
    @Test("Events filtered by medication ID")
    func eventsFilteredByMedicationID() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-EventFilter")
        let med1 = createTestMedication(name: "Med1")
        let med2 = createTestMedication(name: "Med2")
        try await dataStore.addMedication(med1)
        try await dataStore.addMedication(med2)

        let event1 = createTestEvent(medication: med1, date: Date(), amount: 1.0, unit: .tablet)
        let event2 = createTestEvent(medication: med2, date: Date(), amount: 2.0, unit: .tablet)
        try await dataStore.addEvent(event1)
        try await dataStore.addEvent(event2)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: med1.id)

        #expect(viewModel.events.count == 1)
        #expect(viewModel.events.first?.medication?.id == med1.id)
    }

    @Test("Events filtered by doseTaken type only")
    func eventsFilteredByDoseTakenType() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-DoseTakenOnly")
        let medication = createTestMedication(name: "TestMed")
        try await dataStore.addMedication(medication)

        let doseTakenEvent = createTestEvent(medication: medication, date: Date(), amount: 1.0, unit: .tablet)
        // Create a non-doseTaken event to verify it's filtered out
        let reconcileEvent = ANEventConcept(
            eventType: .reconcile,
            medication: medication,
            dose: nil,
            date: Date().addingTimeInterval(1)
        )
        try await dataStore.addEvent(doseTakenEvent)
        try await dataStore.addEvent(reconcileEvent)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        // Only doseTaken events should be included
        #expect(viewModel.events.count == 1)
        #expect(viewModel.events.first?.eventType == .doseTaken)
    }

    @Test("Events sorted by date ascending")
    func eventsSortedByDate() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-EventSort")
        let medication = createTestMedication(name: "TestMed")
        try await dataStore.addMedication(medication)

        let date1 = Date().addingTimeInterval(-3600) // 1 hour ago
        let date2 = Date().addingTimeInterval(-7200) // 2 hours ago
        let date3 = Date() // Now

        let event1 = createTestEvent(medication: medication, date: date1, amount: 1.0, unit: .tablet)
        let event2 = createTestEvent(medication: medication, date: date2, amount: 1.0, unit: .tablet)
        let event3 = createTestEvent(medication: medication, date: date3, amount: 1.0, unit: .tablet)

        try await dataStore.addEvent(event1)
        try await dataStore.addEvent(event2)
        try await dataStore.addEvent(event3)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let events = viewModel.events as? [ANEventConcept], events.count == 3 else {
            Issue.record("Expected 3 events")
            return
        }

        #expect(events[0].date < events[1].date)
        #expect(events[1].date < events[2].date)
    }

    // MARK: - Preferred Unit Tests
    @Test("PreferredUnit returns prescribed unit when available")
    func preferredUnitFromPrescribed() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-PreferredPrescribed")
        let medication = createTestMedication(name: "TestMed", unit: .milligram)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.preferredUnit == .milligram)
    }

    @Test("PreferredUnit returns event unit when prescribed unit unavailable")
    func preferredUnitFromEvent() async throws {
        clearStoredSelection()
        let dataStore = DataStore(testIdentifier: "TrendsVM-PreferredEvent")
        var medication = createTestMedication(name: "TestMed")
        medication.prescribedUnit = nil
        try await dataStore.addMedication(medication)

        let event = createTestEvent(medication: medication, date: Date(), amount: 5.0, unit: .milliliter)
        try await dataStore.addEvent(event)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.preferredUnit == .milliliter)
    }

    @Test("PreferredUnit returns nil when no units available")
    func preferredUnitNil() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-PreferredNil")
        var medication = createTestMedication(name: "TestMed")
        medication.prescribedUnit = nil
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.preferredUnit == nil)
    }

    // MARK: - Daily Totals Tests
    @Test("DailyTotals calculates correctly for single day")
    func dailyTotalsSingleDay() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DailySingle")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let today = try #require(Calendar.current.date(byAdding: .hour, value: -12, to: Calendar.current.startOfDay(for: Date())))
        let event1 = createTestEvent(medication: medication, date: today, amount: 2.0, unit: .tablet)
        let event2 = createTestEvent(medication: medication, date: today.addingTimeInterval(3600), amount: 3.0, unit: .tablet)
        try await dataStore.addEvent(event1)
        try await dataStore.addEvent(event2)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let dailyTotals = viewModel.dailyTotals(last: 1)

        guard let total = dailyTotals.first else {
            Issue.record("Expected daily total")
            return
        }

        #expect(total.total == 5.0)
    }

    @Test("DailyTotals includes zero days")
    func dailyTotalsIncludesZeroDays() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DailyZero")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let dailyTotals = viewModel.dailyTotals(last: 7)

        #expect(dailyTotals.count == 7)
        #expect(dailyTotals.allSatisfy { $0.total == 0.0 })
    }

    @Test("Pattern summary highlights clustered evening usage")
    func patternSummaryHighlightsClusteredEveningUsage() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-PatternSummary")
        let medication = createTestMedication(name: "PatternMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let today = Calendar.current.startOfDay(for: Date())
        for dayOffset in 0 ..< 4 {
            let baseDay = Calendar.current.date(byAdding: .day, value: -dayOffset, to: today) ?? today
            let eventDate = Calendar.current.date(byAdding: .hour, value: 21, to: baseDay) ?? baseDay
            try await dataStore.addEvent(createTestEvent(medication: medication, date: eventDate, amount: 2.0, unit: .tablet))
        }

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.patternSummary.contains("evening"))
    }

    @Test("DailyTotals calculates correct 14-day window")
    func dailyTotals14Days() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-Daily14")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let calendar = Calendar.current
        let today = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))

        for daysAgo in 0 ..< 14 {
            guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { continue }
            let event = createTestEvent(medication: medication, date: date, amount: 1.0, unit: .tablet)
            try await dataStore.addEvent(event)
        }

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let dailyTotals = viewModel.dailyTotals(last: 14)

        #expect(dailyTotals.count == 14)
        #expect(dailyTotals.allSatisfy { $0.total == 1.0 })
    }

    @Test("DailyTotals only counts matching units")
    func dailyTotalsMatchingUnitsOnly() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DailyUnits")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let today = try #require(Calendar.current.date(byAdding: .hour, value: -12, to: Calendar.current.startOfDay(for: Date())))
        let tabletEvent = createTestEvent(medication: medication, date: today, amount: 2.0, unit: .tablet)
        let mlEvent = createTestEvent(medication: medication, date: today, amount: 5.0, unit: .milliliter)
        try await dataStore.addEvent(tabletEvent)
        try await dataStore.addEvent(mlEvent)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let dailyTotals = viewModel.dailyTotals(last: 1)

        guard let total = dailyTotals.first else {
            Issue.record("Expected daily total")
            return
        }

        #expect(total.total == 2.0) // Only tablet counted
    }

	@Test("Trends cache follows selection and preferred medication unit changes")
	func derivedCacheInvalidatesForSelectionAndMedicationUnit() async throws {
		let store = DataStore(testIdentifier: "Trends-Cache-\(UUID().uuidString)")
		let first = createTestMedication(name: "First", unit: .tablet)
		var second = createTestMedication(name: "Second", unit: .tablet)
		try await store.addMedication(first)
		try await store.addMedication(second)
		let today = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)))
		try await store.addEvent(createTestEvent(medication: first, date: today, amount: 2, unit: .tablet))
		try await store.addEvent(createTestEvent(medication: second, date: today, amount: 3, unit: .tablet))
		try await store.addEvent(createTestEvent(medication: second, date: today, amount: 5, unit: .milliliter))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: first.id)
		#expect(model.dailyTotals(last: 1).first?.total == 2)
		#expect(model.refillProjection?.averageDailyUsage == 2)
		model.selectedMedicationID = second.id
		#expect(model.events.count == 2)
		#expect(model.dailyTotals(last: 1).first?.total == 3)
		#expect(model.refillProjection?.averageDailyUsage == 3)
		second.prescribedUnit = .milliliter
		model.medications = [first, second]
		#expect(model.dailyTotals(last: 1).first?.total == 5)
		#expect(model.refillProjection?.averageDailyUsage == 5)
		#expect(model.calendarHeatmapData(last: 1).first?.total == 5)
		#expect(model.dailyTotals(last: 0).isEmpty)
	}

	@Test("Trends invalidates cached totals for event-only edits", .timeLimit(.minutes(1)))
	func trendsObservesEventOnlyEdit() async throws {
		let store = DataStore(testIdentifier: "Trends-ObservedEdit-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		var event = createTestEvent(medication: medication, date: try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))), amount: 2, unit: .tablet)
		try await store.addEvent(event)
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id)
		#expect(model.dailyTotals(last: 1).first?.total == 2)
		#expect(model.refillProjection?.averageDailyUsage == 2)
		let updates = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
		let subscription = model.objectWillChange.sink { updates.continuation.yield(()) }
		let observation = Task { @MainActor in
			for await _ in updates.stream {
				if model.dailyTotals(last: 1).first?.total == 0 { return }
			}
		}
		defer {
			observation.cancel()
			subscription.cancel()
			updates.continuation.finish()
		}
		event.date = Calendar.current.date(byAdding: .day, value: -2, to: event.date) ?? event.date
		try await store.updateEvent(event)
		await observation.value
		#expect(model.dailyTotals(last: 1).first?.total == 0)
		#expect(model.calendarHeatmapData(last: 3).first?.total == 2)
		#expect(model.refillProjection?.averageDailyUsage == 2)
	}

	@Test("Trends receives cold loaded events and retains the requested medication", .timeLimit(.minutes(1)))
	func trendsObservesColdStoreLoad() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Trends-ColdLoad-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let medication = createTestMedication()
		let writer = DataStore(storageDirectory: directory)
		try await writer.addMedication(medication)
		let event = createTestEvent(medication: medication, date: try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))), amount: 2, unit: .tablet)
		try await writer.addEvent(event)
		let reader = DataStore(storageDirectory: directory)
		let model = MedicationTrendsViewModel(dataStore: reader, defaults: defaults, selectedMedicationID: medication.id)
		let updates = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
		let subscription = model.objectWillChange.sink { updates.continuation.yield(()) }
		defer {
			subscription.cancel()
			updates.continuation.finish()
		}
		if model.events.isEmpty {
			for await _ in updates.stream {
				if model.events.contains(where: { $0.id == event.id }) { break }
			}
		}
		#expect(model.selectedMedicationID == medication.id)
		#expect(model.dailyTotals(last: 1).first?.total == 2)
	}

	@Test("Trends advances its completed-day window after a clock refresh")
	func clockRefreshAdvancesDailyWindow() async throws {
		let store = DataStore(testIdentifier: "Trends-Clock-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
		var referenceDate = day
		try await store.addEvent(createTestEvent(medication: medication, date: day, amount: 2, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, notificationCenter: NotificationCenter(), now: { referenceDate })
		#expect(model.dailyTotals(last: 1).first?.total == 0)
		var refreshes = 0
		let subscription = model.objectWillChange.sink { refreshes += 1 }
		defer { subscription.cancel() }
		referenceDate = try #require(Calendar.current.date(byAdding: .day, value: 1, to: day))
		model.refreshForClockChange()
		#expect(refreshes == 1)
		#expect(model.dailyTotals(last: 1).first?.day == day)
		#expect(model.dailyTotals(last: 1).first?.total == 2)
	}

	@Test("Trends foreground refresh loads doses saved by another store")
	func foregroundRefreshLoadsExternalDose() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Trends-Foreground-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		let reader = DataStore(storageDirectory: directory)
		let medication = createTestMedication()
		try await reader.addMedication(medication)
		let model = MedicationTrendsViewModel(dataStore: reader, defaults: defaults, selectedMedicationID: medication.id, notificationCenter: NotificationCenter())
		await model.refreshAfterForeground()
		#expect(model.events.isEmpty)
		let writer = DataStore(storageDirectory: directory)
		let event = createTestEvent(medication: medication, date: try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))), amount: 2, unit: .tablet)
		try await writer.recordDose(event)
		await model.refreshAfterForeground()
		#expect(model.events.map(\.id) == [event.id])
		#expect(model.dailyTotals(last: 1).first?.total == 2)
	}

	@Test("90 complete days include exact bounds and respect daylight saving", arguments: [
		("2026-03-09T12:00:00Z", 23),
		("2026-11-02T12:00:00Z", 25)
	])
	func completeDayBoundariesAcrossDaylightSaving(reference: String, yesterdayHours: Int) async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
		let now = try #require(ISO8601DateFormatter().date(from: reference))
		let today = calendar.startOfDay(for: now)
		let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
		let oldest = try #require(calendar.date(byAdding: .day, value: -90, to: today))
		let store = DataStore(testIdentifier: "Trends-Bounds-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		for (date, amount) in [(oldest.addingTimeInterval(-1), 100.0), (oldest, 2.0), (today.addingTimeInterval(-1), 3.0), (today, 100.0), (today.addingTimeInterval(86_400), 100.0)] {
			try await store.addEvent(createTestEvent(medication: medication, date: date, amount: amount, unit: .tablet))
		}
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, calendar: { calendar }, now: { now })
		let totals = model.dailyTotals(last: 90)
		#expect(totals.count == 90)
		#expect(totals.first?.day == oldest)
		#expect(totals.last?.day == yesterday)
		#expect(totals.map(\.total).reduce(0, +) == 5)
		#expect(model.averagePerDay(window: 90) == 5.0 / 90.0)
		#expect(model.calendarHeatmapData(last: 90).map(\.date) == totals.map(\.day))
		#expect(today.timeIntervalSince(yesterday) == Double(yesterdayHours * 3_600))
	}

	@Test("Custom totals and calendar include only selected complete dates")
	func customRangeAggregation() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
		let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12)))
		let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7)))
		let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9)))
		let endExclusive = try #require(calendar.date(byAdding: .day, value: 1, to: end))
		let store = DataStore(testIdentifier: "Trends-Custom-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		for (date, amount) in [(start.addingTimeInterval(-1), 100.0), (start, 2.0), (endExclusive.addingTimeInterval(-1), 3.0), (endExclusive, 100.0), (now, 100.0)] {
			try await store.addEvent(createTestEvent(medication: medication, date: date, amount: amount, unit: .tablet))
		}
		try await store.addEvent(createTestEvent(medication: medication, date: start, amount: 50, unit: .milligram))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, transientSelection: true, calendar: { calendar }, now: { now })
		let range = try #require(TrendsDateRange(start: start, end: end, calendar: calendar, now: now))
		let totals = model.dailyTotals(in: range)
		#expect(totals.count == 3)
		#expect(totals.map(\.total) == [2, 0, 3])
		#expect(model.averagePerDay(in: range) == 5.0 / 3.0)
		#expect(model.calendarHeatmapData(in: range).map(\.date) == totals.map(\.day))
		#expect(model.calendarHeatmapData(in: range).map(\.total) == totals.map(\.total))
	}

	@Test("Custom totals re-normalize day boundaries after timezone changes")
	func customRangeTimezoneChange() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
		let now = try #require(ISO8601DateFormatter().date(from: "2026-10-28T12:00:00Z"))
		let start = try #require(ISO8601DateFormatter().date(from: "2026-10-25T00:00:00Z"))
		let end = try #require(ISO8601DateFormatter().date(from: "2026-10-26T00:00:00Z"))
		let range = try #require(TrendsDateRange(start: start, end: end, calendar: calendar, now: now))
		let store = DataStore(testIdentifier: "Trends-Custom-Zone-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		try await store.addEvent(createTestEvent(medication: medication, date: start.addingTimeInterval(43_200), amount: 4, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, transientSelection: true, calendar: { calendar }, now: { now })
		#expect(model.dailyTotals(in: range).map(\.total) == [4, 0])
		calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
		model.refreshForClockChange()
		#expect(model.dailyTotals(in: range).map(\.total) == [4, 0])
		#expect(model.calendarHeatmapData(in: range).map(\.total) == [4, 0])
	}

	@Test("Timezone refresh rebuckets cached totals and changes the completed-day cutoff")
	func timezoneRefreshRebucketsCompletedDays() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
		let now = try #require(ISO8601DateFormatter().date(from: "2026-10-28T01:00:00Z"))
		let eventDate = try #require(ISO8601DateFormatter().date(from: "2026-10-27T23:30:00Z"))
		let store = DataStore(testIdentifier: "Trends-Zone-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		try await store.addEvent(createTestEvent(medication: medication, date: eventDate, amount: 4, unit: .tablet))
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, calendar: { calendar }, now: { now })
		#expect(model.dailyTotals(last: 1).first?.total == 4)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
		model.refreshForClockChange()
		#expect(model.dailyTotals(last: 1).first?.total == 0)
		#expect(model.calendarHeatmapData(last: 1).first?.total == 0)
		#expect(model.patternSummary.contains("after the day is complete"))
	}

	@Test("Weekly comparison and heatmap scale ignore today's partial and future doses")
	func completedWeekComparisonIgnoresPartialDay() async throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
		let now = try #require(ISO8601DateFormatter().date(from: "2026-10-28T12:00:00Z"))
		let store = DataStore(testIdentifier: "Trends-Comparison-\(UUID().uuidString)")
		let medication = createTestMedication()
		try await store.addMedication(medication)
		for daysAgo in 1 ... 14 {
			let date = try #require(calendar.date(byAdding: .day, value: -daysAgo, to: now))
			try await store.addEvent(createTestEvent(medication: medication, date: date, amount: daysAgo <= 7 ? 1 : 3, unit: .tablet))
		}
		for daysAhead in 0 ... 1 {
			let date = try #require(calendar.date(byAdding: .day, value: daysAhead, to: now))
			try await store.addEvent(createTestEvent(medication: medication, date: date, amount: 1_000, unit: .tablet))
		}
		let model = MedicationTrendsViewModel(dataStore: store, defaults: defaults, selectedMedicationID: medication.id, calendar: { calendar }, now: { now })
		#expect(model.averagePerDay(window: 7) == 1)
		#expect(model.patternSummary.contains("lighter than the week before"))
		#expect(model.calendarHeatmapData(last: 14).map(\.intensity).max() == 1)
		#expect(model.dailyTotals(last: -1).isEmpty)
	}

    // MARK: - Average Per Day Tests
    @Test("AveragePerDay calculates correctly")
    func testAveragePerDay() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-AvgPerDay")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let calendar = Calendar.current
        let today = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))

        // Add events: Day 0: 3 tablets, Day -1: 6 tablets, Day -2: 3 tablets
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: today)
        else {
            Issue.record("Failed to create dates")
            return
        }

        try await dataStore.addEvent(createTestEvent(medication: medication, date: today, amount: 3.0, unit: .tablet))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: yesterday, amount: 6.0, unit: .tablet))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: twoDaysAgo, amount: 3.0, unit: .tablet))

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let average = viewModel.averagePerDay(window: 3)

        #expect(average == 4.0) // (3 + 6 + 3) / 3 = 4
    }

    @Test("AveragePerDay returns zero when no events")
    func averagePerDayNoEvents() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-AvgNoEvents")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let average = viewModel.averagePerDay(window: 7)

        #expect(average == 0.0)
    }

    @Test("AveragePerDay handles partial window")
    func averagePerDayPartialWindow() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-AvgPartial")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let today = try #require(Calendar.current.date(byAdding: .hour, value: -12, to: Calendar.current.startOfDay(for: Date())))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: today, amount: 7.0, unit: .tablet))

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let average = viewModel.averagePerDay(window: 7)

        #expect(average == 1.0) // 7 tablets / 7 days = 1
    }

    // MARK: - Days Until Refill Tests
    @Test("DaysUntilRefill calculates correctly")
    func testDaysUntilRefill() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DaysRefill")
        let calendar = Calendar.current
        let nextRefill = calendar.date(byAdding: .day, value: 10, to: Date())
        let medication = createTestMedication(name: "TestMed", nextRefill: nextRefill)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let days = viewModel.daysUntilRefill else {
            Issue.record("Expected days until refill")
            return
        }

        #expect(days == 10)
    }

    @Test("DaysUntilRefill returns nil when no refill date")
    func daysUntilRefillNil() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DaysRefillNil")
        let medication = createTestMedication(name: "TestMed")
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.daysUntilRefill == nil)
    }

    @Test("DaysUntilRefill handles today as refill date")
    func daysUntilRefillToday() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-DaysRefillToday")
        let medication = createTestMedication(name: "TestMed", nextRefill: Date())
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let days = viewModel.daysUntilRefill else {
            Issue.record("Expected days until refill")
            return
        }

        #expect(days == 0)
    }

    // MARK: - Estimated Days Remaining Tests
    @Test("EstimatedDaysRemaining calculates correctly")
    func testEstimatedDaysRemaining() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-EstDays")
        let medication = createTestMedication(name: "TestMed", quantity: 70.0, unit: .tablet)
        try await dataStore.addMedication(medication)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        // Add 10 tablets per day for 7 days (avg: 10 per day)
        for daysAgo in 0 ..< 7 {
            guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { continue }
            try await dataStore.addEvent(createTestEvent(medication: medication, date: date, amount: 10.0, unit: .tablet))
        }

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let daysRemaining = viewModel.estimatedDaysRemaining else {
            Issue.record("Expected estimated days remaining")
            return
        }

        #expect(daysRemaining == 7) // 70 tablets / 10 per day = 7 days
    }

    @Test("EstimatedDaysRemaining returns nil when quantity is zero")
    func estimatedDaysRemainingZeroQuantity() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-EstDaysZeroQty")
        let medication = createTestMedication(name: "TestMed", quantity: 0.0)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.estimatedDaysRemaining == nil)
    }

    @Test("EstimatedDaysRemaining returns nil when average is zero")
    func estimatedDaysRemainingZeroAverage() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-EstDaysZeroAvg")
        let medication = createTestMedication(name: "TestMed", quantity: 50.0)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.estimatedDaysRemaining == nil)
    }

    // MARK: - Usage Percentage Tests
    @Test("UsagePercentage calculates correctly")
    func testUsagePercentage() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-UsagePct")
        let medication = createTestMedication(
            name: "TestMed",
            quantity: 60.0,
            initialQuantity: 100.0
        )
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let percentage = viewModel.usagePercentage else {
            Issue.record("Expected usage percentage")
            return
        }

        #expect(percentage == 40.0) // (100 - 60) / 100 * 100 = 40%
    }

    @Test("UsagePercentage returns nil when initial quantity missing")
    func usagePercentageNoInitial() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-UsagePctNoInit")
        let medication = createTestMedication(name: "TestMed", quantity: 50.0)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.usagePercentage == nil)
    }

    @Test("UsagePercentage capped at 100 percent")
    func usagePercentageCapped() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-UsagePctCap")
        let medication = createTestMedication(
            name: "TestMed",
            quantity: -10.0, // Over-used
            initialQuantity: 50.0
        )
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        guard let percentage = viewModel.usagePercentage else {
            Issue.record("Expected usage percentage")
            return
        }

        #expect(percentage == 100.0) // Capped at 100%
    }

    // MARK: - Refill Cycle Status Tests
    @Test("RefillCycleStatus is onTrack when usage matches time")
    func refillCycleStatusOnTrack() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-RefillOnTrack")
        let calendar = Calendar.current

        let lastRefill = calendar.date(byAdding: .day, value: -15, to: Date())
        let nextRefill = calendar.date(byAdding: .day, value: 15, to: Date())

        let medication = createTestMedication(
            name: "TestMed",
            quantity: 50.0,
            initialQuantity: 100.0,
            lastRefill: lastRefill,
            nextRefill: nextRefill
        )
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.refillCycleStatus == .onTrack) // 50% time, 50% used (within 10% tolerance)
    }

    @Test("RefillCycleStatus is ahead when using slower")
    func refillCycleStatusAhead() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-RefillAhead")
        let calendar = Calendar.current

        let lastRefill = calendar.date(byAdding: .day, value: -20, to: Date())
        let nextRefill = calendar.date(byAdding: .day, value: 10, to: Date())

        let medication = createTestMedication(
            name: "TestMed",
            quantity: 80.0, // Only used 20 out of 100
            initialQuantity: 100.0,
            lastRefill: lastRefill,
            nextRefill: nextRefill
        )
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.refillCycleStatus == .ahead) // 67% time elapsed, 20% used
    }

    @Test("RefillCycleStatus is behind when using faster")
    func refillCycleStatusBehind() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-RefillBehind")
        let calendar = Calendar.current

        let lastRefill = calendar.date(byAdding: .day, value: -10, to: Date())
        let nextRefill = calendar.date(byAdding: .day, value: 20, to: Date())

        let medication = createTestMedication(
            name: "TestMed",
            quantity: 20.0, // Used 80 out of 100
            initialQuantity: 100.0,
            lastRefill: lastRefill,
            nextRefill: nextRefill
        )
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.refillCycleStatus == .behind) // 33% time elapsed, 80% used
    }

    @Test("RefillCycleStatus is unknown when dates missing")
    func refillCycleStatusUnknown() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-RefillUnknown")
        let medication = createTestMedication(name: "TestMed", quantity: 50.0, initialQuantity: 100.0)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)

        #expect(viewModel.refillCycleStatus == .unknown)
    }

    // MARK: - Calendar Heatmap Tests
    @Test("CalendarHeatmapData returns correct number of days")
    func calendarHeatmapDataCount() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-HeatmapCount")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let heatmapData = viewModel.calendarHeatmapData(last: 30)

        #expect(heatmapData.count == 30)
    }

    @Test("CalendarHeatmapData includes zero-usage days")
    func calendarHeatmapDataZeroDays() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-HeatmapZero")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let heatmapData = viewModel.calendarHeatmapData(last: 7)

        #expect(heatmapData.count == 7)
        #expect(heatmapData.allSatisfy { $0.total == 0.0 && $0.intensity == 0.0 })
    }

    @Test("CalendarHeatmapData calculates intensity correctly")
    func calendarHeatmapDataIntensity() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-HeatmapIntensity")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let calendar = Calendar.current
        let today = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())))

        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else {
            Issue.record("Failed to create date")
            return
        }

        // Today: 10 tablets (max), Yesterday: 5 tablets (half intensity)
        try await dataStore.addEvent(createTestEvent(medication: medication, date: today, amount: 10.0, unit: .tablet))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: yesterday, amount: 5.0, unit: .tablet))

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let heatmapData = viewModel.calendarHeatmapData(last: 2)

        guard heatmapData.count == 2 else {
            Issue.record("Expected 2 heatmap entries")
            return
        }

        let yesterdayData = heatmapData[0]
        let todayData = heatmapData[1]

        #expect(yesterdayData.intensity == 0.5) // 5 / 10 = 0.5
        #expect(todayData.intensity == 1.0) // 10 / 10 = 1.0
    }

    @Test("CalendarHeatmapData aggregates multiple events per day")
    func calendarHeatmapDataAggregation() async throws {
        let dataStore = DataStore(testIdentifier: "TrendsVM-HeatmapAggregate")
        let medication = createTestMedication(name: "TestMed", unit: .tablet)
        try await dataStore.addMedication(medication)

        let today = try #require(Calendar.current.date(byAdding: .hour, value: -12, to: Calendar.current.startOfDay(for: Date())))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: today, amount: 2.0, unit: .tablet))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: today.addingTimeInterval(3600), amount: 3.0, unit: .tablet))
        try await dataStore.addEvent(createTestEvent(medication: medication, date: today.addingTimeInterval(7200), amount: 5.0, unit: .tablet))

		let viewModel = MedicationTrendsViewModel(dataStore: dataStore, defaults: defaults, selectedMedicationID: medication.id)
        let heatmapData = viewModel.calendarHeatmapData(last: 1)

        guard let dayData = heatmapData.first else {
            Issue.record("Expected heatmap data")
            return
        }

        #expect(dayData.total == 10.0) // 2 + 3 + 5
    }

    @Test("Next eligible dose date reflects saved minimum interval guidance")
    func nextEligibleDoseDateUsesSavedGuidance() async throws {
        clearStoredSelection()
        let safetyStore = MedicationSafetyProfileStore(defaults: defaults, mirrorToSharedDefaults: false)
        let dataStore = DataStore(testIdentifier: "TrendsVM-NextEligible")
        let medication = createTestMedication(name: "Naproxen")
        try await dataStore.addMedication(medication)

        let recentEvent = createTestEvent(
            medication: medication,
            date: Date().addingTimeInterval(-3600),
            amount: 1,
            unit: .tablet
        )
        try await dataStore.addEvent(recentEvent)
        safetyStore.save(.init(minimumHoursBetweenDoses: 4), for: medication.id)

        let viewModel = MedicationTrendsViewModel(
			dataStore: dataStore, defaults: defaults,
            selectedMedicationID: medication.id,
            safetyProfileStore: safetyStore
        )

        let nextEligibleDate = try #require(viewModel.nextEligibleDoseDate)
        #expect(nextEligibleDate > Date())
    }

}
