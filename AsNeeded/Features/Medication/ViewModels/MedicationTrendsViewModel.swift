// MedicationTrendsViewModel.swift
// Computes usage trends and metrics for a selected medication.

import ANModelKit
import DHLoggingKit
import Foundation
import SwiftUI
import UIKit

@MainActor
final class MedicationTrendsViewModel: ObservableObject {
	struct DoseSeries {
		let group: RecordedDoseGroup
		let totals: [(day: Date, total: Double)]
		let entryCount: Int

		func chartBars(format: (Double) -> String) -> [(day: Date, total: Double, amount: String)] {
			// Scope reuse to this render so the unit, locale and demo settings stay current.
			var labels: [UInt64: String] = [:]
			return totals.map { day, total in
				let key = total.bitPattern
				if let label = labels[key] { return (day, total, label) }
				let label = format(total)
				labels[key] = label
				return (day, total, label)
			}
		}

		var average: Double {
			guard !totals.isEmpty else { return 0 }
			return totals.reduce(0) { $0 + $1.total } / Double(totals.count)
		}
	}

	struct Activity {
		struct Day {
			let date: Date
			let entries: [ANEventConcept]
		}

		enum EmptyState {
			case noHistory, today, outsideRange
		}

		let days: [Day]
		let entryCount: Int
		let series: [DoseSeries]
		let hasConversions: Bool

		var canPlot: Bool {
			!series.isEmpty && series.reduce(0) { $0 + $1.entryCount } == entryCount &&
				series.allSatisfy { $0.totals.allSatisfy { $0.total.isFinite } }
		}

		var supportsDailySummary: Bool { days.count >= 4 && series.count == 1 && canPlot }

		func presentation(for preference: VisualizationType) -> VisualizationType {
			guard canPlot else { return .timeline }
			if preference == .automatic { return supportsDailySummary ? .chart : .timeline }
			return preference
		}
	}

	private struct SeriesCache {
		let range: TrendsDateRange
		let mode: DoseDisplayMode
		let recordedOnly: Bool
		let activity: Activity
	}

	@AppStorage(UserDefaultsKeys.trendsSelectedMedicationID) var selectedMedicationIDString: String = ""

	private let usesTransientSelection: Bool
	private var transientMedicationID: UUID?

	var selectedMedicationID: UUID? {
		get {
			if usesTransientSelection { return transientMedicationID }
			return selectedMedicationIDString.isEmpty ? nil : UUID(uuidString: selectedMedicationIDString)
		}
		set {
			objectWillChange.send()
			if usesTransientSelection { transientMedicationID = newValue }
			else { selectedMedicationIDString = newValue?.uuidString ?? "" }
		}
	}

	@Published var medications: [ANMedicationConcept] = [] {
		didSet {
			cachedDailyTotals = nil
			cachedAverageDailyUsage = nil
		}
	}

	private let dataStore: DataStore
	private let safetyProfileStore: MedicationSafetyProfileStore
	private let injectedGuidanceService: MedicationDoseGuidanceService?
	private var doseGuidanceService: MedicationDoseGuidanceService {
		injectedGuidanceService ?? MedicationDoseGuidanceService(calendar: calendar)
	}
	private var calendar: Calendar { calendarProvider() }
	private let calendarProvider: () -> Calendar
	private let now: () -> Date
	private var storeObservationTasks: [Task<Void, Never>] = []
	private let notificationCenter: NotificationCenter
	private var isTabActive = true
	private var allEvents: [ANEventConcept] = []
	private var portfolioLogs: [PortfolioTrends.Log] = []
	private var portfolioCache: (range: TrendsDateRange, scope: UUID?, calendar: Calendar, data: PortfolioTrends)?

	var earliestPortfolioLog: Date? { portfolioLogs.first?.date }

	func hasPortfolioLogToday(scope: UUID?) -> Bool {
		let today = calendar.startOfDay(for: now())
		let ids = Set(medications.map(\.id))
		return portfolioLogs.reversed().prefix { $0.date >= today }.contains {
			calendar.isDate($0.date, inSameDayAs: today) && ids.contains($0.medicationID)
				&& (scope == nil || scope == $0.medicationID)
		}
	}

