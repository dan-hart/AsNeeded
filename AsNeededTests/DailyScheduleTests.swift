import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@MainActor
struct DailyScheduleTests {
	static let example = "5 mg daily. 1 mg at 8:00 AM, 1 mg at 10:30 AM, 1 mg at 12:30 PM, 1 mg at 3:30 PM, 1 mg at 7:00 PM."

	@Test func fiveTimesAndSeparateReview() throws {
		var draft = try #require(DailyScheduleDraft.parse(Self.example))
		#expect(draft.slots.map(\.minuteOfDay) == [480, 630, 750, 930, 1140])
		#expect(draft.total == 5)
		#expect(draft.sum == 5)
		#expect(!draft.ready)
		draft.checked = Set(draft.slots.map(\.id))
		#expect(!draft.ready)
		draft.totalChecked = true
		#expect(draft.ready)
		let first = try #require(draft.slots.first)
		draft.replace(id: first.id, with: nil)
		#expect(draft.sum == 4)
		#expect(!draft.ready)
		draft.replace(id: first.id, with: first)
		#expect(!draft.ready)
		draft.checked.insert(first.id)
		#expect(draft.ready)
	}

	@Test func totalAloneNeverSuggestsTimesOrAmounts() throws {
		let draft = try #require(DailyScheduleDraft.parse("Take 5 mg daily."))
		#expect(draft.slots.isEmpty)
		#expect(draft.plan == nil)
		#expect(draft.total == 5)
		#expect(!draft.ready)
	}

	@Test func rejectPartialOrConflictingInstructions() {
		for input in ["5 mg daily. 1 mg at 8:00 AM and as needed", "5 mg daily. 5 ml at 8:00 AM",
			"5 mg daily. 2 mg at 8:00 AM, 3 mg at 8:00 AM", "5 mg daily. 5 mg at 13:00 PM",
			"5 mg daily. 1-2 mg at 8:00 AM", "5 mg daily. 0 mg at 9:30 AM", "5 mg daily. 5 mg at 7:00 PM,"] {
			#expect(DailyScheduleDraft.parse(input) == nil)
		}
		#expect(DailyScheduleDraft.parse("5 mg daily. 6 mg at 9:00 AM")?.plan == nil)
		#expect(DailyScheduleDraft.parse("5 mg daily. 4 mg at 9:00 AM")?.plan == nil)
	}

	@Test func unequalDosesAndClockBoundaries() throws {
		#expect(DailyScheduleDraft.amount(".5") == 0.5)
		let draft = try #require(DailyScheduleDraft.parse("0.3 mL daily. 0.2 mL at 12:05 PM, 0.1 mL at 12:00 AM"))
		#expect(draft.plan?.unit == .milliliter)
		#expect(draft.plan?.dailyTotal == 0.3)
		#expect(draft.slots.map(\.minuteOfDay) == [0, 725])
		#expect(draft.slots.map(\.amount) == [0.1, 0.2])
	}

	@Test func draftRoundTripAndConflictingLimits() throws {
		let plan = try #require(DailyScheduleDraft.parse(Self.example)?.plan)
		let editor = MedicationEditViewModel(medication: nil)
		editor.clinicalName = "Sample"
		editor.dailySchedule = plan
		#expect(editor.isFormValid)
		let medication = editor.buildMedication()
		#expect(medication.maximumDailyDoseAmount == nil)
		#expect(medication.prescribedDoseAmount == nil)
		#expect(medication.prescribedUnit == nil)
		let reopened = MedicationEditViewModel(medication: medication)
		#expect(reopened.dailySchedule == plan)
		reopened.minimumHoursBetweenDosesText = "3"
		#expect(!reopened.isFormValid)
		reopened.minimumHoursBetweenDosesText = "2"
		#expect(reopened.isFormValid)
		reopened.prescribedDoseText = "1"
		reopened.selectPrescribedUnit(.tablet)
		#expect(reopened.scheduleConflict != nil)
		reopened.selectPrescribedUnit(.milligram)
		reopened.maxDailyAmountText = "4"
		#expect(reopened.scheduleConflict != nil)
		reopened.maxDailyAmountText = "6"
		reopened.maxDoseAmountText = "0.5"
		#expect(reopened.scheduleConflict != nil)
		reopened.maxDoseAmountText = "1"
		#expect(reopened.scheduleConflict == nil)
		reopened.dailySchedule = nil
		#expect(reopened.buildMedication().dailySchedule == nil)
	}

	@Test func checkOvernightSpacing() throws {
		let plan = try #require(DailyScheduleDraft.parse("3 mg daily. 2 mg at 11:00 PM, 1 mg at 1:00 AM")?.plan)
		let editor = MedicationEditViewModel(medication: ANMedicationConcept(clinicalName: "Sample", dailySchedule: plan))
		editor.minimumHoursBetweenDosesText = "3"
		#expect(editor.scheduleConflict != nil)
	}

	@Test func loggingAndActualAmounts() throws {
		let plan = try #require(DailyScheduleDraft.parse("3 mg daily. 2 mg at 9:00 AM, 1 mg at 5:00 PM")?.plan)
		let medication = ANMedicationConcept(clinicalName: "Sample", dailySchedule: plan)
		let slot = try #require(plan.slots.first)
		let session = LogDoseView.Session()
		session.prepare(medication: medication, slot: slot)
		let log = session.draft(for: medication)
		#expect(log.amount == 2)
		#expect(log.selectedUnit == .milligram)
		#expect(log.scheduledSlot == slot)
		session.reset()
		#expect(session.draft(for: medication).amount == 0)
		let now = Date()
		let taken = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 1.5, unit: .milligram), date: now, scheduledSlotID: slot.id)
		var extra = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 0.5, unit: .milligram), date: now)
		var yesterday = taken
		yesterday.date = now.addingTimeInterval(-100000)
		var other = taken
		other.medication = ANMedicationConcept(clinicalName: "Other")
		let day = ScheduledDay(plan: plan, medicationID: medication.id, events: [taken, extra, yesterday, other], day: now)
		#expect(day.records(for: slot).count == 1)
		#expect(day.hasOtherEntries)
		#expect(day.logged == 2)
		extra.dose?.unit = .tablet
		#expect(ScheduledDay(plan: plan, medicationID: medication.id, events: [taken, extra], day: now).logged == nil)
	}
}
