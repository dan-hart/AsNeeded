import ANModelKit
import Foundation

struct SavedDoseLimits: Equatable {
	static let rollingWindow: TimeInterval = 24 * 3_600

	let minimumHours: Double?
	let maximumIn24Hours: Double?
	let unit: ANUnitConcept?

	static func windowStart(endingAt date: Date) -> Date {
		date.addingTimeInterval(-rollingWindow)
	}

	init(medication: ANMedicationConcept, profile: MedicationSafetyProfile) {
		minimumHours = medication.minimumHoursBetweenDoses ?? profile.minimumHoursBetweenDoses
		maximumIn24Hours = medication.maximumDailyDoseAmount ?? profile.maxDailyAmount
		unit = medication.prescribedUnit
	}

	/// Allow floating-point representation error, not a meaningful additional amount.
	static func quantityFits(_ quantity: Double, maximum: Double) -> Bool {
		guard quantity.isFinite, maximum.isFinite else { return false }
		return quantity <= maximum || quantity - maximum <= max(quantity.ulp, maximum.ulp) * 8
	}
}

struct MedicationDoseGuidanceService {
	enum Severity: Equatable {
		case clear
		case caution
		case warning
	}

	struct Warning: Equatable {
		enum Evidence: Equatable {
			case duplicate(date: Date, dose: ANDoseConcept?, windowMinutes: Int)
			case timing(elapsed: TimeInterval, hours: Double)
			case rolling(logged: Double?, projected: Double?, maximum: Double, unit: ANUnitConcept?)
			case unavailable(maximum: Double?, unit: ANUnitConcept?, proposed: ANDoseConcept?, minimumHours: Double?)
		}

		let reason: String
		let evidence: Evidence
	}

	struct Assessment: Equatable {
		let severity: Severity
		let headline: String
		let detail: String
		let warnings: [Warning]
		var reasons: [String] { warnings.map(\.reason) }
		let nextEligibleDate: Date?
		let lastDoseDate: Date?
		let dailyTotal: Double
		let projectedDailyTotal: Double
		let maxDailyAmount: Double?
		let isDuplicateCandidate: Bool
	}

	struct RefillProjection: Equatable {
		let estimatedDaysRemaining: Int?
		let projectedRunOutDate: Date?
		let averageDailyUsage: Double
		let lowStock: Bool
		let refillSoon: Bool
		let urgent: Bool
		let statusMessage: String
	}

	private let calendar: Calendar

	init(calendar: Calendar = .current) {
		self.calendar = calendar
	}

	enum Availability: Equatable {
		case notConfigured
		case noDoseHistory
		case unavailable(LocalizedStringResource)
		case eligible(Date)

		var eligibleDate: Date? {
			if case let .eligible(date) = self { return date }
			return nil
		}

		/// Stable catalog key for a receiving device to resolve using its own language.
		var messageKey: String {
			switch self {
			case .notConfigured: return "No dose limits saved. Add dose timing or a 24-hour quantity limit in medication settings."
			case .noDoseHistory: return "Log a dose to calculate the next saved window."
			case let .unavailable(reason): return reason.key
			case .eligible: return "Based on your saved limits and logged doses."
			}
		}

		var message: String {
			switch self {
			case .notConfigured: return String(localized: "No dose limits saved. Add dose timing or a 24-hour quantity limit in medication settings.")
			case .noDoseHistory: return String(localized: "Log a dose to calculate the next saved window.")
			case let .unavailable(reason): return String(localized: reason)
			case .eligible: return String(localized: "Based on your saved limits and logged doses.")
			}
		}
	}

	func canTakeNow(
		medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile = .empty
	) -> Bool {
		guard let eligible = availability(for: medication, at: date, events: events, profile: profile).eligibleDate else {
			return false
		}
		return eligible <= date
	}

	func nextEligibleDate(
		for medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile = .empty
	) -> Date? {
		availability(for: medication, at: date, events: events, profile: profile).eligibleDate
	}

	/// Calculates a full saved dose against (candidate - 24 hours, candidate].
	/// This reports saved limits, not medical clearance or a recommendation to take a dose.
	func availability(
		for medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile = .empty
	) -> Availability {
		availability(for: medication, at: date, profile: profile) {
			filteredDoseEvents(for: medication, events: events, through: date)
		}
	}

