import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@Suite("MedicationStatusSummaryService Tests", .tags(.unit))
struct MedicationStatusSummaryServiceTests {
	@Test("The card uses the latest effective dose for this medication, ignoring future records and stock edits")
	func cardLastDose() {
		let med = medication()
		let service = MedicationStatusSummaryService()
		let unrelated = event(medication: medication(), hoursAgo: 1)
		let future = event(medication: med, hoursAgo: -1)
		let edit = ANEventConcept(eventType: .reconcile, medication: med, dose: nil, date: referenceDate)
		let noise = [unrelated, future, edit]
		#expect(service.summary(for: med, at: referenceDate, events: noise, profile: .empty).lastDose == nil)
		let recent = event(medication: med, hoursAgo: 3, amount: 0.5)
		let older = event(medication: med, hoursAgo: 24, amount: 2)
		let result = service.summary(for: med, at: referenceDate, events: noise + [recent, older], profile: .empty)
		#expect(result.lastDose?.id == recent.id)
		#expect(result.lastDose?.dose?.amount == 0.5)
		#expect(result.lastDose?.date == recent.date)
	}

	@Test("Card keeps the effective last entry and current warnings as dose limits expire")
	func cardGuidance() {
		let med = medication(quantity: 1)
		let service = MedicationStatusSummaryService()
		let profile = MedicationSafetyProfile(minimumHoursBetweenDoses: 4, maxDailyAmount: 5)
		let latest = event(medication: med, hoursAgo: 2)
		let events = [
			event(medication: medication(), hoursAgo: 1),
			event(medication: med, hoursAgo: -30),
			latest,
			event(medication: med, hoursAgo: 3),
			ANEventConcept(eventType: .reconcile, medication: med, dose: nil, date: referenceDate),
		]
		for (hours, warningCount) in [(0, 2), (2, 1), (24, 0)] {
			let date = referenceDate.addingTimeInterval(Double(hours) * 3600)
			let card = service.cardSummary(for: med, at: date, events: events, profile: profile)
			let detail = service.summary(for: med, at: date, events: events, profile: profile)
			#expect(card.lastDose?.id == latest.id)
			#expect(card.reviewReasons == detail.reviewReasons)
			#expect(card.reviewReasons.count == warningCount)
			#expect(card.nextWindowText == detail.nextWindowText)
			#expect((card.nextWindowText == nil) == (hours == 24))
			#expect(card.nextWindowDate == detail.nextWindowDate)
			#expect((card.nextWindowDate == nil) == (hours == 24))
			#expect(detail.refillText.contains("Low stock"))
		}
	}

	@Test("Card shows duplicate guidance and does not invent a dose when history is empty")
	func cardDuplicateAndEmpty() {
		let med = medication()
		let service = MedicationStatusSummaryService()
		let empty = service.cardSummary(for: med, at: referenceDate, events: [], profile: .empty)
		#expect(empty.lastDose == nil)
		#expect(empty.reviewReasons.isEmpty)
		#expect(empty.nextWindowText == nil)
		let recent = event(medication: med, hoursAgo: 0)
		let card = service.cardSummary(for: med, at: referenceDate, events: [recent], profile: .empty)
		#expect(card.lastDose?.id == recent.id)
		#expect(card.reviewReasons == ["This looks close to a recent duplicate log."])
	}

