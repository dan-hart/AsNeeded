import ANModelKit
import Boutique
import CoreFoundation
import Darwin
import Foundation
import OSLog

// Deterministic I/O boundaries allow regressions to exercise real SQLite writes.
enum PersistenceTransactionPhase: Hashable {
	case beforeLock
	case afterLock
	case beforeJournal
	case afterMedications
	case afterEvent(Int)
	case beforeCommit
	case beforeRollback
}

/// Reference text only. Never used as a dose, unit, limit or schedule.
public struct MedicationLabelDetails: Codable, Equatable, Sendable {
	let strength: String?
	let directions: String?

	var isValid: Bool {
		[strength, directions].compactMap { $0 }.allSatisfy {
			!$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 4096
		}
	}
}

struct MedicationPersistenceSnapshot: Codable, Sendable {
	var medications: [ANMedicationConcept]
	var events: [ANEventConcept]
	var stockExcludedEventIDs: Set<UUID> = []
	// nil means the optional file could not be read. Keep dose logging available.
	var medicationLabels: [UUID: MedicationLabelDetails]? = [:]

	mutating func setLabel(_ label: MedicationLabelDetails?, for id: UUID) throws {
		guard let label else { return }
		guard label.isValid, medicationLabels != nil else { throw PersistenceTransactionError.storageUnavailable }
		medicationLabels?[id] = label
	}

	mutating func replaceMedication(_ medication: ANMedicationConcept, at index: Int) {
		let previous = medications[index]
		if (previous.prescribedUnit ?? .unit) != (medication.prescribedUnit ?? .unit) ||
			(previous.quantity == nil) != (medication.quantity == nil) {
			// Stock in the new tracking configuration starts with the supplied quantity.
			let olderDoses = events.lazy.filter { $0.medication?.id == medication.id && $0.eventType == .doseTaken }
			stockExcludedEventIDs.formUnion(olderDoses.map(\.id))
		}
		if previous.clinicalName != medication.clinicalName { medicationLabels?[medication.id] = nil }
		medications[index] = medication
	}

	mutating func recordDose(_ supplied: ANEventConcept) throws {
		guard supplied.eventType == .doseTaken, let dose = supplied.dose,
			dose.amount.isFinite, dose.amount > 0, let medicationID = supplied.medication?.id,
			let index = medications.firstIndex(where: { $0.id == medicationID }) else {
			throw PersistenceTransactionError.invalidDose
		}
		// Retrying the same saved event is a no-op, never another stock deduction.
		if let existing = events.first(where: { $0.id == supplied.id }) {
			guard existing.medication?.id == medicationID, existing.dose == dose, existing.eventType == .doseTaken else { throw PersistenceTransactionError.invalidDose }
			return
		}
		let medication = medications[index]
		var event = supplied
		// Check the latest committed schedule while holding the same lock as the stock deduction.
		if let slotID = supplied.scheduledSlotID {
			guard !medication.isArchived, let plan = medication.dailySchedule,
				plan == supplied.medication?.dailySchedule,
				let slot = plan.slots.first(where: { $0.id == slotID }),
				!hasScheduledDose(on: supplied.date, medicationID: medicationID, slotID: slotID) else {
				throw PersistenceTransactionError.invalidDose
			}
			event.scheduledDoseAmount = NSDecimalNumber(decimal: slot.amount).doubleValue
			event.scheduledDoseUnit = plan.unit
		}
		if let suppliedMapping = supplied.friendlyDoseConversion {
			guard suppliedMapping == medication.friendlyDoseConversion,
				FriendlyDoseConversionService.storageUnit(for: suppliedMapping, prescribedUnit: medication.prescribedUnit,
					tracksUnspecifiedStock: medication.quantity != nil || medication.initialQuantity != nil) == dose.unit else {
				throw PersistenceTransactionError.conversionChanged
			}
		} else if let mapping = medication.friendlyDoseConversion,
			FriendlyDoseConversionService.supports(dose.unit, using: mapping) {
			event.friendlyDoseConversion = mapping
		}
		event.medication = medication
		if let quantity = medications[index].quantity {
			medications[index].quantity = quantity - stockAmount(dose, medication: medications[index])
		}
		events.append(event)
	}