	private func availability(
		for medication: ANMedicationConcept,
		at date: Date,
		profile: MedicationSafetyProfile,
		loadDoses: () -> [DoseEntry]
	) -> Availability {
		let limits = SavedDoseLimits(medication: medication, profile: profile)
		let interval = limits.minimumHours
		let maximum = limits.maximumIn24Hours
		guard interval != nil || maximum != nil else { return .notConfigured }
		guard [interval, maximum].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 > 0 }) else {
			return .unavailable("Enter positive, finite dose limits in medication settings.")
		}
		let doses = loadDoses()
		guard let lastDose = doses.last else { return .noDoseHistory }
		var candidate = date
		if let interval {
			let next = lastDose.date.addingTimeInterval(interval * 3600)
			guard next.timeIntervalSince1970.isFinite else {
				return .unavailable("The saved dose interval is too large to calculate.")
			}
			candidate = max(candidate, next)
		}
		guard let maximum else { return .eligible(candidate) }
		guard let unit = medication.prescribedUnit,
		      let amount = medication.prescribedDoseAmount, amount.isFinite, amount > 0 else {
			return .unavailable("Set a dose amount and unit to check your 24-hour quantity limit.")
		}
		guard amount <= maximum else {
			return .unavailable("The saved dose exceeds your 24-hour quantity limit. Review medication settings.")
		}
		let recent = doses.filter { $0.date > candidate.addingTimeInterval(-SavedDoseLimits.rollingWindow) }
		guard recent.allSatisfy({ event in
			guard let dose = event.dose else { return false }
			return dose.unit == unit && dose.amount.isFinite && dose.amount > 0
		}) else {
			return .unavailable("Recent dose quantities or units do not match. Review your dose history.")
		}
		// Eligibility can change only when a recorded quantity exits the rolling window.
		let candidates = [candidate] + recent.map { $0.date.addingTimeInterval(SavedDoseLimits.rollingWindow) }
		for possible in candidates {
			let total = recent.filter { $0.date > possible.addingTimeInterval(-SavedDoseLimits.rollingWindow) }
				.compactMap { $0.dose?.amount }.reduce(0, +)
			if total.isFinite && SavedDoseLimits.quantityFits(total + amount, maximum: maximum) {
				return .eligible(possible)
			}
		}
		return .unavailable("The next saved window could not be calculated.")
	}

	func assessment(
		for medication: ANMedicationConcept,
		proposedDose: ANDoseConcept?,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile = .empty,
		useLogDoseWarningCopy: Bool = false
	) -> Assessment {
		let filteredEvents = filteredDoseEvents(for: medication, events: events, through: date)
		let lastDoseDate = filteredEvents.last?.date
		let limits = SavedDoseLimits(medication: medication, profile: profile)
		let maximum = limits.maximumIn24Hours
		let incompatibleProposedUnit = maximum != nil && proposedDose != nil && proposedDose?.unit != medication.prescribedUnit
		var proposedMedication = medication
		if let proposedDose {
			proposedMedication.prescribedDoseAmount = proposedDose.amount
			if maximum == nil { proposedMedication.prescribedUnit = proposedDose.unit }
		}
		let availability: Availability = incompatibleProposedUnit
			? .unavailable("The dose unit does not match the saved 24-hour quantity limit. No conversion is assumed.")
			: availability(for: proposedMedication, at: date, profile: profile) { filteredEvents }
		let nextEligibleDate = availability.eligibleDate

		var warnings: [Warning] = []
		var severity: Severity = .clear
		let proposedUnit = maximum != nil ? medication.prescribedUnit : (proposedDose?.unit ?? medication.prescribedUnit)
		let dailyTotal = dailyAmount(
			for: filteredEvents,
			endingAt: date,
			unit: proposedUnit
		)
		let projectedDailyTotal = dailyTotal + (incompatibleProposedUnit ? 0 : (proposedDose?.amount ?? 0))
		let duplicateCandidate = isDuplicateCandidate(
			for: proposedDose,
			at: date,
			events: filteredEvents,
			profile: profile
		)

		if duplicateCandidate, let latest = filteredEvents.last {
			warnings.append(Warning(reason: String(localized: "This looks close to a recent duplicate log."),
				evidence: .duplicate(date: latest.date, dose: latest.dose, windowMinutes: profile.duplicateDoseWindowMinutes)))
			severity = .warning
		}

		if case let .unavailable(reason) = availability {
			warnings.append(Warning(reason: String(localized: reason), evidence: .unavailable(
				maximum: maximum, unit: limits.unit, proposed: proposedDose, minimumHours: limits.minimumHours)))
			severity = .warning
		}

		let minimumHours = limits.minimumHours
		if let minimumHours, let lastDoseDate, date.timeIntervalSince(lastDoseDate) < minimumHours * 3600 {
			let reason = useLogDoseWarningCopy
				? String(localized: "It’s too soon to log another dose based on the time you set between doses.")
				: String(localized: "This is earlier than your saved minimum interval.")
			warnings.append(Warning(reason: reason, evidence: .timing(
				elapsed: date.timeIntervalSince(lastDoseDate), hours: minimumHours)))
			severity = .warning
		}

		if let maxDailyAmount = maximum {
			let exceeds = !SavedDoseLimits.quantityFits(projectedDailyTotal, maximum: maxDailyAmount)
			if exceeds || projectedDailyTotal >= maxDailyAmount * 0.8 {
				let reason = if exceeds {
					useLogDoseWarningCopy
						? String(localized: "Adding this dose would put you over your limit for the past 24 hours.")
						: String(localized: "This would exceed your saved daily limit.")
				} else {
					String(localized: "This would bring you close to your saved daily limit.")
				}
				// The arithmetic used to flag a warning is unchanged. Never present a compatible
				// subtotal as the complete 24-hour amount when some records couldn't be counted.
				let windowStart = SavedDoseLimits.windowStart(endingAt: date)
				let hasCompleteTotal = limits.unit != nil && dailyTotal.isFinite && filteredEvents.lazy
					.filter { $0.date > windowStart }
					.allSatisfy { entry in
						guard let dose = entry.dose else { return false }
						return dose.unit == limits.unit && dose.amount.isFinite && dose.amount > 0
					}
				let hasProjection = hasCompleteTotal && !incompatibleProposedUnit &&
					proposedDose.map { $0.amount.isFinite && $0.amount > 0 } == true && projectedDailyTotal.isFinite
				warnings.append(Warning(reason: reason, evidence: .rolling(
					logged: hasCompleteTotal ? dailyTotal : nil, projected: hasProjection ? projectedDailyTotal : nil,
					maximum: maxDailyAmount, unit: limits.unit)))
				severity = exceeds ? .warning : max(severity, .caution)
			}
		}

		let headline: String
		let detail: String

		switch severity {
		case .warning:
			headline = String(localized: "Review before logging")
			detail = warnings.first?.reason ?? String(localized: "This dose is outside your saved guidance.")
		case .caution:
			headline = String(localized: "Close to a saved guardrail")
			detail = warnings.first?.reason ?? String(localized: "This dose is still worth a second look.")
		case .clear:
			let hasGuidance = limits.minimumHours != nil || maximum != nil
			headline = hasGuidance ? String(localized: "Within saved guidance") : String(localized: "No saved guardrails")
			detail = !hasGuidance
				? String(localized: "Add dose timing or refill guardrails in medication settings if you want more guidance.")
				: String(localized: "Recent timing and daily use look within the guidance you saved for this medication.")
		}

		return Assessment(
			severity: severity,
			headline: headline,
			detail: detail,
			warnings: warnings,
			nextEligibleDate: nextEligibleDate,
			lastDoseDate: lastDoseDate,
			dailyTotal: dailyTotal,
			projectedDailyTotal: projectedDailyTotal,
			maxDailyAmount: maximum,
			isDuplicateCandidate: duplicateCandidate
		)
	}

	func refillProjection(
		for medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile = .empty
	) -> RefillProjection {
		let filteredEvents = filteredDoseEvents(for: medication, events: events, through: date)
		let averageDailyUsage = averageDailyUsage(for: filteredEvents, preferredUnit: medication.prescribedUnit)
		return refillProjection(for: medication, at: date, averageDailyUsage: averageDailyUsage, profile: profile)
	}

	/// Reevaluate stock, dates and thresholds even when the underlying usage hasn't changed.
	func refillProjection(
		for medication: ANMedicationConcept,
		at date: Date,
		averageDailyUsage: Double,
		profile: MedicationSafetyProfile
	) -> RefillProjection {
		let estimatedDaysRemaining: Int?
		let projectedRunOutDate: Date?

		if let quantity = medication.quantity,
		   quantity.isFinite, quantity > 0,
		   averageDailyUsage.isFinite, averageDailyUsage > 0,
		   let remainingDays = Int(exactly: (quantity / averageDailyUsage).rounded(.down))
		{
			estimatedDaysRemaining = remainingDays
			// Calendar can return a date whose components are clamped outside its supported range.
			// Keep the supply estimate, but only show a date that represents the requested day count.
			if date.timeIntervalSinceReferenceDate.isFinite,
			   let projectedDate = calendar.date(byAdding: .day, value: remainingDays, to: date),
			   projectedDate.timeIntervalSinceReferenceDate.isFinite,
			   calendar.dateComponents([.day], from: date, to: projectedDate).day == remainingDays {
				projectedRunOutDate = projectedDate
			} else {
				projectedRunOutDate = nil
			}
		} else {
			estimatedDaysRemaining = nil
			projectedRunOutDate = nil
		}

		let lowStockThreshold = profile.lowStockThreshold ?? 10
		let refillLeadDays = profile.refillLeadDays
		let quantity = medication.quantity ?? 0
		let lowStock = medication.quantity != nil && quantity <= lowStockThreshold
		let daysUntilRefill = medication.nextRefillDate.flatMap {
			calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: $0)).day
		}
		let refillSoon = lowStock ||
			(daysUntilRefill != nil && (daysUntilRefill ?? .max) <= refillLeadDays) ||
			(estimatedDaysRemaining != nil && (estimatedDaysRemaining ?? .max) <= refillLeadDays)
		let urgent = lowStock ||
			(daysUntilRefill != nil && (daysUntilRefill ?? .max) <= 2) ||
			(estimatedDaysRemaining != nil && (estimatedDaysRemaining ?? .max) <= 2)

		let statusMessage: String
		if urgent {
			statusMessage = String(localized: "Refill prep would be timely.")
		} else if refillSoon {
			statusMessage = String(localized: "You’re approaching your refill window.")
		} else if let estimatedDaysRemaining {
			statusMessage = String(localized: "About \(estimatedDaysRemaining)d of supply at your recent pace.")
		} else {
			statusMessage = String(localized: "Log more doses to estimate your run-out date.")
		}

		return RefillProjection(
			estimatedDaysRemaining: estimatedDaysRemaining,
			projectedRunOutDate: projectedRunOutDate,
			averageDailyUsage: averageDailyUsage,
			lowStock: lowStock,
			refillSoon: refillSoon,
			urgent: urgent,
			statusMessage: statusMessage
		)
	}

	// Guidance only needs the time and dose. Avoid copying and sorting medication
	// snapshots, notes and reflection data for every row.
	private struct DoseEntry {
		let date: Date
		let dose: ANDoseConcept?
	}

	private func filteredDoseEvents(
		for medication: ANMedicationConcept,
		events: [ANEventConcept],
		through date: Date
	) -> [DoseEntry] {
		events.compactMap { event -> DoseEntry? in
			guard event.eventType == .doseTaken, event.medication?.id == medication.id,
				event.date <= date else { return nil }
			return DoseEntry(date: event.date, dose: event.dose)
		}.sorted { $0.date < $1.date }
	}

	private func dailyAmount(
		for events: [DoseEntry],
		endingAt date: Date,
		unit: ANUnitConcept?
	) -> Double {
		let startDate = date.addingTimeInterval(-SavedDoseLimits.rollingWindow)

		return events
			.filter { $0.date > startDate && $0.date <= date }
			.compactMap { event -> Double? in
				guard let dose = event.dose else {
					return nil
				}

				if let unit, dose.unit != unit {
					return nil
				}

				return dose.amount
			}
			.reduce(0, +)
	}

	private func averageDailyUsage(
		for events: [DoseEntry],
		preferredUnit: ANUnitConcept?
	) -> Double {
		var days = Set<Date>()
		var total = 0.0
		for event in events {
			guard let dose = event.dose, preferredUnit == nil || dose.unit == preferredUnit else { continue }
			days.insert(calendar.startOfDay(for: event.date))
			total += dose.amount
		}
		return total / Double(max(1, days.count))
	}

	private func isDuplicateCandidate(
		for proposedDose: ANDoseConcept?,
		at date: Date,
		events: [DoseEntry],
		profile: MedicationSafetyProfile
	) -> Bool {
		guard let lastEvent = events.last else {
			return false
		}

		let window = TimeInterval(profile.duplicateDoseWindowMinutes * 60)
		guard date.timeIntervalSince(lastEvent.date) <= window else {
			return false
		}

		guard let proposedDose else {
			return true
		}

		guard let lastDose = lastEvent.dose else {
			return true
		}

		return lastDose.unit == proposedDose.unit &&
			abs(lastDose.amount - proposedDose.amount) < 0.0001
	}
}

private func max(_ lhs: MedicationDoseGuidanceService.Severity, _ rhs: MedicationDoseGuidanceService.Severity) -> MedicationDoseGuidanceService.Severity {
	switch (lhs, rhs) {
	case (.warning, _), (_, .warning):
		return .warning
	case (.caution, _), (_, .caution):
		return .caution
	case (.clear, .clear):
		return .clear
	}
}
