import ANModelKit
@testable import AsNeeded
import Foundation
import Testing
import UIKit

@MainActor
struct MedicationLabelTests {
	private func suggestions(_ lines: [String]) -> LabelSuggestions {
		LabelSuggestions(lines: lines.map { .init(text: $0) })
	}

	@Test("Keep formulation, units, and every line of the printed directions")
	func wrapped() {
		let result = suggestions(["Sample Pharmacy", "Patient: Example", "Sample XR 125 mg/5 mL",
			"Take one every 4-6 hours", "only if needed.", "Do not repeat.", "Refills: 2"])
		#expect(result.values[.name] == "Sample XR")
		#expect(result.values[.strength] == "125 mg/5 mL")
		#expect(result.values[.directions] == "Take one every 4-6 hours\nonly if needed.\nDo not repeat.")
	}

	@Test("Preserve printed strength without number conversion", arguments: ["0.5 mg", "0,5 mg", "5 mg/325 mg", "5-325 MG", "25 mcg", "2%", "100 units/mL"])
	func strengths(strength: String) {
		let result = suggestions(["SAMPLE \(strength) ER", "Take as directed"])
		#expect(result.values[.name] == "SAMPLE ER")
		#expect(result.values[.strength] == strength)
	}

	@Test("Missing, conflicting, cropped or private text does not become a suggestion")
	func ambiguity() {
		#expect(suggestions(["Patient: Test", "0.5 mg", "Rx #123", "Refills: 1"]).values.isEmpty)
		#expect(suggestions(["Sample 5 mg", "Another 10 mg", "Take one."]).values.isEmpty)
		#expect(suggestions(["Take 5 mg", "Take 10 mg"]).values.isEmpty)
		#expect(suggestions(["Sample", "0.5 mg", "Take one every"]).values[.directions] == nil)
		#expect(suggestions(["Take one every day", "Patient: Example"]).values[.directions] == nil)
		#expect(suggestions(["Take one every day", "Do not exceed 10 mg"]).values[.name] == nil)
		#expect(suggestions(["Sample 5 mg", "Take one", "Example Person"]).values[.directions] == nil)
		#expect(suggestions(["Example Person", "5 mg"]).values[.name] == nil)
		#expect(suggestions(["Sample 25 mg", "Take one", "Another 5 mg"]).values.isEmpty)
		let clipped = LabelSuggestions(lines: [.init(text: "Sample 5 mg", rect: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.1))])
		#expect(clipped.values.isEmpty)
	}

	@Test("Nothing leaves review without an explicit decision for every field")
	func review() throws {
		var review = MedicationLabelReview([.directions: "Take one every 4.6 hours"])
		review.confirm(.name, omit: true)
		review.confirm(.name)
		#expect(review.next == .name)
		review.edit(.name, text: " Sample XR ")
		review.confirm(.name)
		review.confirm(.strength)
		#expect(review.next == .strength)
		review.confirm(.strength, omit: true)
		#expect(review.result == nil)
		review.confirm(.directions)
		review.edit(.directions, text: "Take one every 4-6 hours")
		#expect(review.result == nil)
		review.confirm(.directions)
		let checked = try #require(review.result)
		#expect(checked.name == "Sample XR")
		#expect(checked.details.directions == "Take one every 4-6 hours")
		#expect(checked.details.strength == nil)
		review.edit(.name, text: "Sample ER")
		review.confirm(.name)
		#expect(review.next == .strength)
		review.confirm(.strength, omit: true)
		#expect(review.next == .directions)
		review.confirm(.directions, omit: true)
		#expect(review.result?.details.directions == nil)
		#expect(MedicationLabelReview(review.values).result == nil)
	}

	@Test("Vision recognizes a fictional printed label and locates the original text")
	func recognizeStill() async throws {
		let photo = UIGraphicsImageRenderer(size: CGSize(width: 820, height: 480)).image { context in
			UIColor.white.setFill()
			context.fill(CGRect(x: 0, y: 0, width: 820, height: 480))
			for (i, text) in ["SAMPLE XR 25 mg", "Take one daily"].enumerated() {
				(text as NSString).draw(at: CGPoint(x: 80, y: 76 + i * 154),
					withAttributes: [.font: UIFont.systemFont(ofSize: 58, weight: .medium), .foregroundColor: UIColor.black])
			}
		}
		let (_, read) = try await LabelRecognition.read(photo)
		#expect(read.values[.name]?.uppercased() == "SAMPLE XR")
		#expect(read.values[.strength]?.lowercased() == "25 mg")
		#expect(read.values[.directions]?.lowercased() == "take one daily")
		let region = try #require(read.regions[.name])
		#expect(region.midY < 0.5)
		#expect(region.width > 0.2)
	}

	@Test("Checked label edits stay local to the draft, without filling dose, limits or stock")
	func draft() throws {
		let session = MedicationEditViewModel.Session()
		let draft = session.draft(for: nil)
		draft.nickname = "Existing nickname"
		var review = MedicationLabelReview(suggestions(["Sample XR 5 mg", "Take 2 every 4-6 hours"]).values)
		for field in LabelField.allCases { review.confirm(field) }
		draft.applyLabel(try #require(review.result))
		let result = draft.buildMedication()
		#expect(result.clinicalName == "Sample XR")
		#expect(result.nickname == "Existing nickname")
		#expect(result.prescribedDoseAmount == nil && result.prescribedUnit == nil)
		#expect(result.minimumHoursBetweenDoses == nil && result.maximumDailyDoseAmount == nil)
		#expect(result.quantity == nil && result.rxNormCode == nil)
		#expect(session.draft(for: nil).label?.strength == "5 mg")
		#expect(draft.isFormValid)
		draft.clinicalName = "Different"
		#expect(!draft.isFormValid)
		session.reset()
		#expect(session.draft(for: nil).label == nil)
	}

	@Test("Save, reopen, edit label alone, redact, merge, restore, delete and clear", .tags(.coreDataIntegrity))
	func storage() async throws {
		let fixture = try AtomicPersistenceTests.AtomicFixture()
		defer { fixture.cleanup() }
		let med = ANMedicationConcept(clinicalName: "Sample XR")
		let details = MedicationLabelDetails(strength: "0.5 mg", directions: "Example text")
		let list = MedicationListViewModel(dataStore: fixture.store, defaults: fixture.defaults, observesMedicationList: false)
		let saved = await list.add(med, label: details)
		#expect(saved)
		let reopened = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		_ = try await reopened.prepareForAccess()
		#expect(reopened.medicationLabel(for: med.id) == details)
		let backup = try await reopened.exportDataAsJSON()
		for redactNames in [true, false] {
			let redacted = try await reopened.exportDataAsJSON(redactNames: redactNames, redactNotes: !redactNames)
			let text = String(decoding: redacted, as: UTF8.self)
			#expect(!text.contains("medicationLabels") && !text.contains("Example text") && !text.contains("0.5 mg"))
		}
		let changed = MedicationLabelDetails(strength: nil, directions: "Changed")
		let detail = MedicationDetailViewModel(dataStore: reopened)
		let edit = await detail.saveEdit(updated: med, original: med, label: changed)
		#expect(edit != nil)
		#expect(detail.label(for: med.id) == changed)
		try await reopened.importDataFromJSON(backup, mergeExisting: true)
		#expect(reopened.medicationLabel(for: med.id) == changed)
		try await reopened.importDataFromJSON(backup)
		#expect(reopened.medicationLabel(for: med.id) == details)
		let legacy = try await reopened.exportDataAsJSON(redactNotes: true)
		try await reopened.importDataFromJSON(legacy)
		#expect(reopened.medicationLabel(for: med.id) == nil)
		try await reopened.importDataFromJSON(backup)
		try await reopened.deleteMedication(med)
		#expect(reopened.medicationLabel(for: med.id) == nil)
		try await reopened.importDataFromJSON(backup, mergeExisting: true)
		#expect(reopened.medicationLabel(for: med.id) == details)
		try await reopened.clearUserData()
		#expect(!FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("medication-labels.json").path))
	}

	@Test("Interrupted add and failed edit restore text and medication together", .tags(.coreDataIntegrity))
	func recovery() async throws {
		let fixture = try AtomicPersistenceTests.AtomicFixture()
		defer { fixture.cleanup() }
		let med = ANMedicationConcept(clinicalName: "Synthetic")
		let original = MedicationLabelDetails(strength: "5 mg", directions: nil)
		fixture.fault.cancelAt = .beforeCommit
		await #expect(throws: PersistenceTransactionError.recoveryRequired) {
			try await fixture.store.addMedication(med, label: original)
		}
		let reopened = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		let restored = try await reopened.prepareForAccess()
		#expect(restored.medications.isEmpty)
		#expect(restored.medicationLabels?.isEmpty == true)
		try await fixture.store.addMedication(med, label: original)
		fixture.fault.phase = .beforeCommit
		await #expect(throws: CocoaError.self) {
			try await fixture.store.updateMedication(med, label: .init(strength: nil, directions: "Changed"))
		}
		let final = try await reopened.prepareForAccess()
		#expect(final.medicationLabels?[med.id] == original)
	}

	@Test("An unreadable label cannot be silently overwritten and does not block logging")
	func unreadableFile() async throws {
		let fixture = try AtomicPersistenceTests.AtomicFixture()
		defer { fixture.cleanup() }
		let med = ANMedicationConcept(clinicalName: "Synthetic", quantity: 10, prescribedUnit: .tablet)
		try await fixture.store.addMedication(med)
		let url = fixture.directory.appendingPathComponent("medication-labels.json")
		try Data("invalid".utf8).write(to: url)
		let dose = ANEventConcept(eventType: .doseTaken, medication: med, dose: ANDoseConcept(amount: 1, unit: .tablet), date: .now)
		try await fixture.store.recordDose(dose)
		#expect(fixture.store.medications.first?.quantity == 9)
		await #expect(throws: PersistenceTransactionError.storageUnavailable) {
			try await fixture.store.updateMedication(med, label: .init(strength: "5 mg", directions: nil))
		}
		#expect(try Data(contentsOf: url) == Data("invalid".utf8))
	}
}
