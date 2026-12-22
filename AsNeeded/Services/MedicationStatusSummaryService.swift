import ANModelKit
import Foundation

struct MedicationStatusSummaryService {
	struct Summary: Equatable {
		let severity: MedicationDoseGuidanceService.Severity
		let badgeText: String
		let headline: String
		let timingText: String
		let lastDose: ANEventConcept?
		let nextWindowText: String?
		let nextWindowDate: Date?
		let reviewReasons: [String]
		let dailyText: String?
		let refillText: String
		let accessibilityLabel: String
	}

	struct ReviewWarning: Equatable {
		let reason: String
		let details: [String]
	}

	private let locale: Locale
	private let calendar: Calendar
	private let guidanceService: MedicationDoseGuidanceService

	init(
		calendar: Calendar = .current,
		locale: Locale = .autoupdatingCurrent,
		guidanceService: MedicationDoseGuidanceService = MedicationDoseGuidanceService()
	) {
		self.calendar = calendar
		self.locale = locale
		self.guidanceService = guidanceService
	}

	/// Cards show the last dose, the next window and review reasons. Only the
	/// detail screen needs the full refill projection and its formatted labels.
	struct CardSummary: Equatable {
		let lastDose: ANEventConcept?
		let nextWindowText: String?
		let nextWindowDate: Date?
		fileprivate let assessment: MedicationDoseGuidanceService.Assessment
		fileprivate let availability: MedicationDoseGuidanceService.Availability

		fileprivate let formatter: ReviewEvidenceFormatter

		var reviewReasons: [String] { assessment.reasons }
		var reviewWarnings: [ReviewWarning] { assessment.warnings.map(formatter.warning) }
	}

	func cardSummary(
		for medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile
	) -> CardSummary {
		let proposedDose = ANDoseConcept(
			amount: medication.prescribedDoseAmount ?? 1,
			unit: medication.prescribedUnit ?? .unit
		)
		let assessment = guidanceService.assessment(
			for: medication,
			proposedDose: proposedDose,
			at: date,
			events: events,
			profile: profile
		)
		let lastDose = events.lazy.filter {
			$0.eventType == .doseTaken && $0.medication?.id == medication.id && $0.date <= date
		}.max { $0.date < $1.date }
		let availability = guidanceService.availability(for: medication, at: date, events: events, profile: profile)
		let nextWindowDate: Date? = availability.eligibleDate.flatMap { nextDate in nextDate > date ? nextDate : nil }
		let nextWindowText = nextWindowDate.map { nextDate in
			let time = timeFormatter.string(from: nextDate)
			let window = calendar.isDate(nextDate, inSameDayAs: date)
				? time : String(localized: "\(dateFormatter.string(from: nextDate)) at \(time)")
			return String(localized: "Next dose window: \(window)")
		}
		let hasSavedDose = medication.prescribedUnit != nil &&
			medication.prescribedDoseAmount.map { $0.isFinite && $0 > 0 } == true
		return CardSummary(lastDose: lastDose, nextWindowText: nextWindowText,
			nextWindowDate: nextWindowDate, assessment: assessment, availability: availability,
			formatter: ReviewEvidenceFormatter(calendar: calendar, locale: locale, hasSavedDose: hasSavedDose))
	}

	func summary(
		for medication: ANMedicationConcept,
		at date: Date = .now,
		events: [ANEventConcept],
		profile: MedicationSafetyProfile,
		displayUnit: ANUnitConcept? = nil
	) -> Summary {
		let card = cardSummary(for: medication, at: date, events: events, profile: profile)
		let assessment = card.assessment
		let availability = card.availability
		let nextWindowText = card.nextWindowText
		let timingText = lastDoseText(card.lastDose, at: date)
		let projection = guidanceService.refillProjection(
			for: medication,
			at: date,
			events: events,
			profile: profile
		)
		let dailyText: String?
		if availability.eligibleDate != nil {
			dailyText = self.dailyText(from: assessment, unit: displayUnit ?? medication.prescribedUnit ?? .unit)
		} else {
			dailyText = (medication.maximumDailyDoseAmount ?? profile.maxDailyAmount).map { maximum in
				let quantity = medication.prescribedUnit.map { unit in
					let mapped = displayUnit == nil ? FriendlyDoseConversionService.text(
						for: .init(amount: maximum, unit: unit), mode: .friendly,
						using: medication.friendlyDoseConversion, locale: locale) : nil
					return mapped ?? (displayUnit ?? unit).localizedCompactAmount(for: maximum, locale: locale)
				}
					?? String(localized: "\(maximum.formattedAmount(locale: locale)) \(String(localized: "(unit missing)"))")
				return String(localized: "Saved rolling 24-hour maximum: \(quantity)")
			}
		}
		let refillText = refillText(from: projection)
		let badgeText: String
		switch availability {
		case .notConfigured: badgeText = String(localized: "No dose limits")
		case .noDoseHistory: badgeText = String(localized: "No history")
		case .unavailable: badgeText = String(localized: "Review")
		case let .eligible(nextDate):
			badgeText = nextDate > date ? String(localized: "Waiting") : assessment.severity == .warning ? String(localized: "Review") : assessment.severity == .caution ? String(localized: "Caution") : String(localized: "Within saved limits", comment: "The user-saved timing/quantity constraints are satisfied based on recorded doses. This does not mean a maximum was reached or provide medical clearance.")
		}
		let headline = nextWindowText ?? (availability.eligibleDate != nil ? String(localized: "Saved limits met") : availability.message)
		let accessibilityLabel = [
			medication.displayName,
			timingText,
			nextWindowText,
			dailyText,
			refillText,
			availability.message
		]
		.compactMap { $0 }
		.joined(separator: ". ")

		return Summary(
			severity: assessment.severity,
			badgeText: badgeText,
			headline: headline,
			timingText: timingText,
			lastDose: card.lastDose,
			nextWindowText: nextWindowText,
			nextWindowDate: card.nextWindowDate,
			reviewReasons: assessment.reasons,
			dailyText: dailyText,
			refillText: refillText,
			accessibilityLabel: accessibilityLabel
		)
	}

