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
