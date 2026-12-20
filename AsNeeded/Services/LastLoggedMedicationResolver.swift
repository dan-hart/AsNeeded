import ANModelKit
import Foundation

/// Recording recency uses committed event identities; dates are only an upgrade
/// or unavailable-target fallback because a newly recorded dose can be backdated.
enum LastLoggedMedicationResolver {
	static func resolve(
		medications: [ANMedicationConcept],
		events: [ANEventConcept],
		lastLoggedEventIDs: [UUID]
	) -> ANMedicationConcept? {
		func currentMedication(for event: ANEventConcept) -> ANMedicationConcept? {
			guard event.eventType == .doseTaken, let medicationID = event.medication?.id else { return nil }
			return medications.first { $0.id == medicationID && !$0.isArchived }
		}
		// The usual case needs only the first saved ID. If it is stale, index
		// positions once so a long list of stale IDs never causes repeated scans.
		if let firstID = lastLoggedEventIDs.first,
			let event = events.first(where: { $0.id == firstID }),
			let medication = currentMedication(for: event) {
			return medication
		}
		if lastLoggedEventIDs.count > 1 {
			let positions = Dictionary(events.indices.lazy.map { (events[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
			for id in lastLoggedEventIDs.dropFirst() {
				if let index = positions[id], let medication = currentMedication(for: events[index]) {
					return medication
				}
			}
		}

		// Undo, deletion and archiving can invalidate the saved pointer. Find
		// the latest available dose without sorting or copying the full history.
		var latest: (date: Date, id: UUID, medication: ANMedicationConcept)?
		for event in events {
			if let latest {
				if event.date < latest.date { continue }
				if event.date == latest.date, event.id.uuidString >= latest.id.uuidString { continue }
			}
			if let medication = currentMedication(for: event) {
				latest = (event.date, event.id, medication)
			}
		}
		return latest?.medication
	}
}