	@Test("Dose Check explains duplicate timing and distinguishes logged amount from the projected total")
	func cardWarningEvidence() throws {
		let med = medication()
		let latest = event(medication: med, hoursAgo: 0.25)
		let expired = event(medication: med, hoursAgo: 24, amount: 50)
		let card = MedicationStatusSummaryService().cardSummary(
			for: med, at: referenceDate, events: [latest, expired],
			profile: MedicationSafetyProfile(minimumHoursBetweenDoses: 4, maxDailyAmount: 4))
		let rows = card.reviewWarnings
		#expect(rows.count == 3)
		#expect(rows.first?.details.contains { $0.contains("30 minutes") } == true)
		#expect(rows.first?.details.contains { $0.contains("2 tablets") } == true)
		#expect(rows.dropFirst().first?.details.contains { $0.contains("15 minutes") } == true)
		#expect(rows.dropFirst().first?.details.contains { $0.contains("4 hours") } == true)
		let daily = try #require(rows.last?.details)
		#expect(daily.contains("Last 24 Hours: 2 tablets"))
		#expect(daily.contains("With this dose: 4 tablets of 4 tablets in 24 hours"))
	}

	@Test("Dose Check never presents an incompatible rolling total as complete")
	func mixedWarningEvidence() {
		let med = medication()
		let mixed = ANEventConcept(eventType: .doseTaken, medication: med,
			dose: .init(amount: 20, unit: .milliliter), date: referenceDate.addingTimeInterval(-3600))
		let card = MedicationStatusSummaryService().cardSummary(
			for: med, at: referenceDate, events: [mixed, event(medication: med, hoursAgo: 2)],
			profile: MedicationSafetyProfile(maxDailyAmount: 4))
		let details = card.reviewWarnings.flatMap(\.details)
		#expect(details.contains { $0.contains("4 tablets") })
		#expect(!details.contains { $0.contains("With this dose") || $0.contains("Last 24 Hours:") })
	}

	@Test("Duplicate review does not invent a recorded amount")
	func missingDuplicateEvidence() throws {
		let med = medication()
		let partial = ANEventConcept(eventType: .doseTaken, medication: med, dose: nil, date: referenceDate)
		let card = MedicationStatusSummaryService().cardSummary(
			for: med, at: referenceDate, events: [partial], profile: .empty)
		let warning = try #require(card.reviewWarnings.first)
		#expect(warning.details.contains("No usable amount recorded"))
		#expect(!warning.details.contains { $0.contains("2 tablets") })
	}

	private let calendar = Calendar(identifier: .gregorian)

	private var referenceDate: Date {
		DateComponents(calendar: calendar, year: 2026, month: 6, day: 5, hour: 12, minute: 0).date ?? Date(timeIntervalSince1970: 1_780_685_200)
	}

	private func medication(quantity: Double? = 12) -> ANMedicationConcept {
		ANMedicationConcept(
			clinicalName: "Ibuprofen",
			nickname: "Pain Relief",
			quantity: quantity,
			initialQuantity: 30,
			lastRefillDate: calendar.date(byAdding: .day, value: -10, to: referenceDate),
			nextRefillDate: calendar.date(byAdding: .day, value: 2, to: referenceDate),
			prescribedUnit: .tablet,
			prescribedDoseAmount: 2
		)
	}