	private func hasScheduledDose(on date: Date, medicationID: UUID, slotID: UUID, excluding id: UUID? = nil) -> Bool {
		let calendar = Calendar.current
		return events.contains {
			$0.id != id && $0.scheduledSlotID == slotID && $0.medication?.id == medicationID &&
				$0.eventType == .doseTaken && calendar.isDate($0.date, inSameDayAs: date)
		}
	}

	mutating func deleteEvents(ids: Set<UUID>) {
		for event in events where ids.contains(event.id) {
			if event.eventType == .doseTaken, let dose = event.dose,
				let index = medications.firstIndex(where: { $0.id == event.medication?.id }),
				let quantity = medications[index].quantity,
				canAdjustStock(for: event, medication: medications[index]) {
				medications[index].quantity = quantity + stockAmount(dose, medication: medications[index])
			}
		}
		events.removeAll { ids.contains($0.id) }
	}

	mutating func updateEvent(_ updated: ANEventConcept) throws {
		try editEvent(id: updated.id) { $0 = updated }
	}

	mutating func editEvent(id: UUID, _ edit: (inout ANEventConcept) throws -> Void) throws {
		guard let index = events.firstIndex(where: { $0.id == id }) else { throw PersistenceTransactionError.recordUnavailable }
		let original = events[index]
		var updated = original
		try edit(&updated)
		guard updated.id == original.id, updated.medication?.id == original.medication?.id else {
			throw PersistenceTransactionError.invalidDose
		}
		if let slotID = original.scheduledSlotID, let medicationID = original.medication?.id {
			guard updated.scheduledSlotID == slotID, updated.scheduledDoseAmount == original.scheduledDoseAmount,
				updated.scheduledDoseUnit == original.scheduledDoseUnit,
				!hasScheduledDose(on: updated.date, medicationID: medicationID, slotID: slotID, excluding: id) else {
				throw PersistenceTransactionError.invalidDose
			}
		}
		if let dose = updated.dose, dose != original.dose, !dose.amount.isFinite || dose.amount <= 0 {
			throw PersistenceTransactionError.invalidDose
		}
		if let medicationIndex = medications.firstIndex(where: { $0.id == original.medication?.id }),
			let quantity = medications[medicationIndex].quantity,
			canAdjustStock(for: original, medication: medications[medicationIndex]) {
			let medication = medications[medicationIndex]
			let oldAmount = original.eventType == .doseTaken ? original.dose.map { stockAmount($0, medication: medication) } ?? 0 : 0
			let newAmount = updated.eventType == .doseTaken ? updated.dose.map { stockAmount($0, medication: medication) } ?? 0 : 0
			let change = oldAmount - newAmount
			if change != 0 {
				let adjustedQuantity = quantity + change
				guard adjustedQuantity.isFinite else { throw PersistenceTransactionError.invalidDose }
				medications[medicationIndex].quantity = adjustedQuantity
			}
		}
		events[index] = updated
	}

	private func canAdjustStock(for event: ANEventConcept, medication: ANMedicationConcept) -> Bool {
		guard !stockExcludedEventIDs.contains(event.id), let historical = event.medication,
			historical.quantity != nil else { return false }
		// Legacy records retain their original tracked unit when it is known.
		return (historical.prescribedUnit ?? .unit) == (medication.prescribedUnit ?? .unit)
	}

	private func stockAmount(_ dose: ANDoseConcept, medication: ANMedicationConcept) -> Double {
		// The quantity is in the medication's unit; never subtract milligrams from tablets.
		guard dose.amount.isFinite, dose.amount > 0, dose.unit == (medication.prescribedUnit ?? .unit) else { return 0 }
		return dose.amount
	}
}

enum PersistenceTransactionError: LocalizedError {
	case storageUnavailable
	case busy
	case recoveryRequired
	case invalidDose
	case conversionChanged
	case recordUnavailable

	var errorDescription: String? {
		switch self {
		case .storageUnavailable: String(localized: "Medication storage is unavailable. Please try again.")
		case .busy: String(localized: "Another save is finishing. Please try again.")
		case .recoveryRequired: String(localized: "Open AsNeeded to finish recovering the previous save before making more changes.")
		case .invalidDose: String(localized: "Check the medication, dose amount, and unit, then try again.")
		case .conversionChanged: String(localized: "The dose conversion changed. Review the amount before saving.")
		case .recordUnavailable: String(localized: "This record is no longer available. Review your history.")
		}
	}
}