	func portfolio(in range: TrendsDateRange, scope: UUID?) -> PortfolioTrends {
		if let cache = portfolioCache, cache.range == range, cache.scope == scope, cache.calendar == calendar {
			return cache.data
		}
		let ids = Set(medications.map(\.id))
		let eligible = portfolioLogs.filter { ids.contains($0.medicationID) && (scope == nil || scope == $0.medicationID) }
		let result = PortfolioTrends(logs: eligible, range: range, calendar: calendar)
		portfolioCache = (range, scope, calendar, result)
		return result
	}
	private var cachedSelection: UUID?
	private var cachedCalendar = Calendar.current
	private var cachedEvents: [ANEventConcept]? {
		didSet { cachedAverageDailyUsage = nil }
	}
	private var cachedAverageDailyUsage: Double?
	private var cachedDailyTotals: [Date: Double]?
	private var cachedSeries: SeriesCache?

	init(
		dataStore: DataStore = .shared,
		defaults: UserDefaults = .standard,
		selectedMedicationID: UUID? = nil,
		transientSelection: Bool = false,
		safetyProfileStore: MedicationSafetyProfileStore = .shared,
		doseGuidanceService: MedicationDoseGuidanceService? = nil,
		notificationCenter: NotificationCenter = .default,
		calendar: @escaping () -> Calendar = { .current },
		now: @escaping () -> Date = Date.init
	) {
		self.usesTransientSelection = transientSelection
		_selectedMedicationIDString = AppStorage(wrappedValue: "", UserDefaultsKeys.trendsSelectedMedicationID, store: defaults)
		self.dataStore = dataStore
		self.notificationCenter = notificationCenter
		self.safetyProfileStore = safetyProfileStore
		self.injectedGuidanceService = doseGuidanceService
		self.now = now
		self.calendarProvider = calendar
		if let initialID = selectedMedicationID {
			self.selectedMedicationID = initialID
		}

		// Load initial data and observe changes
		loadData()
		observeStoreChanges()
		observeClockAndForegroundChanges()

		// Ensure we have a valid selection
		ensureValidSelection()
	}

	deinit {
		storeObservationTasks.forEach { $0.cancel() }
	}

