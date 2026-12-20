import ANModelKit
@testable import AsNeeded
import Testing
import UIKit

@MainActor
struct MedicationAppearanceSuggestionTests {
	@Test("Each round uses every symbol and palette color before repeating")
	func balancedRotation() throws {
		let session = MedicationEditViewModel.Session()
		var medications: [ANMedicationConcept] = []
		let palette = Set(MedicationColors.colors.map(\.hex))
		var symbols = Set<String>()
		var colors = Set<String>()
		for index in 0 ..< 20 {
			let draft = session.draft(for: nil, medications: medications)
			draft.clinicalName = "Example \(index)"
			let medication = draft.buildMedication()
			let symbol = try #require(medication.symbolInfo?.name)
			let hex = try #require(medication.displayColorHex)
			#expect(UIImage(systemName: symbol) != nil)
			#expect(palette.contains(hex))
			#expect(symbol != medications.last?.effectiveDisplaySymbol)
			if index.isMultiple(of: 10) { symbols.removeAll() }
			if index.isMultiple(of: palette.count) { colors.removeAll() }
			#expect(symbols.insert(symbol).inserted)
			#expect(colors.insert(hex).inserted)
			medications.append(medication)
			session.reset()
		}
		#expect(Set(medications.map(\.effectiveDisplaySymbol)).count == 10)
	}

	@Test("An archived medication's automatic pill symbol and normalized colors count as used")
	func existingDefaults() {
		let otherSymbols = [
			"pill.fill", "cross.case.fill", "heart.text.square.fill", "staroflife.fill",
			"waveform.path.ecg", "stethoscope", "leaf.fill", "star.fill",
		]
		var medications = zip(MedicationColors.colors, otherSymbols).map { color, symbol in
			ANMedicationConcept(clinicalName: "Example", displayColorHex: String(color.hex.dropFirst()).lowercased(),
				symbolInfo: ANSymbolInfo(name: symbol))
		}
		medications.insert(ANMedicationConcept(clinicalName: "Archived", isArchived: true), at: 0)
		let draft = MedicationEditViewModel(medication: nil, medications: medications)
		#expect(draft.displayColorHex == MedicationColors.colors.last?.hex)
		#expect(draft.displaySymbol == "cube.fill")
	}

	@Test("A single red favors cyan or blue, while red and cyan together favor purple")
	func complementaryHues() throws {
		let red = ANMedicationConcept(clinicalName: "First", displayColorHex: "ff0000")
		let cyan = ANMedicationConcept(clinicalName: "Second", displayColorHex: "#00FFFF")
		let single = try #require(MedicationAppearanceSuggestion(medications: [red]).colorHex)
		#expect(["#1ABC9C", "#16A085", "#3498DB"].contains(single))
		for list in [[red, cyan], [cyan, red]] {
			#expect(MedicationAppearanceSuggestion(medications: list).colorHex == "#9B59B6")
		}
	}

	@Test("Reopening the same draft preserves overrides and a cleared color")
	func retainedAppearance() {
		let session = MedicationEditViewModel.Session()
		let draft = session.draft(for: nil)
		draft.displaySymbol = "moon.fill"
		draft.displayColorHex = nil
		let saved = session.draft(for: nil, medications: [ANMedicationConcept(clinicalName: "Example")]).buildMedication()
		#expect(saved.symbolInfo?.name == "moon.fill")
		#expect(saved.displayColorHex == nil)
	}

	@Test("Editing a medication without custom appearance leaves its automatic defaults intact")
	func editingExistingMedication() {
		let original = ANMedicationConcept(clinicalName: "Existing", prescribedUnit: .drop, prescribedDoseAmount: 1)
		let edited = MedicationEditViewModel(medication: original).buildMedication()
		#expect(edited.symbolInfo == nil)
		#expect(edited.effectiveDisplaySymbol == "drop.fill")
		#expect(edited.displayColorHex == nil)
	}
}
