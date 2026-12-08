import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@MainActor
@Suite("Session-only Demo Mode")
struct DemoModeStateTests {
	@Test("Demo Mode presents every medication unit as Unit until confirmed off")
	func unitPrivacy() {
		let state = DemoModeState()
		let units = ANUnitConcept.allCases
		#expect(units.map { state.displayUnit($0) } == units)
		state.enable()
		#expect(units.allSatisfy { state.displayUnit($0) == .unit })
		state.confirmDisable(false)
		#expect(state.displayUnit(.milligram) == .unit)
		state.confirmDisable(true)
		#expect(units.map { state.displayUnit($0) } == units)
	}

	@Test("Dose preview masks the unit while retaining the draft's recorded amount and unit")
	func dosePreviewPrivacy() {
		let state = DemoModeState()
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .milligram, prescribedDoseAmount: 2)
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let draft = LogDoseView.Draft(medication: medication, at: now)
		let locale = Locale(identifier: "en_US")
		state.enable()

		let preview = draft.previewText(at: now, locale: locale, displayUnit: state.displayUnit(draft.selectedUnit))
		#expect(preview == "2 units · now")
		#expect(draft.amount == 2)
		#expect(draft.selectedUnit == .milligram)
	}

	@Test("Automatic icons do not reveal the recorded medication unit in Demo Mode")
	func defaultSymbolPrivacy() {
		let state = DemoModeState()
		let medication = ANMedicationConcept(clinicalName: "Fixture", prescribedUnit: .patch)
		#expect(state.defaultMedicationSymbol(medication.defaultSymbol) == "bandage.fill")
		state.enable()
		#expect(state.defaultMedicationSymbol(medication.defaultSymbol) == "pills.fill")
		#expect(medication.prescribedUnit == .patch)
	}

	@Test("Warnings use the same wording and notes use a fixed placeholder in Demo Mode")
	func warningAndNotePrivacy() {
		let state = DemoModeState()
		let warnings = ["Logged too close together", "Exceeded a saved amount", "Possible duplicate"]
		let notes = ["Rash", "Woke at 2 AM with a persistent headache"]
		#expect(warnings.map(state.warningText) == warnings)
		#expect(notes.map(state.noteText) == notes.map(Optional.some))

		state.enable()
		#expect(warnings.allSatisfy { state.warningText($0) == state.warningTitle })
		#expect(notes.allSatisfy { state.noteText($0) == state.noteHiddenText })
		#expect(state.noteText(nil) == nil)
		#expect(state.noteText(" ") == nil)
		#expect(state.displayUnit(.patch).localizedAmount(for: 1, locale: Locale(identifier: "en_US")) == "1 unit")
		#expect(state.displayUnit(.milligram).localizedAmount(for: 0.5, locale: Locale(identifier: "en_US")) == "0.5 units")

		state.confirmDisable(true)
		#expect(warnings.map(state.warningText) == warnings)
		#expect(notes.map(state.noteText) == notes.map(Optional.some))
	}

	@Test("Names remain unchanged until enabled, and a new session always starts off")
	func sessionLifetime() {
		let state = DemoModeState()
		#expect(!state.isEnabled)
		#expect(state.name("Synthetic clinical") == "Synthetic clinical")
		state.enable()
		#expect(state.name("Synthetic clinical") == "Hidden medication")
		#expect(state.name("").isEmpty)
		#expect(!DemoModeState().isEnabled)
	}

	@Test("Declining exit keeps names hidden; only confirmation reveals them")
	func explicitExit() {
		let state = DemoModeState()
		state.enable()
		state.confirmDisable(false)
		#expect(state.isEnabled)
		state.confirmDisable(true)
		#expect(!state.isEnabled)
		#expect(state.name("Synthetic") == "Synthetic")
	}
}