@MainActor
struct PersistencePreferenceDomain {
	let defaults: UserDefaults
	let keys: Set<String>
	let persistentDomainName: String

	var isAppGroup: Bool { persistentDomainName == SharedPlatformContracts.Storage.appGroupIdentifier }

	func persistedValues(for keys: [String]) -> [String: Any] {
		if isAppGroup {
			// Query only the app group's writable user scope. A broad suite lookup
			// also consults scopes that iOS rejects for third-party containers.
			return CFPreferencesCopyMultiple(keys as CFArray, persistentDomainName as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] ?? [:]
		}
		let values = defaults.persistentDomain(forName: persistentDomainName) ?? [:]
		return values.filter { keys.contains($0.key) }
	}

	func synchronize() -> Bool {
		if isAppGroup {
			return CFPreferencesSynchronize(persistentDomainName as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
		}
		return defaults.synchronize()
	}
}

/// A bounded execution assertion supplied by the containing app. Extensions
/// use the same transaction code without calling application-only UIKit APIs.
@MainActor
final class PersistenceActivity {
	typealias Begin = @MainActor (@escaping @MainActor () -> Void) throws -> (@MainActor () -> Void)

	@TaskLocal private static var current: PersistenceActivity?
	private var end: (@MainActor () -> Void)?
	private var expired = false

	private func expire() {
		expired = true
		finish()
	}

	static func run<Value>(begin: Begin?, _ operation: () async throws -> Value) async throws -> Value {
		try checkCancellation()
		guard current?.end == nil, let begin else { return try await operation() }
		let activity = PersistenceActivity()
		activity.end = try begin { [weak activity] in
			activity?.expire()
		}
		defer { activity.finish() }
		return try await $current.withValue(activity) {
			try checkCancellation()
			return try await operation()
		}
	}

	static func checkCancellation() throws {
		try Task.checkCancellation()
		if current?.expired == true { throw CancellationError() }
	}

	private func finish() {
		let end = self.end
		self.end = nil
		end?()
	}
}

/// Recovery metadata only. Primary database paths and schemas do not change.
@MainActor
final class MedicationPersistenceTransactions {
	static let journalName = "pending-data-transaction.json"
	private static let logger = Logger(subsystem: "com.codedbydan.AsNeeded", category: "Persistence")

	private enum PreferenceSyncPhase: String {
		case preflight
		case commit
		case replay
		case replayRetry
	}

	private let directory: URL
	private let medicationsStore: Store<ANMedicationConcept>
	private let eventsStore: Store<ANEventConcept>
	private let preferences: [String: PersistencePreferenceDomain]
	private let beginActivity: PersistenceActivity.Begin?
	private let fault: (PersistenceTransactionPhase) throws -> Void
	private let didStabilize: (MedicationPersistenceSnapshot) -> Void
	private var preferenceDomainsNeedingSync: Set<String> = []
	// Hide partially published Boutique changes from app-owned computed views.
	private(set) var visibleSnapshot: MedicationPersistenceSnapshot?

	init(directory: URL, medicationsStore: Store<ANMedicationConcept>, eventsStore: Store<ANEventConcept>, preferences: [String: PersistencePreferenceDomain] = [:], beginActivity: PersistenceActivity.Begin? = nil, fault: @escaping (PersistenceTransactionPhase) throws -> Void = { _ in }, didStabilize: @escaping (MedicationPersistenceSnapshot) -> Void = { _ in }) {
		self.directory = directory
		self.medicationsStore = medicationsStore
		self.eventsStore = eventsStore
		self.preferences = preferences
		self.beginActivity = beginActivity
		self.fault = fault
		self.didStabilize = didStabilize
	}

	/// Reads a consistent snapshot while holding the same lock as writers.
	func read() async throws -> MedicationPersistenceSnapshot {
		try await withLock {
			if let journal = try loadJournal(), !canRestorePreferences(journal) {
				// Do not combine old records with shared preferences changed by an
				// interrupted import. Only the owning app can recover those domains.
				throw PersistenceTransactionError.recoveryRequired
			}
			try await recoverUnlocked()
			let snapshot = try await loadFresh()
			visibleSnapshot = snapshot
			try await apply(snapshot, source: .freshRead)
			publishStable(snapshot)
			return snapshot
		}
	}