	private func event(
		medication: ANMedicationConcept,
		hoursAgo: Double,
		amount: Double = 2
	) -> ANEventConcept {
		ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: ANDoseConcept(amount: amount, unit: .tablet),
			date: referenceDate.addingTimeInterval(-(hoursAgo * 3600))
		)
	}

	@Test("Summary includes last dose and next saved window")
	func summaryIncludesLastDoseAndNextWindow() {
		let medication = medication()
		let profile = MedicationSafetyProfile(minimumHoursBetweenDoses: 4)
		let summary = MedicationStatusSummaryService().summary(
			for: medication,
			at: referenceDate,
			events: [event(medication: medication, hoursAgo: 2)],
			profile: profile
		)

		#expect(summary.timingText.contains("Last taken"))
		let expectedLastTime = DateFormatter.localizedString(from: referenceDate.addingTimeInterval(-2 * 3600), dateStyle: .none, timeStyle: .short)
		#expect(summary.timingText.contains(expectedLastTime))
		#expect(summary.nextWindowText?.contains("Next dose window") == true)
		let expectedNextTime = DateFormatter.localizedString(from: referenceDate.addingTimeInterval(2 * 3600), dateStyle: .none, timeStyle: .short)
		#expect(summary.nextWindowText?.contains(expectedNextTime) == true)
		#expect(summary.nextWindowDate == referenceDate.addingTimeInterval(2 * 3600))
		#expect(summary.severity == .warning)
		#expect(summary.badgeText == "Waiting")
	}

	@Test("Summary includes daily limit and refill pressure text")
	func summaryIncludesDailyLimitAndRefillPressure() {
		let medication = medication(quantity: 4)
		let profile = MedicationSafetyProfile(maxDailyAmount: 6, lowStockThreshold: 5, refillLeadDays: 3)
		let summary = MedicationStatusSummaryService().summary(
			for: medication,
			at: referenceDate,
			events: [
				event(medication: medication, hoursAgo: 3),
				event(medication: medication, hoursAgo: 8)
			],
			profile: profile
		)

		#expect(summary.dailyText == "With this dose: 6 tablets of 6 tablets in 24 hours")
		#expect(summary.refillText.contains("Low stock"))
		#expect(summary.refillText.contains("Refill prep"))
	}

	@Test("The medication review uses the same reasons as a default Log Dose now")
	func reviewMatchesLogDoseGuidance() {
		let medication = medication()
		let service = MedicationStatusSummaryService()
		let profile = MedicationSafetyProfile(minimumHoursBetweenDoses: 4, maxDailyAmount: 5)
		let events = [
			event(medication: medication, hoursAgo: 2),
			event(medication: medication, hoursAgo: 3),
		]

		let summary = service.summary(for: medication, at: referenceDate, events: events, profile: profile)
		let assessment = MedicationDoseGuidanceService().assessment(
			for: medication, proposedDose: ANDoseConcept(amount: 2, unit: .tablet),
			at: referenceDate, events: events, profile: profile
		)
		#expect(summary.reviewReasons == assessment.reasons)
		#expect(summary.reviewReasons == [
			"This is earlier than your saved minimum interval.",
			"This would exceed your saved daily limit.",
		])

		let afterInterval = service.summary(for: medication, at: referenceDate.addingTimeInterval(2 * 3600), events: events, profile: profile)
		#expect(afterInterval.reviewReasons == ["This would exceed your saved daily limit."])

		let afterRollingWindow = service.summary(for: medication, at: referenceDate.addingTimeInterval(24 * 3600), events: events, profile: profile)
		#expect(afterRollingWindow.reviewReasons.isEmpty)
	}

	@Test("The medication review includes cautions and recent duplicate logs")
	func reviewIncludesCautionsAndDuplicateLogs() {
		let medication = medication()
		let service = MedicationStatusSummaryService()
		let caution = service.summary(
			for: medication, at: referenceDate, events: [event(medication: medication, hoursAgo: 3)],
			profile: MedicationSafetyProfile(maxDailyAmount: 5)
		)
		#expect(caution.severity == .caution)
		#expect(caution.reviewReasons == ["This would bring you close to your saved daily limit."])

		let duplicate = service.summary(
			for: medication, at: referenceDate, events: [event(medication: medication, hoursAgo: 0)],
			profile: .empty
		)
		#expect(duplicate.severity == .warning)
		#expect(duplicate.reviewReasons == ["This looks close to a recent duplicate log."])
	}

	@Test("Accessibility summary contains medication name and non-color status")
	func accessibilitySummaryContainsMedicationNameAndStatus() {
		let medication = medication()
		let summary = MedicationStatusSummaryService().summary(
			for: medication,
			at: referenceDate,
			events: [],
			profile: .empty
		)

		#expect(summary.reviewReasons.isEmpty)
		#expect(summary.accessibilityLabel.contains("Pain Relief"))
		#expect(summary.accessibilityLabel.contains("No doses logged yet"))
		#expect(summary.accessibilityLabel.contains("No dose limits saved"))
	}
}
