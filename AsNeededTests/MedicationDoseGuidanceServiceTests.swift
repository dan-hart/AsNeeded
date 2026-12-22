import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@Suite("MedicationDoseGuidanceService Tests", .tags(.unit))
struct MedicationDoseGuidanceServiceTests {
	private let calendar = Calendar(identifier: .gregorian)

	private func medication(
		quantity: Double? = 30,
		unit: ANUnitConcept = .tablet,
		dose: Double = 2
	) -> ANMedicationConcept {
		ANMedicationConcept(
			clinicalName: "Ibuprofen",
			nickname: nil,
			quantity: quantity,
			initialQuantity: 60,
			lastRefillDate: calendar.date(byAdding: .day, value: -15, to: .now),
			nextRefillDate: calendar.date(byAdding: .day, value: 10, to: .now),
			prescribedUnit: unit,
			prescribedDoseAmount: dose
		)
	}

	private func event(
		medication: ANMedicationConcept,
		hoursAgo: Double,
		amount: Double = 2,
		unit: ANUnitConcept = .tablet
	) -> ANEventConcept {
		ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: ANDoseConcept(amount: amount, unit: unit),
			date: Date().addingTimeInterval(-(hoursAgo * 3600))
		)
	}

	@Test("Unrepresentable refill estimates stay unavailable", arguments: [1e30, Double(Int.max), Double.greatestFiniteMagnitude, Double.infinity, Double.nan])
	func refillProjectionHandlesUnrepresentableQuantity(quantity: Double) {
		let medication = medication(quantity: quantity)
		let date = Date(timeIntervalSince1970: 1_700_000_000)
		let dose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 1, unit: .tablet), date: date)
		let projection = MedicationDoseGuidanceService().refillProjection(for: medication, at: date, events: [dose])
		#expect(projection.estimatedDaysRemaining == nil)
		#expect(projection.projectedRunOutDate == nil)
	}

	@Test("Nonfinite recent usage does not produce a refill estimate", arguments: [Double.infinity, Double.nan, Double.greatestFiniteMagnitude])
	func refillProjectionHandlesNonfiniteUsage(amount: Double) {
		let medication = medication()
		let date = Date(timeIntervalSince1970: 1_700_000_000)
		let dose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: amount, unit: .tablet), date: date)
		let projection = MedicationDoseGuidanceService().refillProjection(for: medication, at: date, events: [dose, dose])
		#expect(projection.estimatedDaysRemaining == nil)
		#expect(projection.projectedRunOutDate == nil)
	}

	@Test("Overflowing refill quotient stays unavailable")
	func refillProjectionHandlesOverflowingQuotient() {
		let medication = medication(quantity: Double.greatestFiniteMagnitude)
		let date = Date(timeIntervalSince1970: 1_700_000_000)
		let dose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: Double.leastNonzeroMagnitude, unit: .tablet), date: date)
		let projection = MedicationDoseGuidanceService().refillProjection(for: medication, at: date, events: [dose])
		#expect(projection.estimatedDaysRemaining == nil)
		#expect(projection.projectedRunOutDate == nil)
	}

	@Test("Optional and fractional stock retain refill behavior")
	func refillProjectionPreservesOptionalAndFractionalStock() {
		let date = Date(timeIntervalSince1970: 1_700_000_000)
		for quantity: Double? in [nil, 0, 0.25, 0.75] {
			let medication = medication(quantity: quantity)
			let dose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: date)
			let projection = MedicationDoseGuidanceService().refillProjection(for: medication, at: date, events: [dose])
			let expectedDays = quantity.flatMap { $0 > 0 ? Int($0 / 0.5) : nil }
			#expect(projection.estimatedDaysRemaining == expectedDays)
			#expect((projection.projectedRunOutDate != nil) == (expectedDays != nil))
		}
	}

	@Test("Refill dates outside calendar arithmetic remain unavailable")
	func refillProjectionRejectsUnsupportedDate() {
		let medication = medication(quantity: 1e12)
		let date = Date(timeIntervalSince1970: 1_700_000_000)
		let dose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 1, unit: .tablet), date: date)
		let projection = MedicationDoseGuidanceService().refillProjection(for: medication, at: date, events: [dose])
		#expect(projection.estimatedDaysRemaining == 1_000_000_000_000)
		#expect(projection.projectedRunOutDate == nil)
	}

	@Test("Assessment warns when minimum interval has not elapsed")
	func assessmentWarnsWhenMinimumIntervalNotElapsed() {
		let medication = medication()
		let profile = MedicationSafetyProfile(minimumHoursBetweenDoses: 4)
		let service = MedicationDoseGuidanceService()

		let assessment = service.assessment(
			for: medication,
			proposedDose: ANDoseConcept(amount: 2, unit: .tablet),
			at: .now,
			events: [event(medication: medication, hoursAgo: 2)],
			profile: profile
		)

		#expect(assessment.severity == .warning)
		#expect(assessment.nextEligibleDate != nil)
		#expect(assessment.reasons.contains { $0.contains("minimum interval") })
	}

	@Test("Label range upper end and old caution values never extend the minimum wait", arguments: [
		ANUnitConcept.tablet, .milliliter, .puff
	])
	func labelRangeUsesShorterInterval(unit: ANUnitConcept) {
		let now = Date(timeIntervalSince1970: 1_800_000_000)
		let med = ANMedicationConcept(clinicalName: "Synthetic", prescribedUnit: unit,
			prescribedDoseAmount: 2, minimumHoursBetweenDoses: 4, maximumDailyDoseAmount: 12)
		let prior = ANEventConcept(eventType: .doseTaken, medication: med, dose: .init(amount: 2, unit: unit),
			date: now.addingTimeInterval(-3 * 3600))
		let draft = ANDoseConcept(amount: 2, unit: unit)
		let profile = MedicationSafetyProfile(cautionHoursBetweenDoses: 8, labelIntervalUpperHours: 6)
		let service = MedicationDoseGuidanceService()
		let tooSoon = service.assessment(for: med, proposedDose: draft, at: now, events: [prior], profile: profile)
		#expect(tooSoon.reasons == ["This is earlier than your saved minimum interval."])
		#expect(tooSoon.nextEligibleDate == now.addingTimeInterval(3600))
		let atFour = service.assessment(for: med, proposedDose: draft, at: now.addingTimeInterval(3600), events: [prior], profile: profile)
		#expect(atFour.reasons.isEmpty)
	}

	@Test("Log Dose uses forward-looking copy across midnight and respects exact rolling boundaries")
	func logDoseCopyAndBoundaries() {
		let formatter = ISO8601DateFormatter()
		guard let now = formatter.date(from: "2026-12-11T01:00:00Z") else {
			Issue.record("Could not create the fixed evaluation date.")
			return
		}
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .tablet,
			prescribedDoseAmount: 2, minimumHoursBetweenDoses: 4, maximumDailyDoseAmount: 3)
		let proposed = ANDoseConcept(amount: 2, unit: .tablet)
		let beforeMidnight = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 2, unit: .tablet), date: now.addingTimeInterval(-2 * 3_600))
		let exactly24Hours = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 2, unit: .tablet), date: now.addingTimeInterval(-24 * 3_600))
		let service = MedicationDoseGuidanceService()
		let active = service.assessment(for: medication, proposedDose: proposed, at: now,
			events: [beforeMidnight, exactly24Hours], useLogDoseWarningCopy: true)
		#expect(active.reasons == [
			"It’s too soon to log another dose based on the time you set between doses.",
			"Adding this dose would put you over your limit for the past 24 hours."
		])
		#expect(active.projectedDailyTotal == 4)
		let expired = service.assessment(for: medication, proposedDose: proposed, at: now,
			events: [exactly24Hours], useLogDoseWarningCopy: true)
		#expect(expired.reasons.isEmpty)
		#expect(expired.projectedDailyTotal == 2)
		let otherSurface = service.assessment(for: medication, proposedDose: proposed, at: now,
			events: [beforeMidnight])
		#expect(otherSurface.reasons == [
			"This is earlier than your saved minimum interval.",
			"This would exceed your saved daily limit."
		])
	}

	@Test("Guidance preserves equal-time ordering and local active days across the fall clock change")
	func localActiveDaysAndEqualTimes() throws {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
		let service = MedicationDoseGuidanceService(calendar: calendar)
		let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
		let medication = medication()
		let now = day.addingTimeInterval(24.5 * 3600)
		func entry(_ hours: Double, _ amount: Double, _ unit: ANUnitConcept = .tablet) -> ANEventConcept {
			ANEventConcept(eventType: .doseTaken, medication: medication,
				dose: .init(amount: amount, unit: unit), date: day.addingTimeInterval(hours * 3600))
		}
		let events = [entry(24.5, 1), entry(-1, 1), entry(2.5, 2), entry(1.5, 3),
			entry(21, 20, .milliliter), entry(25, 100), entry(24.5, 2)]
		let assessment = service.assessment(for: medication, proposedDose: .init(amount: 2, unit: .tablet),
			at: now, events: events)
		#expect(assessment.lastDoseDate == now)
		#expect(assessment.isDuplicateCandidate)
		#expect(assessment.dailyTotal == 8)
		#expect(service.refillProjection(for: medication, at: now, events: events).averageDailyUsage == 4.5)
	}

	@Test("Assessment marks duplicate candidates within duplicate window")
	func assessmentMarksDuplicateCandidates() {
		let medication = medication()
		let profile = MedicationSafetyProfile(duplicateDoseWindowMinutes: 30)
		let recentEvent = ANEventConcept(
			eventType: .doseTaken,
			medication: medication,
			dose: ANDoseConcept(amount: 2, unit: .tablet),
			date: Date().addingTimeInterval(-10 * 60)
		)
		let service = MedicationDoseGuidanceService()

		let assessment = service.assessment(
			for: medication,
			proposedDose: ANDoseConcept(amount: 2, unit: .tablet),
			at: .now,
			events: [recentEvent],
			profile: profile
		)

		#expect(assessment.isDuplicateCandidate == true)
		#expect(assessment.reasons.contains { $0.contains("duplicate") })
	}

	@Test("Assessment cautions when projected daily total is close to daily limit")
	func assessmentCautionsNearDailyLimit() {
		let medication = medication()
		let profile = MedicationSafetyProfile(maxDailyAmount: 8)
		let service = MedicationDoseGuidanceService()
		let events = [
			event(medication: medication, hoursAgo: 2, amount: 2),
			event(medication: medication, hoursAgo: 6, amount: 2),
			event(medication: medication, hoursAgo: 12, amount: 2),
		]

		let assessment = service.assessment(
			for: medication,
			proposedDose: ANDoseConcept(amount: 1.5, unit: .tablet),
			at: .now,
			events: events,
			profile: profile
		)

		#expect(assessment.severity == .caution)
		#expect(assessment.projectedDailyTotal == 7.5)
	}

	@Test("Refill projection identifies low stock and refill soon states")
	func refillProjectionIdentifiesLowStockAndRefillSoon() {
		let medication = medication(quantity: 6)
		let profile = MedicationSafetyProfile(
			lowStockThreshold: 10,
			refillLeadDays: 7
		)
		let service = MedicationDoseGuidanceService()
		let events = [
			event(medication: medication, hoursAgo: 12, amount: 2),
			event(medication: medication, hoursAgo: 36, amount: 2),
			event(medication: medication, hoursAgo: 60, amount: 2),
		]

		let projection = service.refillProjection(
			for: medication,
			events: events,
			profile: profile
		)

		#expect(projection.lowStock == true)
		#expect(projection.refillSoon == true)
		#expect(projection.projectedRunOutDate != nil)
	}
}