	@discardableResult
	func perform(preferenceKeys: [String: Set<String>] = [:], change: (inout MedicationPersistenceSnapshot) throws -> Void, applyPreferences: (MedicationPersistenceSnapshot) -> Void = { _ in }) async throws -> Bool {
		try await perform(changeWithPreferenceKeys: { snapshot in
			try change(&snapshot)
			return preferenceKeys
		}, applyPreferences: applyPreferences)
	}

	@discardableResult
	func perform(changeWithPreferenceKeys: (inout MedicationPersistenceSnapshot) throws -> [String: Set<String>], applyPreferences: (MedicationPersistenceSnapshot) -> Void) async throws -> Bool {
		try await withLock {
			try await recoverUnlocked()
			let before = try await loadFresh()
			visibleSnapshot = before
			// Reconcile caches with external-process writes before calculating a mutation.
			try await apply(before, source: .freshRead)
			var after = before
			var preferenceKeys: [String: Set<String>]
			do {
				preferenceKeys = try changeWithPreferenceKeys(&after)
			} catch {
				// The rejected draft never reached storage. Publish the reconciled records
				// so observers can show any external changes that caused the conflict.
				publishStable(before)
				throw error
			}
			if before.medicationLabels == nil {
				// Never lose unreadable labels through a delete, rename or replacement.
				let names = Dictionary(before.medications.map { ($0.id, $0.clinicalName) }, uniquingKeysWith: { first, _ in first })
				guard after.medicationLabels == nil,
					names == Dictionary(after.medications.map { ($0.id, $0.clinicalName) }, uniquingKeysWith: { first, _ in first })
				else { throw PersistenceTransactionError.storageUnavailable }
			} else if let labels = after.medicationLabels, !labels.isEmpty {
				let ids = Set(after.medications.map(\.id))
				after.medicationLabels = labels.filter { ids.contains($0.key) }
			}
			if !after.stockExcludedEventIDs.isEmpty {
				after.stockExcludedEventIDs.formIntersection(after.events.lazy.filter { $0.eventType == .doseTaken }.map(\.id))
			}
			let stockKey = SharedPlatformContracts.Preferences.stockExcludedEventIDs
			let stockExclusionsChanged = before.stockExcludedEventIDs != after.stockExcludedEventIDs
			if stockExclusionsChanged { preferenceKeys["application", default: []].insert(stockKey) }
			if let keys = preferenceKeys["shared"], !keys.isEmpty, let domain = preferences["shared"], domain.isAppGroup,
				!synchronize(domain, named: "shared", during: .preflight) {
				visibleSnapshot = nil
				throw PersistenceTransactionError.storageUnavailable
			}
			let journal = try await makeJournal(before: before, after: after, preferenceKeys: preferenceKeys)
			if journal.medicationIDs.isEmpty && journal.eventIDs.isEmpty && journal.preferences.isEmpty && journal.previousLabels == nil {
				publishStable(before)
				return false
			}
			try fault(.beforeJournal)
			try PersistenceActivity.checkCancellation()
			try saveJournal(journal)
			do {
				try await apply(after, source: .commit(journal))
				if journal.previousLabels != nil, let labels = after.medicationLabels { try saveLabels(labels) }
				preferenceDomainsNeedingSync.formUnion(journal.preferences.map(\.domain))
				applyPreferences(after)
				if stockExclusionsChanged, let domain = preferences["application"] {
					if after.stockExcludedEventIDs.isEmpty {
						domain.defaults.removeObject(forKey: stockKey)
					} else {
						domain.defaults.set(after.stockExcludedEventIDs.map(\.uuidString).sorted(), forKey: stockKey)
					}
				}
				for undo in journal.preferences {
					guard let domain = preferences[undo.domain] else { throw PersistenceTransactionError.recoveryRequired }
					let current = domain.persistedValues(for: undo.keys)
					if !NSDictionary(dictionary: current).isEqual(to: try undo.decodedValues()), !synchronize(domain, named: undo.domain, during: .commit) {
						throw PersistenceTransactionError.storageUnavailable
					}
					preferenceDomainsNeedingSync.remove(undo.domain)
				}
				try fault(.beforeCommit)
				try PersistenceActivity.checkCancellation()
				try FileManager.default.removeItem(at: journalURL)
				flushDirectoryAfterCommit()
				publishStable(after)
				return true
			} catch is CancellationError {
				// Cancellation can mean background expiration. Leave the durable undo record
				// for the next non-cancelled reader/writer, just as after process termination.
				throw PersistenceTransactionError.recoveryRequired
			} catch {
				let originalError = error
				do {
					try fault(.beforeRollback)
					try await recoverUnlocked()
					visibleSnapshot = nil
				} catch {
					throw PersistenceTransactionError.recoveryRequired
				}
				throw originalError
			}
		}
	}