	private func lastDoseText(_ lastDose: ANEventConcept?, at date: Date) -> String {
		guard let lastDose else {
			return String(localized: "No doses logged yet")
		}

		let timeText = timeFormatter.string(from: lastDose.date)
		if calendar.isDate(lastDose.date, inSameDayAs: date) {
			return String(localized: "Last taken \(timeText)")
		}

		return String(localized: "Last taken \(dateFormatter.string(from: lastDose.date)) at \(timeText)")
	}

	private func dailyText(
		from assessment: MedicationDoseGuidanceService.Assessment,
		unit: ANUnitConcept
	) -> String? {
		guard let maxDailyAmount = assessment.maxDailyAmount else {
			return nil
		}

		return String(localized: "With this dose: \(unit.localizedCompactAmount(for: assessment.projectedDailyTotal, locale: locale)) of \(unit.localizedCompactAmount(for: maxDailyAmount, locale: locale)) in 24 hours")
	}

	private func refillText(from projection: MedicationDoseGuidanceService.RefillProjection) -> String {
		if projection.lowStock {
			return String(localized: "Low stock: \(projection.statusMessage)")
		}

		if projection.refillSoon {
			return projection.statusMessage
		}

		return projection.statusMessage
	}

	private var timeFormatter: DateFormatter {
		let formatter = DateFormatter()
		formatter.locale = locale
		formatter.timeZone = calendar.timeZone
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}

	private var dateFormatter: DateFormatter {
		let formatter = DateFormatter()
		formatter.locale = locale
		formatter.timeZone = calendar.timeZone
		formatter.dateStyle = .medium
		formatter.timeStyle = .none
		return formatter
	}
}

/// Format private evidence only when someone opens review, not for every list card.
private struct ReviewEvidenceFormatter: Equatable {
	let calendar: Calendar
	let locale: Locale
	let hasSavedDose: Bool

	func warning(_ warning: MedicationDoseGuidanceService.Warning) -> MedicationStatusSummaryService.ReviewWarning {
		var details: [String] = []
		switch warning.evidence {
		case let .duplicate(date, dose, windowMinutes):
			let timestamp = DateFormatter()
			timestamp.locale = locale
			timestamp.timeZone = calendar.timeZone
			timestamp.dateStyle = .medium
			timestamp.timeStyle = .short
			details.append(line("Previous dose", timestamp.string(from: date)))
			if let dose, let amount = quantity(dose.amount, in: dose.unit) {
				details.append(line("Logged amount", amount))
			} else {
				details.append(String(localized: "No usable amount recorded", locale: locale))
			}
			let window = duration(Double(windowMinutes) * 60)
			details.append(String(localized: "Window \(window)", locale: locale))
		case let .timing(elapsed, hours):
			details.append(line("Time between doses", duration(elapsed)))
			if hours.isFinite {
				details.append(line("Saved minimum", duration(hours * 3600, fallbackHours: hours)))
			}
		case let .rolling(logged, projected, maximum, unit):
			let limit = quantity(maximum, in: unit)
			if let logged, let loggedText = quantity(logged, in: unit, allowZero: true) {
				details.append(line("Last 24 Hours", loggedText))
				if hasSavedDose, let projected, let projectedText = quantity(projected, in: unit), let limit {
					details.append(String(localized: "With this dose: \(projectedText) of \(limit) in 24 hours", locale: locale))
				} else if let limit {
					details.append(line("Saved limit", limit))
				}
			} else {
				details.append(String(localized: "Couldn’t check the total. Review entries with missing amounts or different units.", locale: locale))
				if let limit { details.append(line("Saved limit", limit)) }
			}
		case let .unavailable(maximum, unit, proposed, minimumHours):
			if let maximum, let limit = quantity(maximum, in: unit) {
				details.append(line("Maximum amount in 24 hours", limit))
			}
			if let proposed, hasSavedDose || proposed.unit != unit,
				let amount = quantity(proposed.amount, in: proposed.unit), unit != nil {
				details.append(line("Dose amount", amount))
			}
			if let minimumHours, minimumHours.isFinite, minimumHours > 0, details.isEmpty {
				details.append(line("Saved minimum", duration(minimumHours * 3600, fallbackHours: minimumHours)))
			}
		}
		return .init(reason: warning.reason, details: details)
	}

	private func line(_ label: String.LocalizationValue, _ value: String) -> String {
		let name = String(localized: label, locale: locale)
		return String(localized: "\(name): \(value)", locale: locale)
	}

	private func quantity(_ amount: Double, in unit: ANUnitConcept?, allowZero: Bool = false) -> String? {
		guard amount.isFinite, amount > 0 || (allowZero && amount == 0) else { return nil }
		guard let unit else { return nil }
		return amount.renderedAmount(approximately: true) { unit.localizedCompactAmount(for: $0, locale: locale) }
	}

	private func duration(_ seconds: TimeInterval, fallbackHours: Double? = nil) -> String {
		guard seconds.isFinite, abs(seconds) < 365 * 24 * 3600 else {
			let hours = (fallbackHours ?? seconds / 3600).formatted(.number.locale(locale))
			return String(localized: "\(hours) hours", locale: locale)
		}
		return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
	}
}
