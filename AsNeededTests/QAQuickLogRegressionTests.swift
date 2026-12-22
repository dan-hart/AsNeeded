import ANModelKit
@testable import AsNeeded
import Foundation
import SwiftUI
import Testing

@MainActor
@Suite("QA quick log dispatch", .serialized)
struct QAQuickLogRegressionTests {
	@Test("A medication row can log with no recording history")
	func firstRowDose() async throws {
		let preferences = try IsolatedTestPreferences()
		let store = DataStore(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: preferences.defaults, defaultsDomainName: preferences.name)
		let medication = ANMedicationConcept(clinicalName: "Synthetic first", quantity: 20, prescribedUnit: .tablet, prescribedDoseAmount: 1)
		try await store.addMedication(medication)
		var eventCountsAtFeedback: [Int] = []
		let model = MedicationListViewModel(dataStore: store, defaults: preferences.defaults, onQuickLogSaved: {
			eventCountsAtFeedback.append(store.events.count)
		})
		#expect(store.lastLoggedMedication == nil)
		var results: [Bool] = []
		let hold = try #require(model.quickLogAction(forCard: medication) { results.append($0) })
		#expect(await hold())
		#expect(results == [true])
		#expect(eventCountsAtFeedback == [1])
		#expect(model.logMedication == nil)
		#expect(model.showQuickLogToast)
		#expect(model.quickLogFeedback?.undoEventID == store.events.first?.id)
		#expect(store.events.count == 1)
		#expect(store.medications.first?.quantity == 19)
	}

	@Test("Row logging targets its medication regardless of last recorded dose")
	func differentRowDose() async throws {
		let preferences = try IsolatedTestPreferences()
		let store = DataStore(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: preferences.defaults, defaultsDomainName: preferences.name)
		let first = ANMedicationConcept(clinicalName: "Synthetic first", quantity: 20, prescribedUnit: .tablet, prescribedDoseAmount: 1)
		let second = ANMedicationConcept(clinicalName: "Synthetic second", quantity: 30, prescribedUnit: .tablet, prescribedDoseAmount: 2)
		try await store.addMedication(first)
		try await store.addMedication(second)
		let model = MedicationListViewModel(dataStore: store, defaults: preferences.defaults)
		#expect(await model.quickLog(medication: first))
		let hold = try #require(model.quickLogAction(forCard: second) { _ in })
		#expect(await hold())
		#expect(store.events.count == 2)
		#expect(store.events.filter { $0.medication?.id == second.id }.count == 1)
		let event = try #require(store.events.first { $0.medication?.id == second.id })
		#expect(event.dose?.amount == 2)
		#expect(event.dose?.unit == .tablet)
		#expect(store.medications.first { $0.id == second.id }?.quantity == 28)
		let undoID = try #require(model.quickLogFeedback?.undoEventID)
		#expect(undoID == event.id)
		#expect(await model.undoLastQuickLog(eventID: undoID))
		#expect(store.events.map { $0.medication?.id } == [first.id])
		#expect(store.medications.first { $0.id == first.id }?.quantity == 19)
		#expect(store.medications.first { $0.id == second.id }?.quantity == 30)
	}

	@Test("A card cannot quick log without a default or during editing or review")
	func unavailableCard() async throws {
		let preferences = try IsolatedTestPreferences()
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(preferences.name)
		defer { try? FileManager.default.removeItem(at: directory) }
		let store = DataStore(storageDirectory: directory, defaults: preferences.defaults, defaultsDomainName: preferences.name)
		let med = ANMedicationConcept(clinicalName: "Sample", quantity: 10, prescribedUnit: .tablet, prescribedDoseAmount: 1)
		try await store.addMedication(med)
		let model = MedicationListViewModel(dataStore: store, defaults: preferences.defaults)
		let nameOnly = ANMedicationConcept(clinicalName: "Name only")
		#expect(model.quickLogAction(forCard: nameOnly) { _ in } == nil)
		let hold = try #require(model.quickLogAction(forCard: med) { _ in Issue.record("Unexpected save attempt") })
		model.editMode = .active
		#expect(await !hold())
		model.editMode = .inactive
		model.logMedication = med
		#expect(await !hold())
		#expect(store.events.isEmpty)
		#expect(store.medications.first?.quantity == 10)
	}

	@Test("An archived row cannot record or decrement stock")
	func archivedRowsCannotLog() async throws {
		let preferences = try IsolatedTestPreferences()
		let store = DataStore(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: preferences.defaults, defaultsDomainName: preferences.name)
		var medication = ANMedicationConcept(clinicalName: "Synthetic archived", quantity: 20, prescribedUnit: .tablet, prescribedDoseAmount: 1)
		medication.isArchived = true
		try await store.addMedication(medication)
		let model = MedicationListViewModel(dataStore: store, defaults: preferences.defaults)
		#expect(!(await model.quickLog(medication: medication)))
		#expect(store.events.isEmpty)
		#expect(store.medications.first?.quantity == 20)
	}

	@Test("Only active cards with a complete, usable saved dose offer Quick Log")
	func cardEligibility() {
		var med = ANMedicationConcept(clinicalName: "Sample")
		#expect(!QuickLogHintPolicy.canQuickLogFromCard(med))
		med.prescribedDoseAmount = 0.5
		#expect(!QuickLogHintPolicy.canQuickLogFromCard(med))
		med.prescribedUnit = .tablet
		#expect(QuickLogHintPolicy.canQuickLogFromCard(med))
		med.isArchived = true
		#expect(!QuickLogHintPolicy.canQuickLogFromCard(med))
		med.isArchived = false
		for amount: Double? in [nil, 0, -1, .infinity, .nan] {
			med.prescribedDoseAmount = amount
			#expect(!QuickLogHintPolicy.canQuickLogFromCard(med))
		}
		med.prescribedDoseAmount = 1
		med.friendlyDoseConversion = ANFriendlyDoseConversion(
			friendlyUnit: .cup, measuredAmount: 30, measuredUnit: .milliliter)
		#expect(med.friendlyDoseConversion != nil)
		#expect(!QuickLogHintPolicy.canQuickLogFromCard(med))
	}

	@Test("A changed saved amount or unit cancels a quick log from a stale card")
	func staleDefault() async throws {
		let preferences = try IsolatedTestPreferences()
		let store = DataStore(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), defaults: preferences.defaults, defaultsDomainName: preferences.name)
		let original = ANMedicationConcept(clinicalName: "Sample", quantity: 10, prescribedUnit: .tablet, prescribedDoseAmount: 2)
		try await store.addMedication(original)
		let model = MedicationListViewModel(dataStore: store, defaults: preferences.defaults, onQuickLogSaved: {
			Issue.record("A rejected Quick Log must not give success feedback")
		})
		var results: [Bool] = []
		let hold = try #require(model.quickLogAction(forCard: original) { results.append($0) })
		var changed = original
		changed.prescribedDoseAmount = 1
		try await store.updateMedication(changed)
		#expect(await !hold())
		changed.prescribedDoseAmount = 2
		changed.prescribedUnit = .capsule
		try await store.updateMedication(changed)
		#expect(await !hold())
		#expect(store.events.isEmpty)
		#expect(store.medications.first?.quantity == 10)
		#expect(results == [false, false])
		#expect(model.quickLogFeedback == nil)
	}
}