	// Used for the existing idempotent legacy migration, which retains its sources.
	func withRecoveredStorage(_ operation: () async throws -> Void) async throws {
		try await withLock {
			try await recoverUnlocked()
			try await operation()
			try PersistenceActivity.checkCancellation()
			let snapshot = try await loadFresh()
			visibleSnapshot = snapshot
			try await apply(snapshot, source: .freshRead)
			publishStable(snapshot)
		}
	}

	private func publishStable(_ snapshot: MedicationPersistenceSnapshot) {
		visibleSnapshot = nil
		didStabilize(snapshot)
	}

	private struct PreferenceUndo: Codable {
		let domain: String
		let keys: [String]
		let values: Data

		func decodedValues() throws -> [String: Any] {
			guard let decoded = try PropertyListSerialization.propertyList(from: values, format: nil) as? [String: Any],
				Set(decoded.keys).isSubset(of: Set(keys)) else { throw PersistenceTransactionError.recoveryRequired }
			return decoded
		}
	}

	private struct UndoJournal: Codable {
		let version: Int
		let medicationIDs: Set<UUID>
		let eventIDs: Set<UUID>
		let medications: [ANMedicationConcept]
		let events: [ANEventConcept]
		let medicationOrder: [UUID]
		let eventOrder: [UUID]
		let preferences: [PreferenceUndo]
		let previousLabels: [UUID: MedicationLabelDetails]?
	}

	private var journalURL: URL { directory.appendingPathComponent(Self.journalName) }

	private func makeJournal(before: MedicationPersistenceSnapshot, after: MedicationPersistenceSnapshot, preferenceKeys: [String: Set<String>]) async throws -> UndoJournal {
		let medicationIDs = try await Self.changedIDs(before.medications, after.medications)
		let eventIDs = try await Self.changedIDs(before.events, after.events)
		let preferenceUndo = try preferenceKeys.keys.sorted().map { name -> PreferenceUndo in
			guard let domain = preferences[name], let keys = preferenceKeys[name], keys.isSubset(of: domain.keys) else { throw PersistenceTransactionError.recoveryRequired }
			// Registered fallbacks are not persisted preferences. Preserve absence exactly.
			let sortedKeys = keys.sorted()
			let values = domain.persistedValues(for: sortedKeys)
			return PreferenceUndo(domain: name, keys: sortedKeys, values: try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0))
		}
		return UndoJournal(version: 1, medicationIDs: medicationIDs, eventIDs: eventIDs, medications: before.medications.filter { medicationIDs.contains($0.id) }, events: before.events.filter { eventIDs.contains($0.id) }, medicationOrder: before.medications.map(\.id), eventOrder: before.events.map(\.id), preferences: preferenceUndo,
			previousLabels: before.medicationLabels == after.medicationLabels ? nil : before.medicationLabels)
	}

	// Compare immutable values off the main actor. The caller retains the transaction
	// lock while awaiting this work. Keep byte-level comparisons for persisted strings.
	@concurrent
	private static func changedIDs<T: Codable & Identifiable & Sendable>(_ before: [T], _ after: [T]) async throws -> Set<UUID> where T.ID == UUID {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		var previous: [UUID: Data] = [:]
		for item in before { previous[item.id] = try encoder.encode(item) }
		var ids = Set(previous.keys).subtracting(after.map(\.id))
		for item in after where previous[item.id] != (try encoder.encode(item)) { ids.insert(item.id) }
		return ids
	}

