import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@MainActor
struct DailySchedulePersistenceTests {
	@Test("Daily plans survive two reopens and backups without exporting device consent", .tags(.coreDataIntegrity))
	func roundTrip() async throws {
		let fixture = try AtomicPersistenceTests.AtomicFixture()
		defer { fixture.cleanup() }
		let plan = try #require(DailyScheduleDraft.parse(DailyScheduleTests.example)?.plan)
		let slot = try #require(plan.slots.first)
		let medication = ANMedicationConcept(clinicalName: "Sample", dailySchedule: plan)
		let legacy = ANMedicationConcept(clinicalName: "Legacy", minimumHoursBetweenDoses: 8)
		try await fixture.store.addMedication(legacy)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 0.75, unit: plan.unit), scheduledSlotID: slot.id)
		try await fixture.store.recordDose(event, shouldRecordForReview: false)
		let optIns = DailyScheduleOptIns(defaults: fixture.defaults)
		#expect(optIns.replace([medication.id.uuidString: plan.id.uuidString]))
		func reopen() -> DataStore {
			DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		}
		for _ in 0..<2 {
			let recovered = try await reopen().prepareForAccess()
			#expect(recovered.medications.first { $0.id == medication.id }?.dailySchedule == plan)
			#expect(recovered.medications.first { $0.id == legacy.id } == legacy)
			let log = try #require(recovered.events.first)
			#expect(log.scheduledSlotID == slot.id)
			#expect(log.dose?.amount == 0.75 && log.scheduledDoseAmount == 1)
			#expect(log.scheduledDoseUnit == .milligram)
		}
		let redacted = try await fixture.store.exportDataAsJSON(redactNames: true, includeSettings: true)
		let safe = String(decoding: redacted, as: UTF8.self)
		#expect(!safe.contains("dailySchedule") && !safe.contains("scheduledSlotID"))
		#expect(!safe.contains(plan.id.uuidString) && !safe.contains(slot.id.uuidString))
		let backup = try await fixture.store.exportDataAsJSON(includeSettings: true)
		#expect(!String(decoding: backup, as: UTF8.self).contains(UserDefaultsKeys.dailyScheduleReminderIDs))
		let other = try AtomicPersistenceTests.AtomicFixture()
		defer { other.cleanup() }
		try await other.store.importDataFromJSON(backup)
		let restored = try await other.store.prepareForAccess()
		#expect(restored.medications.contains(medication))
		#expect(restored.events.first?.scheduledSlotID == slot.id)
		#expect(!DailyScheduleOptIns(defaults: other.defaults).contains(medication))
		#expect(UserDefaultsKeys.keysToNeverExport.contains(UserDefaultsKeys.dailyScheduleReminderIDs))
		#expect(UserDefaultsKeys.keysToRemove.contains(UserDefaultsKeys.dailyScheduleReminderIDs))
	}

	@Test func duplicateProtectionIncludesHistoryAndStock() throws {
		let plan = try #require(DailyScheduleDraft.parse(DailyScheduleTests.example)?.plan)
		let slot = try #require(plan.slots.first)
		let medication = ANMedicationConcept(clinicalName: "Sample", quantity: 20,
			prescribedUnit: .milligram, prescribedDoseAmount: 1, dailySchedule: plan)
		var snapshot = MedicationPersistenceSnapshot(medications: [medication], events: [])
		let date = Date(timeIntervalSinceReferenceDate: 700000000)
		let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: date))
		func entry(_ time: Date) -> ANEventConcept {
			ANEventConcept(eventType: .doseTaken, medication: medication,
				dose: ANDoseConcept(amount: 0.5, unit: .milligram), date: time, scheduledSlotID: slot.id)
		}
		let first = entry(date)
		try snapshot.recordDose(first)
		try snapshot.recordDose(first)
		#expect(throws: PersistenceTransactionError.self) { try snapshot.recordDose(entry(date)) }
		#expect(snapshot.events.count == 1 && snapshot.medications.first?.quantity == 19.5)
		let second = entry(tomorrow)
		try snapshot.recordDose(second)
		#expect(throws: PersistenceTransactionError.self) {
			try snapshot.editEvent(id: second.id) { $0.date = date }
		}
		#expect(snapshot.events.count == 2 && snapshot.medications.first?.quantity == 19)
		snapshot.deleteEvents(ids: [first.id])
		try snapshot.recordDose(entry(date))
		#expect(snapshot.events.count == 2 && snapshot.medications.first?.quantity == 19)
	}

	@Test func rejectStaleEditorAfterScheduleEdit() throws {
		let plan = try #require(DailyScheduleDraft.parse(DailyScheduleTests.example)?.plan)
		let slot = try #require(plan.slots.first)
		let medication = ANMedicationConcept(clinicalName: "Sample", dailySchedule: plan)
		var snapshot = MedicationPersistenceSnapshot(medications: [medication], events: [])
		snapshot.medications[0].dailySchedule = nil
		let event = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 1, unit: .milligram), scheduledSlotID: slot.id)
		#expect(throws: PersistenceTransactionError.self) { try snapshot.recordDose(event) }
		#expect(snapshot.events.isEmpty)
	}
}