	private func loadData(snapshot: MedicationPersistenceSnapshot? = nil) {
		let snapshot = snapshot ?? MedicationPersistenceSnapshot(medications: dataStore.medications, events: dataStore.events)
		if medications != snapshot.medications {
			medications = snapshot.medications
			portfolioCache = nil
			cachedDailyTotals = nil
		}
		if allEvents != snapshot.events {
			allEvents = snapshot.events
			portfolioLogs = snapshot.events.compactMap { event in
				guard event.eventType == .doseTaken, event.dose != nil, let id = event.medication?.id else { return nil }
				return PortfolioTrends.Log(medicationID: id, date: event.date)
			}.sorted { $0.date < $1.date }
			portfolioCache = nil
			cachedEvents = nil
			cachedSeries = nil
			cachedDailyTotals = nil
			// Events can change without any medication metadata changing.
			objectWillChange.send()
		}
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
				} catch {
					DHLogger.data.logPrivacySafeError("Unable to load medication trends", error: error)
				}
			}
		]
	}

	/// Coalesce changes while the chart is hidden. A save followed by Undo can
	/// leave the original series valid without ever rebuilding it.
	func setTabActive(_ active: Bool) {
		guard isTabActive != active else { return }
		isTabActive = active
		if active { applyCommittedState() }
	}

	private func applyCommittedState() {
		// A buffered stream notification must not restore an older chart on return.
		guard isTabActive, let state = dataStore.latestCommittedState else { return }
		loadData(snapshot: state.snapshot)
		ensureValidSelection()
	}

	/// Refreshes date-relative presentation even when no medication data changes.
	func refreshForClockChange() {
		portfolioCache = nil
		cachedDailyTotals = nil
		cachedEvents = nil
		cachedSeries = nil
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

	private func validateDerivedCache() {
		if cachedSelection != selectedMedicationID || cachedCalendar != calendar {
			cachedSelection = selectedMedicationID
			cachedCalendar = calendar
			cachedEvents = nil
			cachedSeries = nil
			cachedDailyTotals = nil
		}
	}

	/// Ensures we always have a valid medication selected
	/// This prevents picker errors when selection is nil
	func ensureValidSelection() {
		// Widget scopes never replace a missing explicit identity with another medication.
		guard !usesTransientSelection else { return }
		// If no medications are loaded yet, wait
		guard !medications.isEmpty else { return }

		// If we have a selection and it's valid, keep it
		if let id = selectedMedicationID, medications.contains(where: { $0.id == id }) {
			return
		}

		// Otherwise, select the first medication
		selectedMedicationID = medications.first?.id
	}

	/// Legacy method for compatibility
	func validateSelectedMedication() {
		ensureValidSelection()
	}

	var selectedMedication: ANMedicationConcept? {
		guard let id = selectedMedicationID else { return nil }
		return medications.first { $0.id == id && (!usesTransientSelection || !$0.isArchived) }
	}

	var safetyProfile: MedicationSafetyProfile {
		guard let medication = selectedMedication else {
			return .empty
		}

		return safetyProfileStore.profile(for: medication.id)
	}

	var events: [ANEventConcept] {
		validateDerivedCache()
		if let cachedEvents { return cachedEvents }
		guard let id = selectedMedicationID else { return [] }
		let result = allEvents
			.filter { $0.medication?.id == id && $0.eventType == .doseTaken }
			.sorted { $0.date < $1.date }
		cachedEvents = result
		return result
	}

	private var totalsByDay: [Date: Double] {
		validateDerivedCache()
		if let cachedDailyTotals { return cachedDailyTotals }
		guard let unit = preferredUnit else { return [:] }
		let totals = events.reduce(into: [Date: Double]()) { totals, event in
			guard let dose = event.dose, dose.unit == unit else { return }
			totals[calendar.startOfDay(for: event.date), default: 0] += dose.amount
		}
		cachedDailyTotals = totals
		return totals
	}

	// Determine a preferred unit for aggregation
	var preferredUnit: ANUnitConcept? {
		selectedMedication?.prescribedUnit ?? events.compactMap { $0.dose?.unit }.first
	}

	var refillProjection: MedicationDoseGuidanceService.RefillProjection? {
		guard let medication = selectedMedication else {
			return nil
		}

		let doses = events
		let date = now()
		// The sorted selection is independent of the chart period. If the clock
		// precedes any entry, let guidance filter the history at this instant.
		let allEffective = doses.last.map { $0.date <= date } ?? true
		if allEffective, let cachedAverageDailyUsage {
			return doseGuidanceService.refillProjection(for: medication, at: date,
				averageDailyUsage: cachedAverageDailyUsage, profile: safetyProfile)
		}
		let projection = doseGuidanceService.refillProjection(for: medication, at: date,
			events: doses, profile: safetyProfile)
		if allEffective { cachedAverageDailyUsage = projection.averageDailyUsage }
		return projection
	}

	/// Only show actionable stock information. The general projection can contain a setup prompt.
	var refillNotice: MedicationDoseGuidanceService.RefillProjection? {
		guard let projection = refillProjection, projection.urgent || projection.refillSoon else { return nil }
		return projection
	}

	func doseAvailability(at date: Date = .now) -> MedicationDoseGuidanceService.Availability {
		guard let medication = selectedMedication else { return .notConfigured }
		return doseGuidanceService.availability(for: medication, at: date, events: events, profile: safetyProfile)
	}

	var nextEligibleDoseDate: Date? {
		doseAvailability().eligibleDate
	}

	/// The last completed local calendar day. Calendar arithmetic preserves day boundaries across DST.
	var trendsWindowEnd: Date {
		let today = calendar.startOfDay(for: now())
		return calendar.date(byAdding: .day, value: -1, to: today) ?? today
	}

	private var completeDayEvents: [ANEventConcept] {
		let today = calendar.startOfDay(for: now())
		return events.filter { $0.date < today }
	}

	/// Resolve a chart position to the plotted local-day bucket, including days with zero usage.
	nonisolated static func chartPoint(
		at date: Date?, in data: [(day: Date, total: Double)], calendar: Calendar
	) -> (day: Date, total: Double)? {
		guard let date else { return nil }
		let day = calendar.startOfDay(for: date)
		var lower = data.startIndex
		var upper = data.endIndex
		while lower < upper {
			let middle = lower + (upper - lower) / 2
			if data[middle].day < day { lower = middle + 1 } else { upper = middle }
		}
		guard lower < data.endIndex, data[lower].day == day else { return nil }
		return data[lower]
	}

	// Daily totals for the last N complete days ending yesterday (default 14)
	func dailyTotals(last days: Int = 14) -> [(day: Date, total: Double)] {
		guard days > 0,
			let start = calendar.date(byAdding: .day, value: -(days - 1), to: trendsWindowEnd),
			let range = TrendsDateRange(start: start, end: trendsWindowEnd, calendar: calendar, now: now()) else { return [] }
		return dailyTotals(in: range)
	}

	func dailyTotals(in range: TrendsDateRange) -> [(day: Date, total: Double)] {
		guard preferredUnit != nil,
			let range = range.resolved(calendar: calendar, now: now()) else { return [] }
		return dailyBuckets(in: range, totals: totalsByDay)
	}

	func doseSeries(in requestedRange: TrendsDateRange, mode: DoseDisplayMode, recordedOnly: Bool = false) -> [DoseSeries] {
		activity(in: requestedRange, mode: mode, recordedOnly: recordedOnly).series
	}

	var emptyState: Activity.EmptyState {
		let date = now()
		guard let last = events.last(where: { $0.date <= date }) else { return .noHistory }
		return calendar.isDate(last.date, inSameDayAs: date) ? .today : .outsideRange
	}

	/// Both the timeline and the plot use the same filtered events. An empty chart bucket is never a logged day.
	func activity(in requestedRange: TrendsDateRange, mode: DoseDisplayMode, recordedOnly: Bool = false) -> Activity {
		validateDerivedCache()
		let calendar = calendar
		guard let range = requestedRange.resolved(calendar: calendar, now: now()),
			let end = calendar.dateInterval(of: .day, for: range.end)?.end else {
			return Activity(days: [], entryCount: 0, series: [], hasConversions: false)
		}
		if let cachedSeries, cachedSeries.range == range, cachedSeries.recordedOnly == recordedOnly,
			recordedOnly || cachedSeries.mode == mode { return cachedSeries.activity }
		let inRange = events.filter { $0.date >= range.start && $0.date < end }
		var entriesByDay: [Date: [ANEventConcept]] = [:]
		var hasConversions = false
		var totals: [RecordedDoseGroup: [Date: Double]] = [:]
		var counts: [RecordedDoseGroup: Int] = [:]
		var converted: [RecordedDoseGroup] = []
		var original: [RecordedDoseGroup] = []
		for event in inRange.reversed() {
			let day = calendar.startOfDay(for: event.date)
			entriesByDay[day, default: []].append(event)
			guard let dose = event.dose, dose.amount.isFinite, dose.amount > 0 else { continue }
			let projected: (group: RecordedDoseGroup, amount: Double)?
			if recordedOnly {
				projected = (RecordedDoseGroup.recordedGroup(for: dose, mapping: event.friendlyDoseConversion), dose.amount)
			} else {
				let mapping = RecordedDoseGroup.usableMapping(for: event)
				if mapping != nil { hasConversions = true }
				projected = RecordedDoseGroup.project(dose, mapping: mapping, mode: mode)
			}
			guard let projected else { continue }
			if counts[projected.group] == nil {
				if !recordedOnly, case .original = projected.group {
					original.append(projected.group)
				} else {
					converted.append(projected.group)
				}
			}
			counts[projected.group, default: 0] += 1
			totals[projected.group, default: [:]][day, default: 0] += projected.amount
		}
		let series = (converted + original).map { group in
			DoseSeries(group: group, totals: dailyBuckets(in: range, totals: totals[group] ?? [:]),
				entryCount: counts[group] ?? 0)
		}
		let days = entriesByDay.map { Activity.Day(date: $0.key, entries: $0.value) }.sorted { $0.date > $1.date }
		let activity = Activity(days: days, entryCount: inRange.count, series: series, hasConversions: hasConversions)
		cachedSeries = SeriesCache(range: range, mode: mode, recordedOnly: recordedOnly, activity: activity)
		return activity
	}

	private func dailyBuckets(in range: TrendsDateRange, totals: [Date: Double]) -> [(day: Date, total: Double)] {
		let calendar = calendar
		let today = calendar.startOfDay(for: now())
		var buckets: [(day: Date, total: Double)] = []
		var day = range.start
		while day <= range.end, day < today {
			buckets.append((day, totals[day] ?? 0))
			guard let followingDate = calendar.date(byAdding: .day, value: 1, to: day) else { break }
			// Some calendar days begin after midnight. Normalize each bucket to its own boundary.
			let followingDay = calendar.startOfDay(for: followingDate)
			guard followingDay > day else { break }
			day = followingDay
		}
		return buckets
	}

	// Average per day over the last window (default 7 days)
	func averagePerDay(window days: Int = 7) -> Double {
		let totals = dailyTotals(last: days)
		guard !totals.isEmpty else { return 0 }
		let sum = totals.map { $0.total }.reduce(0, +)
		return sum / Double(totals.count)
	}

	func averagePerDay(in range: TrendsDateRange) -> Double {
		let totals = dailyTotals(in: range)
		guard !totals.isEmpty else { return 0 }
		return totals.reduce(0) { $0 + $1.total } / Double(totals.count)
	}

	// Days until refill date (if set)
	var daysUntilRefill: Int? {
		guard let date = selectedMedication?.nextRefillDate else { return nil }
		let start = calendar.startOfDay(for: now())
		let end = calendar.startOfDay(for: date)
		return calendar.dateComponents([.day], from: start, to: end).day
	}

	// Estimated days remaining from quantity and avg usage
	var estimatedDaysRemaining: Int? {
		refillProjection?.estimatedDaysRemaining
	}

	// MARK: - Usage Progress Metrics

	/// Returns the percentage of medication used (0-100) if both initial and current quantities are available
	var usagePercentage: Double? {
		guard let initial = selectedMedication?.initialQuantity,
			  let current = selectedMedication?.quantity,
			  initial > 0
		else {
			return nil
		}
		let used = initial - current
		return max(0, min(100, (used / initial) * 100))
	}

	/// Returns a formatted string representing usage (e.g., "50% used (30/60 pills)")
	func usageProgressText(
		displayUnit: ANUnitConcept?, format: ((Double, ANUnitConcept) -> String)? = nil
	) -> String? {
		guard let initial = selectedMedication?.initialQuantity,
			  let current = selectedMedication?.quantity,
			  let percentage = usagePercentage,
			  let unit = displayUnit ?? preferredUnit
		else {
			return nil
		}
		let used = initial - current
		let formattedPercentage = (percentage / 100).formatted(.percent.precision(.fractionLength(0)))
		let usedText = format?(used, unit) ?? unit.localizedCompactAmount(for: used)
		let initialText = format?(initial, unit) ?? unit.localizedCompactAmount(for: initial)
		return String(localized: "Usage: \(usedText) / \(initialText) (\(formattedPercentage))")
	}

	/// Enum representing whether usage is on track with refill schedule
	enum RefillCycleStatus {
		case onTrack
		case ahead // Using slower than expected
		case behind // Using faster than expected
		case unknown
	}

	/// Compares usage rate to refill schedule and returns status
	var refillCycleStatus: RefillCycleStatus {
		// Need both dates and quantities
		guard let lastRefill = selectedMedication?.lastRefillDate,
			  let nextRefill = selectedMedication?.nextRefillDate,
			  let initial = selectedMedication?.initialQuantity,
			  let current = selectedMedication?.quantity,
			  initial > 0
		else {
			return .unknown
		}

		let now = now()
		let totalCycleDays = calendar.dateComponents([.day], from: lastRefill, to: nextRefill).day ?? 0
		let daysElapsed = calendar.dateComponents([.day], from: lastRefill, to: now).day ?? 0

		guard totalCycleDays > 0, daysElapsed > 0 else { return .unknown }

		// Calculate expected vs actual usage
		let timeProgress = Double(daysElapsed) / Double(totalCycleDays)
		let usedAmount = initial - current
		let usageProgress = usedAmount / initial

		// Allow 10% tolerance
		let tolerance = 0.10

		if abs(usageProgress - timeProgress) <= tolerance {
			return .onTrack
		} else if usageProgress < timeProgress {
			return .ahead // Using slower
		} else {
			return .behind // Using faster
		}
	}

	/// Returns a user-friendly description of refill cycle status
	var refillCycleStatusText: String {
		switch refillCycleStatus {
		case .onTrack:
			return String(localized: "On track")
		case .ahead:
			return String(localized: "Using slower than schedule")
		case .behind:
			return String(localized: "Using faster than schedule")
		case .unknown:
			return "—"
		}
	}

	// Calendar heatmap data for the last N complete days ending yesterday
	func calendarHeatmapData(last days: Int = 30) -> [CalendarDay] {
		heatmapData(totals: dailyTotals(last: days))
	}

	func calendarHeatmapData(in range: TrendsDateRange) -> [CalendarDay] {
		heatmapData(totals: dailyTotals(in: range))
	}

	func calendarHeatmapData(for series: DoseSeries) -> [CalendarDay] {
		let maximum = series.totals.map(\.total).max() ?? 0
		return series.totals.map { day, total in
			CalendarDay(date: day, total: total, intensity: maximum > 0 ? total / maximum : 0)
		}
	}

	private func heatmapData(totals: [(day: Date, total: Double)]) -> [CalendarDay] {
		// Keep partial and future days out of the intensity scale as well.
		let today = calendar.startOfDay(for: now())
		let maxTotal = totalsByDay.filter { $0.key < today }.values.max() ?? 1
		return totals.map { day, total in
			CalendarDay(date: day, total: total, intensity: maxTotal > 0 ? total / maxTotal : 0)
		}
	}

	var patternSummary: String {
		guard !completeDayEvents.isEmpty else {
			return String(localized: "Recorded amounts and times appear here after the day is complete.")
		}

		let preferredTimeBucket = mostCommonTimeBucket()
		let recentAverage = averagePerDay(window: 7)
		let priorAverage = averagePerDay(daysEnding: 7, window: 7)

		var fragments: [String] = []
		fragments.append(String(localized: "Use is most often clustered in the \(preferredTimeBucket)."))

		if recentAverage > priorAverage * 1.2, priorAverage > 0 {
			fragments.append(String(localized: "Your recent pace is higher than the week before."))
		} else if priorAverage > recentAverage * 1.2, recentAverage > 0 {
			fragments.append(String(localized: "Your recent pace is lighter than the week before."))
		} else {
			fragments.append(String(localized: "Your recent pace looks fairly steady."))
		}

		if let refillProjection {
			fragments.append(refillProjection.statusMessage)
		}

		return fragments.joined(separator: " ")
	}

	private func averagePerDay(daysEnding endOffset: Int, window days: Int) -> Double {
		let totals = dailyTotals(last: endOffset + days)
		guard totals.count >= days else {
			return 0
		}

		let slice = totals.dropLast(endOffset).suffix(days)
		guard !slice.isEmpty else {
			return 0
		}

		let sum = slice.map(\.total).reduce(0, +)
		return sum / Double(slice.count)
	}

	private func mostCommonTimeBucket() -> String {
		let bucketCounts = completeDayEvents.reduce(into: [String: Int]()) { counts, event in
			let hour = calendar.component(.hour, from: event.date)
			let bucket: String

			switch hour {
			case 5 ..< 12:
				bucket = String(localized: "morning")
			case 12 ..< 17:
				bucket = String(localized: "afternoon")
			case 17 ..< 22:
				bucket = String(localized: "evening")
			default:
				bucket = String(localized: "night")
			}

			counts[bucket, default: 0] += 1
		}

		return bucketCounts.max { $0.value < $1.value }?.key ?? String(localized: "day")
	}
}

struct CalendarDay {
	let date: Date
	let total: Double
	let intensity: Double // 0.0 to 1.0 for color intensity
}