	private func loadJournal() throws -> UndoJournal? {
		guard FileManager.default.fileExists(atPath: journalURL.path) else { return nil }
		do {
			let journal = try JSONDecoder().decode(UndoJournal.self, from: Data(contentsOf: journalURL))
			guard journal.version == 1,
				Set(journal.medications.map(\.id)).isSubset(of: journal.medicationIDs),
				Set(journal.events.map(\.id)).isSubset(of: journal.eventIDs),
				Set(journal.medications.map(\.id)).count == journal.medications.count,
				Set(journal.events.map(\.id)).count == journal.events.count,
				Set(journal.medicationOrder).count == journal.medicationOrder.count,
				Set(journal.eventOrder).count == journal.eventOrder.count,
				Set(journal.medications.map(\.id)) == journal.medicationIDs.intersection(journal.medicationOrder),
				Set(journal.events.map(\.id)) == journal.eventIDs.intersection(journal.eventOrder),
				Set(journal.preferences.map(\.domain)).count == journal.preferences.count else { throw PersistenceTransactionError.recoveryRequired }
			for undo in journal.preferences {
				guard ["application", "shared"].contains(undo.domain), Set(undo.keys).count == undo.keys.count else { throw PersistenceTransactionError.recoveryRequired }
				_ = try undo.decodedValues()
			}
			return journal
		} catch { throw PersistenceTransactionError.recoveryRequired }
	}

