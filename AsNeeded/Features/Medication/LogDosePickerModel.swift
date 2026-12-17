import ANModelKit
import Foundation

/// Selection/search rules adapted from the earlier picker in commit 8fab48f.
/// Preserve the person's list order and exclude archived medications.
enum LogDosePickerModel {
	/// A native full-height sheet is the fallback when the measured list and search controls won't fit.
	static func fittingHeight(contentHeight: CGFloat, chromeHeight: CGFloat, availableHeight: CGFloat) -> CGFloat? {
		guard contentHeight.isFinite, contentHeight > 0, chromeHeight.isFinite, chromeHeight > 0,
			availableHeight.isFinite, availableHeight > 0 else { return nil }
		let height = (contentHeight + chromeHeight).rounded(.up)
		return height < availableHeight ? height : nil
	}

	/// An unavailable explicit filter must never silently switch to the last logged medication.
	static func quickLogMedication(selectedID: UUID?, useLastLogged: Bool,
		lastLoggedID: UUID?, from medications: [ANMedicationConcept]) -> ANMedicationConcept? {
		guard let id = useLastLogged ? lastLoggedID : selectedID else { return nil }
		return medications.first { $0.id == id && !$0.isArchived }
	}

	static func medication(forDeepLink id: String, from medications: [ANMedicationConcept]) -> ANMedicationConcept? {
		guard let medicationID = UUID(uuidString: id) else { return nil }
		return medications.first { $0.id == medicationID && !$0.isArchived }
	}

	static func medications(from medications: [ANMedicationConcept], matching query: String = "") -> [ANMedicationConcept] {
		let active = medications.filter { !$0.isArchived }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return active }

		return active.filter { medication in
			[medication.displayName, medication.clinicalName, medication.nickname ?? ""]
				.contains { $0.localizedCaseInsensitiveContains(trimmed) }
		}
	}
}
