import ANModelKit
import Foundation

struct QuickLogFeedbackService {
	var locale: Locale = .autoupdatingCurrent
	var timeZone: TimeZone = .autoupdatingCurrent

	enum Tone: Equatable {
		case success
		case caution
		case warning
	}

	struct Feedback: Equatable {
		let tone: Tone
		let title: String
		let message: String
		let detail: String
		let nextDoseDate: Date?
		let nextWindowText: String?
		let undoEventID: UUID?
		var isRemoval = false
	}

	func feedback(
		medication: ANMedicationConcept,
		dose: ANDoseConcept,
		loggedEvent: ANEventConcept,
		assessment: MedicationDoseGuidanceService.Assessment,
		nextDoseDate: Date?,
		at date: Date = .now,
		isBackdated: Bool = false
	) -> Feedback {
		// A historical entry is a receipt for an already-taken dose, not a decision to take one now.
		let historical = isBackdated && loggedEvent.date < date
		let effectiveNextDoseDate = historical ? nil : nextDoseDate
		let tone: Tone = historical ? .success : tone(for: assessment.severity)
		let title = title(for: tone)
		let recordedDose = FriendlyDoseConversionService.text(for: dose, mode: .friendly,
			using: loggedEvent.friendlyDoseConversion, locale: locale) ?? dose.unit.localizedCompactAmount(for: dose.amount, locale: locale)
		let message = String(localized: "\(recordedDose) · \(medication.displayName) · \(timeFormatter.string(from: loggedEvent.date))")
		let nextWindowText = nextWindowText(from: effectiveNextDoseDate, at: date)

		return Feedback(
			tone: tone,
			title: title,
			message: message,
			detail: historical ? "" : assessment.detail,
			nextDoseDate: effectiveNextDoseDate,
			nextWindowText: nextWindowText,
			undoEventID: loggedEvent.id
		)
	}

	func removalFeedback(medicationName: String) -> Feedback {
		Feedback(
			tone: .success,
			title: String(localized: "Log removed"),
			message: medicationName,
			detail: "",
			nextDoseDate: nil,
			nextWindowText: nil,
			undoEventID: nil,
			isRemoval: true
		)
	}

	private func tone(for severity: MedicationDoseGuidanceService.Severity) -> Tone {
		switch severity {
		case .clear:
			return .success
		case .caution:
			return .caution
		case .warning:
			return .warning
		}
	}

	private func title(for tone: Tone) -> String {
		switch tone {
		case .success:
			return String(localized: "Dose logged")
		case .caution:
			return String(localized: "Dose logged. Check timing.")
		case .warning:
			return String(localized: "Dose logged. Review limits.")
		}
	}

	private func nextWindowText(
		from nextDoseDate: Date?,
		at date: Date
	) -> String? {
		guard let nextDoseDate, nextDoseDate > date else {
			return nil
		}

		var calendar = Calendar.current
		calendar.timeZone = timeZone
		if calendar.isDate(nextDoseDate, inSameDayAs: date) {
			return String(localized: "Next dose window: \(timeFormatter.string(from: nextDoseDate))")
		}
		let formatter = DateFormatter()
		formatter.locale = locale
		formatter.timeZone = timeZone
		formatter.dateStyle = .medium
		formatter.timeStyle = .short
		return String(localized: "Next dose window: \(formatter.string(from: nextDoseDate))")
	}

	private var timeFormatter: DateFormatter {
		let formatter = DateFormatter()
		formatter.locale = locale
		formatter.timeZone = timeZone
		formatter.dateStyle = .none
		formatter.timeStyle = .short
		return formatter
	}
}