	private func saveJournal(_ journal: UndoJournal) throws {
		try JSONEncoder().encode(journal).write(to: journalURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
		let descriptor = open(journalURL.path, O_RDONLY)
		guard descriptor >= 0 else { throw PersistenceTransactionError.storageUnavailable }
		defer { close(descriptor) }
		guard fsync(descriptor) == 0 else { throw PersistenceTransactionError.storageUnavailable }
		let parent = open(directory.path, O_RDONLY)
		guard parent >= 0 else { throw PersistenceTransactionError.storageUnavailable }
		defer { close(parent) }
		guard fsync(parent) == 0 else { throw PersistenceTransactionError.storageUnavailable }
	}

	private func flushDirectoryAfterCommit() {
		let descriptor = open(directory.path, O_RDONLY)
		if descriptor >= 0 { _ = fsync(descriptor); close(descriptor) }
		// Process-interruption recovery is covered. Do not promise device power-loss
		// durability beyond the underlying filesystem and SQLite configuration.
	}

	private func canRestorePreferences(_ journal: UndoJournal) -> Bool {
		journal.preferences.allSatisfy { undo in
			guard let domain = preferences[undo.domain] else { return false }
			return Set(undo.keys).isSubset(of: domain.keys)
		}
	}

	private func recoverUnlocked() async throws {
		try PersistenceActivity.checkCancellation()
		guard let journal = try loadJournal() else { return }
		guard canRestorePreferences(journal) else { throw PersistenceTransactionError.recoveryRequired }
		// Validate every preference payload before changing any records.
		let restoredPreferences = try journal.preferences.map { ($0, try $0.decodedValues()) }
		var before = restore(journal, onto: try await loadFresh())
		visibleSnapshot = before
		try await apply(before, source: .recovery)
		if let previous = journal.previousLabels { try saveLabels(previous) }
		for (undo, values) in restoredPreferences {
			guard let domain = preferences[undo.domain] else { throw PersistenceTransactionError.recoveryRequired }
			let currentValues = domain.persistedValues(for: undo.keys)
			if !NSDictionary(dictionary: currentValues).isEqual(to: values) {
				preferenceDomainsNeedingSync.insert(undo.domain)
				for key in undo.keys {
					if let value = values[key] { domain.defaults.set(value, forKey: key) }
					else { domain.defaults.removeObject(forKey: key) }
				}
			}
			// A failed synchronization can leave the process cache looking restored.
			// Require confirmation for writes made in this process before dropping the journal.
			guard preferenceDomainsNeedingSync.contains(undo.domain) else { continue }
			if !synchronize(domain, named: undo.domain, during: .replay) {
				// Keep the journal and write lock while giving the preferences service one retry.
				try await Task.sleep(for: .milliseconds(250))
				try PersistenceActivity.checkCancellation()
				guard synchronize(domain, named: undo.domain, during: .replayRetry) else {
					throw PersistenceTransactionError.storageUnavailable
				}
			}
			preferenceDomainsNeedingSync.remove(undo.domain)
		}
		try PersistenceActivity.checkCancellation()
		before.stockExcludedEventIDs = try loadStockExcludedEventIDs()
		try FileManager.default.removeItem(at: journalURL)
		flushDirectoryAfterCommit()
		publishStable(before)
	}

	private func synchronize(_ domain: PersistencePreferenceDomain, named name: String, during phase: PreferenceSyncPhase) -> Bool {
		guard domain.synchronize() else {
			// The phase and logical domain are fixed labels. Keys and values can contain private data.
			Self.logger.error("Preference synchronization failed during \(phase.rawValue, privacy: .public) in \(name, privacy: .public) domain")
			return false
		}
		return true
	}

	private func restore(_ journal: UndoJournal, onto current: MedicationPersistenceSnapshot) -> MedicationPersistenceSnapshot {
		var medications = current.medications.filter { !journal.medicationIDs.contains($0.id) } + journal.medications
		var events = current.events.filter { !journal.eventIDs.contains($0.id) } + journal.events
		let medicationOrder = Dictionary(uniqueKeysWithValues: journal.medicationOrder.enumerated().map { ($0.element, $0.offset) })
		let eventOrder = Dictionary(uniqueKeysWithValues: journal.eventOrder.enumerated().map { ($0.element, $0.offset) })
		medications.sort { (medicationOrder[$0.id] ?? Int.max) < (medicationOrder[$1.id] ?? Int.max) }
		events.sort { (eventOrder[$0.id] ?? Int.max) < (eventOrder[$1.id] ?? Int.max) }
		return MedicationPersistenceSnapshot(medications: medications, events: events,
			medicationLabels: journal.previousLabels ?? current.medicationLabels)
	}

	private func loadFresh() async throws -> MedicationPersistenceSnapshot {
		try PersistenceActivity.checkCancellation()
		guard let medicationStorage = SQLiteStorageEngine(directory: FileManager.Directory(url: directory), databaseFilename: SharedPlatformContracts.Storage.medicationsDBName),
			let eventStorage = SQLiteStorageEngine(directory: FileManager.Directory(url: directory), databaseFilename: SharedPlatformContracts.Storage.eventsDBName) else { throw PersistenceTransactionError.storageUnavailable }
		let medications: [ANMedicationConcept] = try await Self.readItems(from: medicationStorage)
		try PersistenceActivity.checkCancellation()
		let events: [ANEventConcept] = try await Self.readItems(from: eventStorage)
		try PersistenceActivity.checkCancellation()
		return MedicationPersistenceSnapshot(medications: medications, events: events,
			stockExcludedEventIDs: try loadStockExcludedEventIDs(), medicationLabels: try? loadLabels())
	}

	private var labelsURL: URL { directory.appendingPathComponent("medication-labels.json") }

	private func loadLabels() throws -> [UUID: MedicationLabelDetails] {
		guard FileManager.default.fileExists(atPath: labelsURL.path) else { return [:] }
		let labels = try JSONDecoder().decode([UUID: MedicationLabelDetails].self, from: Data(contentsOf: labelsURL))
		guard labels.values.allSatisfy(\.isValid) else { throw PersistenceTransactionError.storageUnavailable }
		return labels
	}

	private func saveLabels(_ labels: [UUID: MedicationLabelDetails]) throws {
		if labels.isEmpty {
			if FileManager.default.fileExists(atPath: labelsURL.path) { try FileManager.default.removeItem(at: labelsURL) }
			return
		}
		try JSONEncoder().encode(labels).write(to: labelsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
	}

	// Match Boutique's loadStoreTask (engine order and default JSON decoder) without
	// constructing a temporary main-actor Store. A malformed record fails the whole read.
	@concurrent
	private static func readItems<Item: Decodable & Sendable>(from storage: SQLiteStorageEngine) async throws -> [Item] {
		let records = await storage.readAllData()
		let decoder = JSONDecoder()
		return try records.map { try decoder.decode(Item.self, from: $0) }
	}

	private func loadStockExcludedEventIDs() throws -> Set<UUID> {
		let key = SharedPlatformContracts.Preferences.stockExcludedEventIDs
		guard let stored = preferences["application"]?.defaults.object(forKey: key) else { return [] }
		guard let strings = stored as? [String] else { throw PersistenceTransactionError.recoveryRequired }
		let ids = strings.compactMap(UUID.init(uuidString:))
		guard ids.count == strings.count else { throw PersistenceTransactionError.recoveryRequired }
		return Set(ids)
	}

	private enum SnapshotSource {
		case freshRead
		case commit(UndoJournal)
		case recovery
	}

	private func knownItems<Item: Identifiable>(_ cached: [Item], disk: [Item]?) -> [Item] {
		guard let disk else { return cached }
		let byID = Dictionary((cached + disk).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
		return Array(byID.values)
	}

	private func apply(_ snapshot: MedicationPersistenceSnapshot, source: SnapshotSource) async throws {
		try PersistenceActivity.checkCancellation()
		try await medicationsStore.itemsHaveLoaded()
		try PersistenceActivity.checkCancellation()
		try await eventsStore.itemsHaveLoaded()
		let disk: MedicationPersistenceSnapshot?
		let changes: UndoJournal?
		switch source {
		case .freshRead:
			// Just loaded under the same lock. Only the local cache can differ.
			disk = nil
			changes = nil
		case let .commit(journal):
			// The cache was reconciled to the locked preimage before the draft was
			// created. The durable journal already contains its exact changed IDs.
			disk = nil
			changes = journal
		case .recovery:
			// A partially written database can differ from both the cache and target.
			disk = try await loadFresh()
			changes = nil
		}
		try PersistenceActivity.checkCancellation()
		let medicationIDs = Set(snapshot.medications.map(\.id))
		let knownMedications = changes?.medications ?? knownItems(medicationsStore.items, disk: disk?.medications)
		for item in knownMedications where !medicationIDs.contains(item.id) {
			try PersistenceActivity.checkCancellation()
			try await medicationsStore.remove(item)
		}
		var changedMedications: Set<UUID>
		if let changes {
			changedMedications = changes.medicationIDs
		} else {
			changedMedications = try await Self.changedIDs(medicationsStore.items, snapshot.medications)
			if let disk { changedMedications.formUnion(try await Self.changedIDs(disk.medications, snapshot.medications)) }
		}
		for item in snapshot.medications where changedMedications.contains(item.id) {
			try PersistenceActivity.checkCancellation()
			try await medicationsStore.insert(item)
		}
		if changes != nil { try fault(.afterMedications) }
		let eventIDs = Set(snapshot.events.map(\.id))
		let knownEvents = changes?.events ?? knownItems(eventsStore.items, disk: disk?.events)
		for item in knownEvents where !eventIDs.contains(item.id) {
			try PersistenceActivity.checkCancellation()
			try await eventsStore.remove(item)
		}
		var changedEvents: Set<UUID>
		if let changes {
			changedEvents = changes.eventIDs
		} else {
			changedEvents = try await Self.changedIDs(eventsStore.items, snapshot.events)
			if let disk { changedEvents.formUnion(try await Self.changedIDs(disk.events, snapshot.events)) }
		}
		for (index, item) in snapshot.events.enumerated() where changedEvents.contains(item.id) {
			try PersistenceActivity.checkCancellation()
			try await eventsStore.insert(item)
			if changes != nil { try fault(.afterEvent(index)) }
		}
		try PersistenceActivity.checkCancellation()
	}

	private func withLock<Value>(_ operation: () async throws -> Value) async throws -> Value {
		try await PersistenceActivity.run(begin: beginActivity) {
			let lock = try await acquireLock()
			defer { lock.release() }
			return try await operation()
		}
	}

	private final class Lock {
		let descriptor: Int32
		init(_ descriptor: Int32) { self.descriptor = descriptor }
		func release() { _ = flock(descriptor, LOCK_UN); close(descriptor) }
	}

	private func acquireLock() async throws -> Lock {
		try fault(.beforeLock)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		// Each invocation opens its own descriptor, including reentrant tasks in
		// the same process. Never reuse one descriptor across asynchronous operations.
		let descriptor = open(directory.appendingPathComponent(".persistence.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
		guard descriptor >= 0 else { throw PersistenceTransactionError.storageUnavailable }
		for _ in 0..<500 {
			do { try PersistenceActivity.checkCancellation() } catch { close(descriptor); throw error }
			if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
				do { try fault(.afterLock); return Lock(descriptor) }
				catch { _ = flock(descriptor, LOCK_UN); close(descriptor); throw error }
			}
			guard errno == EWOULDBLOCK || errno == EAGAIN else { close(descriptor); throw PersistenceTransactionError.storageUnavailable }
			do { try await Task.sleep(for: .milliseconds(10)) } catch { close(descriptor); throw error }
		}
		close(descriptor)
		throw PersistenceTransactionError.busy
	}
}
