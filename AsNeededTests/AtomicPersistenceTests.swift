import ANModelKit
@testable import AsNeeded
import Foundation
import Boutique
import Testing

@MainActor
struct AtomicPersistenceTests {
	@Test("Background expiration releases storage ownership and recovers a partial dose save", .tags(.coreDataIntegrity))
	func expirationRecoversPartialDoseSave() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Synthetic stock", quantity: 10, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: ANDoseConcept(amount: 2, unit: .tablet), date: .now)
		var expire: (@MainActor () -> Void)?
		var started = 0
		var ended = 0
		let writer = MedicationPersistenceTransactions(directory: fixture.directory,
			medicationsStore: fixture.store.medicationsStore, eventsStore: fixture.store.eventsStore,
			beginActivity: { expiration in
				started += 1
				expire = expiration
				return { ended += 1 }
			}, fault: { phase in
				if phase == .beforeLock { #expect(started == 1 && ended == 0) }
				if phase == .afterMedications { expire?() }
			})

		await #expect(throws: PersistenceTransactionError.recoveryRequired) {
			try await writer.perform { try $0.recordDose(event) }
		}
		#expect(ended == 1)
		let journal = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		#expect(FileManager.default.fileExists(atPath: journal.path))

		let reopened = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		let recovered = try await reopened.prepareForAccess()
		#expect(recovered.medications.first?.quantity == 10)
		#expect(recovered.events.isEmpty)
		#expect(!FileManager.default.fileExists(atPath: journal.path))
		try await reopened.recordDose(event)
		#expect(reopened.medications.first?.quantity == 8)
		#expect(reopened.events.map(\.id) == [event.id])
	}

	@Test("A failed dose event write restores stock and permits one clean retry")
	func failedDoseSaveRestoresBothStores() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Atomic example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		let viewModel = MedicationDetailViewModel(dataStore: fixture.store)
		let dose = try #require(event.dose)
		fixture.fault.phase = .afterMedications
		#expect(await viewModel.logDose(medication: medication, dose: dose, event: event, source: "atomic_test") == false)
		#expect(fixture.store.medications.first?.quantity == 10.5)
		#expect(fixture.store.events.isEmpty)
		#expect(await viewModel.logDose(medication: medication, dose: dose, event: event, source: "atomic_test"))
		#expect(await viewModel.logDose(medication: medication, dose: dose, event: event, source: "atomic_test"))
		#expect(fixture.store.medications.first?.quantity == 10)
		#expect(fixture.store.events.map(\.id) == [event.id])
	}

	@Test("A failed replacing import restores records and preferences")
	func failedImportRestoresOriginalSnapshot() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let original = ANMedicationConcept(clinicalName: "Original example", quantity: 12.5)
		let oldEvent = ANEventConcept(eventType: .doseTaken, medication: original, date: Date(), note: "Retained example note")
		try await fixture.store.addMedication(original)
		try await fixture.store.addEvent(oldEvent, shouldRecordForReview: false)
		fixture.defaults.set(false, forKey: UserDefaultsKeys.hapticsEnabled)
		fixture.defaults.set(false, forKey: UserDefaultsKeys.historyShowsDailyTotals)
		let incoming = ANMedicationConcept(clinicalName: "Imported example", quantity: 1)
		var settings = AppSettings()
		settings.hapticsEnabled = true
		settings.historyShowsDailyTotals = true
		let export = DataExport(medications: [incoming], events: [], exportDate: Date(), appVersion: "1.1.2", dataVersion: "1.0", settings: settings)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		let data = try encoder.encode(export)
		fixture.fault.phase = .beforeCommit
		await #expect(throws: (any Error).self) { try await fixture.store.importDataFromJSON(data, applySettings: true) }
		#expect(fixture.store.medications == [original])
		#expect(fixture.store.events.map(\.id) == [oldEvent.id])
		#expect(fixture.store.events.first?.note == oldEvent.note)
		#expect(fixture.defaults.bool(forKey: UserDefaultsKeys.hapticsEnabled) == false)
		#expect(fixture.defaults.object(forKey: UserDefaultsKeys.historyShowsDailyTotals) as? Bool == false)
	}

	@Test("An interrupted totals settings import restores absent preferences and original records on reopen")
	func interruptedTotalsImportRecoversAndCanBeRetried() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let key = UserDefaultsKeys.historyShowsDailyTotals
		let original = ANMedicationConcept(clinicalName: "Original example", quantity: 10, prescribedUnit: .tablet)
		let dose = ANEventConcept(eventType: .doseTaken, medication: original, dose: ANDoseConcept(amount: 2, unit: .tablet), date: .now)
		try await fixture.store.addMedication(original)
		try await fixture.store.recordDose(dose)
		let before = try await fixture.store.prepareForAccess()
		#expect(fixture.defaults.persistentDomain(forName: fixture.suite)?[key] == nil)

		var settings = AppSettings()
		settings.historyShowsDailyTotals = true
		let data = try encode(medications: [ANMedicationConcept(clinicalName: "Incoming example")], events: [], settings: settings)
		fixture.fault.cancelAt = .beforeCommit
		await #expect(throws: PersistenceTransactionError.self) {
			try await fixture.store.importDataFromJSON(data, applySettings: true)
		}
		#expect(fixture.defaults.bool(forKey: key))
		let journal = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		#expect(FileManager.default.fileExists(atPath: journal.path))

		let reopenedDefaults = try #require(UserDefaults(suiteName: fixture.suite))
		let reopened = DataStore(storageDirectory: fixture.directory, defaults: reopenedDefaults, defaultsDomainName: fixture.suite)
		for _ in 0..<2 {
			let recovered = try await reopened.prepareForAccess()
			#expect(recovered.medications == before.medications)
			#expect(recovered.events == before.events)
			#expect(reopenedDefaults.persistentDomain(forName: fixture.suite)?[key] == nil)
			#expect(!FileManager.default.fileExists(atPath: journal.path))
		}

		try await reopened.importDataFromJSON(data, applySettings: true)
		let after = try await reopened.prepareForAccess()
		#expect(after.medications.map(\.clinicalName) == ["Incoming example"])
		#expect(after.events.isEmpty)
		#expect(reopenedDefaults.bool(forKey: key))
	}

	@Test("An interrupted stock unit change restores the unit, quantity, and History stock effects", .tags(.coreDataIntegrity))
	func interruptedStockUnitChangeRollsBack() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Synthetic stock", quantity: 10, prescribedUnit: .tablet)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 2, unit: .tablet),
			date: Date(timeIntervalSince1970: 1_700_000_000))
		try await fixture.store.addMedication(medication)
		try await fixture.store.recordDose(event)

		var updated = try #require(fixture.store.medications.first)
		updated.prescribedUnit = .milligram
		updated.quantity = 40
		fixture.fault.cancelAt = .beforeCommit
		await #expect(throws: PersistenceTransactionError.self) {
			try await fixture.store.updateMedication(updated)
		}

		let reopened = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		let recovered = try await reopened.prepareForAccess()
		#expect(recovered.medications.first?.prescribedUnit == .tablet)
		#expect(recovered.medications.first?.quantity == 8)
		#expect(recovered.events.map(\.id) == [event.id])
		#expect(recovered.stockExcludedEventIDs.isEmpty)

		try await reopened.updateMedication(updated)
		let committed = try await reopened.prepareForAccess()
		#expect(committed.stockExcludedEventIDs == [event.id])
		try await reopened.deleteEvents(ids: [event.id])
		let final = try await reopened.prepareForAccess()
		#expect(final.medications.first?.quantity == 40)
		#expect(final.events.isEmpty)
		#expect(final.stockExcludedEventIDs.isEmpty)
	}

	@Test("An interrupted write is recovered even by a reader with an unchanged old cache")
	func interruptedSaveRecoversAcrossInstances() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Interrupted example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let reader = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, sharedDefaults: fixture.sharedDefaults, defaultsDomainName: fixture.suite, sharedDefaultsDomainName: fixture.suite + ".shared")
		try await reader.prepareForAccess()
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		fixture.fault.cancelAt = .afterMedications
		await #expect(throws: (any Error).self) { try await fixture.store.recordDose(event) }
		#expect(FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName).path))
		let restored = try await reader.prepareForAccess()
		#expect(restored.medications == [medication])
		#expect(restored.events.isEmpty)
		let reopened = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		#expect(try await reopened.prepareForAccess().medications == [medication])
		try await reader.recordDose(event)
		try await reader.recordDose(event)
		#expect(reader.medications.first?.quantity == 10)
		#expect(reader.events.map(\.id) == [event.id])
	}

	@Test("Failed rollback retains the journal until the next successful recovery")
	func failedRollbackRemainsRecoverable() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Recovery example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		fixture.fault.phases = [.afterMedications, .beforeRollback]
		await #expect(throws: PersistenceTransactionError.self) { try await fixture.store.recordDose(event) }
		let journal = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		#expect(FileManager.default.fileExists(atPath: journal.path))
		#expect(fixture.store.medications.first?.quantity == 10.5, "Visible state remains the pre-save snapshot")
		try await fixture.store.prepareForAccess()
		#expect(fixture.store.medications == [medication])
		#expect(fixture.store.events.isEmpty)
		#expect(!FileManager.default.fileExists(atPath: journal.path))
	}

	@Test("Recovery skips already restored preferences and retains the journal after a failed changed preference write",
		.tags(.coreDataIntegrity, .persistence, .unit, .critical))
	func preferenceReplayOnlySynchronizesUnconfirmedChanges() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Recovery example", quantity: 10)
		try await fixture.store.addMedication(medication)
		let key = UserDefaultsKeys.hapticsEnabled
		let defaults = try #require(RecoveryDefaults(suiteName: fixture.suite))
		defaults.set(false, forKey: key)
		#expect(defaults.synchronize())
		let domain = PersistencePreferenceDomain(defaults: defaults, keys: [key], persistentDomainName: fixture.suite)
		let writer = MedicationPersistenceTransactions(directory: fixture.directory, medicationsStore: fixture.store.medicationsStore, eventsStore: fixture.store.eventsStore, preferences: ["application": domain], fault: { phase in
			if phase == .afterMedications { throw CancellationError() }
		})
		let journal = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		func interruptSave() async throws {
			await #expect(throws: PersistenceTransactionError.self) {
				try await writer.perform(preferenceKeys: ["application": [key]]) { $0.medications[0].quantity = 9 }
			}
			try #require(FileManager.default.fileExists(atPath: journal.path))
		}
		try await interruptSave()
		let reader = makeCoordinator(fixture, preferences: ["application": domain])
		defaults.rejectSynchronization = true
		#expect(try await reader.read().medications.first?.quantity == 10)
		#expect(!FileManager.default.fileExists(atPath: journal.path))

		try await interruptSave()
		defaults.set(true, forKey: key)
		await #expect(throws: PersistenceTransactionError.self) { try await reader.read() }
		await #expect(throws: PersistenceTransactionError.self) { try await reader.read() }
		#expect(FileManager.default.fileExists(atPath: journal.path))
		defaults.rejectSynchronization = false
		#expect(try await reader.read().medications.first?.quantity == 10)
		#expect(defaults.bool(forKey: key) == false)
		#expect(!FileManager.default.fileExists(atPath: journal.path))

		try await interruptSave()
		defaults.set(true, forKey: key)
		defaults.rejectNextSynchronization = true
		#expect(try await reader.read().medications.first?.quantity == 10)
		#expect(defaults.bool(forKey: key) == false)
		#expect(!FileManager.default.fileExists(atPath: journal.path))
	}

	private final class RecoveryDefaults: UserDefaults, @unchecked Sendable {
		var rejectSynchronization = false
		var rejectNextSynchronization = false

		override func synchronize() -> Bool {
			if rejectNextSynchronization {
				rejectNextSynchronization = false
				return false
			}
			return !rejectSynchronization && super.synchronize()
		}
	}

	@Test("An import with unchanged preferences does not depend on preference synchronization",
		.tags(.coreDataIntegrity, .persistence, .unit, .critical))
	func unchangedPreferencesDoNotBlockImport() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let defaults = try #require(RecoveryDefaults(suiteName: fixture.suite))
		let key = UserDefaultsKeys.hapticsEnabled
		defaults.set(false, forKey: key)
		#expect(defaults.synchronize())
		let store = DataStore(storageDirectory: fixture.directory, defaults: defaults, defaultsDomainName: fixture.suite)
		var settings = AppSettings()
		settings.hapticsEnabled = false
		let medication = ANMedicationConcept(clinicalName: "Import example")
		let data = try encode(medications: [medication], events: [], settings: settings)
		defaults.rejectSynchronization = true
		try await store.importDataFromJSON(data, applySettings: true)
		#expect(try await store.prepareForAccess().medications == [medication])
	}

	@Test("A shared-only safety profile survives settings export, import, and reopen",
		.tags(.coreDataIntegrity, .persistence, .unit, .critical))
	func exportIncludesSharedOnlyProfile() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Shared profile example")
		try await fixture.store.addMedication(medication)
		var profile = MedicationSafetyProfile.empty
		profile.minimumHoursBetweenDoses = 4
		let profiles = [medication.id.uuidString: profile]
		fixture.sharedDefaults.set(try JSONEncoder().encode(profiles), forKey: UserDefaultsKeys.medicationSafetyProfiles)
		let data = try await fixture.store.exportDataAsJSON(includeSettings: true)
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		#expect(try decoder.decode(DataExport.self, from: data).settings?.medicationSafetyProfiles == profiles)

		let destination = try AtomicFixture()
		defer { destination.cleanup() }
		try await destination.store.importDataFromJSON(data, applySettings: true)
		let reopened = DataStore(storageDirectory: destination.directory, defaults: destination.defaults, sharedDefaults: destination.sharedDefaults, defaultsDomainName: destination.suite, sharedDefaultsDomainName: destination.suite + ".shared")
		#expect(try await reopened.prepareForAccess().medications == [medication])
		for defaults in [destination.defaults, destination.sharedDefaults] {
			let data = try #require(defaults.data(forKey: UserDefaultsKeys.medicationSafetyProfiles))
			#expect(try decoder.decode([String: MedicationSafetyProfile].self, from: data) == profiles)
		}
	}

	@Test("Shared settings use the same current-user domain for writes and journal reads",
		.tags(.coreDataIntegrity, .persistence, .unit, .critical))
	func appGroupJournalReadsUserDefaultsWrites() throws {
		let suite = StorageConstants.appGroupIdentifier
		let key = "AsNeededTests.preferenceProbe.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		let domain = PersistencePreferenceDomain(defaults: defaults, keys: [key], persistentDomainName: suite)
		defer {
			defaults.removeObject(forKey: key)
			_ = domain.synchronize()
		}
		#expect(domain.persistedValues(for: [key]).isEmpty)
		defaults.set(Data([1, 2, 3]), forKey: key)
		#expect(domain.synchronize())
		#expect(domain.persistedValues(for: [key])[key] as? Data == Data([1, 2, 3]))
		defaults.removeObject(forKey: key)
		#expect(domain.synchronize())
		#expect(domain.persistedValues(for: [key]).isEmpty)
	}

	@Test("Replacing import rolls back after a partial event batch")
	func partialEventImportRollsBack() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let original = ANMedicationConcept(clinicalName: "Original example", quantity: 12.5)
		let oldEvent = ANEventConcept(eventType: .doseTaken, medication: original, date: Date(), note: "Retained note")
		try await fixture.store.addMedication(original)
		try await fixture.store.addEvent(oldEvent, shouldRecordForReview: false)
		let incoming = ANMedicationConcept(clinicalName: "Incoming example")
		let events = (0..<3).map { _ in ANEventConcept(eventType: .doseTaken, medication: incoming, date: Date()) }
		let data = try encode(medications: [incoming], events: events)
		fixture.fault.phase = .afterEvent(0)
		await #expect(throws: (any Error).self) { try await fixture.store.importDataFromJSON(data) }
		let recovered = try await fixture.store.prepareForAccess()
		#expect(recovered.medications == [original])
		#expect(recovered.events.map(\.id) == [oldEvent.id])
		#expect(recovered.events.first?.note == oldEvent.note)
	}

	@Test("An interrupted settings import is recoverable on reopen, and only the app can replay it",
		.tags(.coreDataIntegrity, .persistence, .unit, .critical))
	func widgetCannotRestoreApplicationDefaults() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let original = ANMedicationConcept(clinicalName: "Current example", quantity: 12.5)
		try await fixture.store.addMedication(original)
		let event = ANEventConcept(eventType: .doseTaken, medication: original, date: Date(timeIntervalSince1970: 1_700_000_000))
		try await fixture.store.addEvent(event, shouldRecordForReview: false)
		fixture.defaults.removeObject(forKey: UserDefaultsKeys.hideSupportBanners)
		let oldShared = Data("retained profile fixture".utf8)
		fixture.sharedDefaults.set(oldShared, forKey: UserDefaultsKeys.medicationSafetyProfiles)
		let incoming = ANMedicationConcept(clinicalName: "Incoming example")
		var settings = AppSettings()
		settings.hideSupportBanners = true
		settings.medicationSafetyProfiles = [:]
		fixture.fault.cancelAt = .beforeCommit
		let data = try encode(medications: [incoming], events: [], settings: settings)
		await #expect(throws: (any Error).self) { try await fixture.store.importDataFromJSON(data, applySettings: true) }
		#expect(fixture.defaults.bool(forKey: UserDefaultsKeys.hideSupportBanners))
		let widget = makeCoordinator(fixture, preferences: [:])
		await #expect(throws: PersistenceTransactionError.self) { _ = try await widget.read() }
		await #expect(throws: PersistenceTransactionError.self) { try await widget.perform { $0.medications = [] } }
		#expect(fixture.defaults.bool(forKey: UserDefaultsKeys.hideSupportBanners), "Widget cannot write the main app's preference domain")
		let journal = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		try #require(FileManager.default.fileExists(atPath: journal.path))
		#expect(StorageHealthChecker().performHealthCheck(in: fixture.directory).isHealthy)

		for _ in 0..<2 {
			let defaults = try #require(UserDefaults(suiteName: fixture.suite))
			let sharedDefaults = try #require(UserDefaults(suiteName: fixture.suite + ".shared"))
			let reopened = DataStore(storageDirectory: fixture.directory, defaults: defaults, sharedDefaults: sharedDefaults,
				defaultsDomainName: fixture.suite, sharedDefaultsDomainName: fixture.suite + ".shared")
			let recovered = try await reopened.prepareForAccess()
			#expect(recovered.medications == [original])
			#expect(recovered.events.map(\.id) == [event.id])
			#expect(defaults.object(forKey: UserDefaultsKeys.hideSupportBanners) == nil)
			#expect(sharedDefaults.data(forKey: UserDefaultsKeys.medicationSafetyProfiles) == oldShared)
			#expect(!FileManager.default.fileExists(atPath: journal.path))
		}
	}

	@Test("Fresh reads reject an undecodable event without replacing cached or persisted records")
	func malformedEventAbortsTheEntireRead() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Synthetic decode", quantity: 4, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet), date: .now)
		try await fixture.store.recordDose(event)
		let engine = try #require(SQLiteStorageEngine(directory: FileManager.Directory(url: fixture.directory),
			databaseFilename: SharedPlatformContracts.Storage.eventsDBName))
		let key = CacheKey(UUID().uuidString)
		try await engine.write(Data("invalid".utf8), key: key)
		await #expect(throws: DecodingError.self) { try await fixture.store.prepareForAccess() }
		await #expect(throws: DecodingError.self) { try await fixture.store.deleteEvents(ids: [event.id]) }
		#expect(fixture.store.events.map(\.id) == [event.id])
		#expect(await engine.read(key: key) == Data("invalid".utf8))
		try await engine.remove(key: key)
		let snapshot = try await fixture.store.prepareForAccess()
		#expect(snapshot.events.map(\.id) == [event.id])
		#expect(snapshot.medications.first?.quantity == 3)
	}

	@Test("A recovered read refreshes stale cached edits and removals from a second store")
	func recoveredReadRefreshesCachedRecords() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Synthetic read", quantity: 10, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		var event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 1, unit: .tablet), date: Date())
		try await fixture.store.recordDose(event)
		let second = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		try await second.prepareForAccess()
		event.note = "Updated by second store"
		try await second.updateEvent(event)
		let edited = try await fixture.store.prepareForAccess()
		#expect(edited.events.first?.note == event.note)
		#expect(fixture.store.eventsStore.items.first?.note == event.note)
		try await second.deleteEvents(ids: [event.id])
		let restored = try await fixture.store.prepareForAccess()
		#expect(restored.events.isEmpty)
		#expect(fixture.store.eventsStore.items.isEmpty)
		#expect(fixture.store.medicationsStore.items.first?.quantity == 10)
	}

	@Test("A write reconciles another store's edits and Undo removes only the new dose")
	func writeAfterExternalChanges() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Synthetic transaction", quantity: 10, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		var original = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 1, unit: .tablet), date: .now)
		try await fixture.store.recordDose(original)
		let second = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite)
		try await second.prepareForAccess()
		original.note = "External edit"
		try await second.updateEvent(original)
		let newDose = ANEventConcept(eventType: .doseTaken, medication: medication, dose: .init(amount: 2, unit: .tablet), date: .now)
		try await fixture.store.recordDose(newDose)
		#expect(fixture.store.events.first { $0.id == original.id }?.note == original.note)
		#expect(fixture.store.medications.first?.quantity == 7)
		try await fixture.store.deleteEvents(ids: [newDose.id])
		let result = try await second.prepareForAccess()
		#expect(result.events.map(\.id) == [original.id])
		#expect(result.events.first?.note == original.note)
		#expect(result.medications.first?.quantity == 9)
	}

	@Test("Concurrent saves calculate stock from committed data", arguments: [false, true])
	func concurrentSavesDoNotLoseStockUpdates(independentInstances: Bool) async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Concurrent example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let second = independentInstances ? DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, defaultsDomainName: fixture.suite) : fixture.store
		let firstEvent = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		let secondEvent = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		async let first: Void = fixture.store.recordDose(firstEvent)
		async let next: Void = second.recordDose(secondEvent)
		_ = try await (first, next)
		let snapshot = try await fixture.store.prepareForAccess()
		#expect(snapshot.medications.first?.quantity == 9.5)
		#expect(Set(snapshot.events.map(\.id)) == Set([firstEvent.id, secondEvent.id]))
	}

	@Test("Dose edits and repeated Undo adjust only compatible stock units")
	func editsAndUndoPreserveStockUnits() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Unit example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		var event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		try await fixture.store.recordDose(event)
		event.dose = ANDoseConcept(amount: 1, unit: .tablet)
		try await fixture.store.updateEvent(event)
		#expect(fixture.store.medications.first?.quantity == 9.5)
		event.dose = ANDoseConcept(amount: 20, unit: .milligram)
		try await fixture.store.updateEvent(event)
		#expect(fixture.store.medications.first?.quantity == 10.5, "No inferred tablet/milligram conversion")
		try await fixture.store.deleteEvents(ids: [event.id])
		try await fixture.store.deleteEvents(ids: [event.id])
		#expect(fixture.store.medications.first?.quantity == 10.5)
		#expect(fixture.store.events.isEmpty)
	}

	@Test("Failure before journal creation leaves both databases untouched")
	func failedJournalWriteDoesNotMutateData() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Journal example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		fixture.fault.phase = .beforeJournal
		await #expect(throws: (any Error).self) { try await fixture.store.recordDose(event) }
		#expect(try await fixture.store.prepareForAccess().medications == [medication])
		#expect(fixture.store.events.isEmpty)
	}

	@Test("Corrupt recovery metadata is retained and blocks new writes")
	func corruptJournalFailsClosed() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Retained example", quantity: 10.5)
		try await fixture.store.addMedication(medication)
		let path = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		let corrupt = Data("invalid recovery fixture".utf8)
		try corrupt.write(to: path)
		await #expect(throws: PersistenceTransactionError.self) { try await fixture.store.prepareForAccess() }
		await #expect(throws: PersistenceTransactionError.self) { try await fixture.store.addMedication(ANMedicationConcept(clinicalName: "Must not appear")) }
		#expect(try Data(contentsOf: path) == corrupt)
		#expect(fixture.store.medications == [medication])
	}

	@Test("Decodable but inconsistent recovery metadata cannot delete valid records")
	func inconsistentJournalFailsClosed() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let medication = ANMedicationConcept(clinicalName: "Retained example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(medication)
		fixture.fault.cancelAt = .afterMedications
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		await #expect(throws: (any Error).self) { try await fixture.store.recordDose(event) }
		let path = fixture.directory.appendingPathComponent(MedicationPersistenceTransactions.journalName)
		var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
		json["medications"] = []
		let inconsistent = try JSONSerialization.data(withJSONObject: json)
		try inconsistent.write(to: path)
		await #expect(throws: PersistenceTransactionError.self) { _ = try await fixture.store.prepareForAccess() }
		#expect((try? Data(contentsOf: path)) == inconsistent)
		let storage = try #require(SQLiteStorageEngine(directory: FileManager.Directory(url: fixture.directory), databaseFilename: "medications"))
		let persisted = try await Store<ANMedicationConcept>(storage: storage, cacheIdentifier: \.id.uuidString)
		#expect(persisted.items.map(\.id) == [medication.id])
		#expect(persisted.items.first?.quantity == 10)
	}

	@Test("Import rollback leaves unrelated preference edits intact")
	func rollbackOnlyRestoresImportedPreferenceKeys() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		try await fixture.store.addMedication(ANMedicationConcept(clinicalName: "Current example"))
		fixture.defaults.set(false, forKey: UserDefaultsKeys.hapticsEnabled)
		var settings = AppSettings()
		settings.selectedFontFamily = "OpenDyslexic"
		let defaults = fixture.defaults
		fixture.fault.onPhase = { phase in
			if phase == .afterMedications { defaults.set(true, forKey: UserDefaultsKeys.hapticsEnabled) }
		}
		fixture.fault.phase = .afterMedications
		let data = try encode(medications: [ANMedicationConcept(clinicalName: "Imported example")], events: [], settings: settings)
		await #expect(throws: (any Error).self) { try await fixture.store.importDataFromJSON(data, applySettings: true) }
		#expect(fixture.defaults.bool(forKey: UserDefaultsKeys.hapticsEnabled))
	}

	@Test("Saving unrelated edits cannot overwrite stock consumed while the editor was open")
	func editingDoesNotResetConcurrentDoseStock() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let baseline = ANMedicationConcept(clinicalName: "Editing example", quantity: 10.5, prescribedUnit: .tablet)
		try await fixture.store.addMedication(baseline)
		var edited = baseline
		edited.nickname = "Edited nickname"
		let event = ANEventConcept(eventType: .doseTaken, medication: baseline, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		try await fixture.store.recordDose(event)
		try await fixture.store.updateMedication(edited, original: baseline)
		#expect(fixture.store.medications.first?.quantity == 10)
		#expect(fixture.store.medications.first?.nickname == "Edited nickname")
		#expect(fixture.store.events.map(\.id) == [event.id])
	}

	@Test("A second task cannot acquire transaction ownership across an await", arguments: [false, true])
	func ownershipSurvivesSuspension(independentInstances: Bool) async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		try await fixture.store.addMedication(ANMedicationConcept(clinicalName: "Lock example", quantity: 10.5))
		let gate = LockGate()
		let observe: (PersistenceTransactionPhase) throws -> Void = { phase in
			if phase == .beforeLock { gate.noteAttempt() }
			if phase == .afterLock { gate.noteAcquired() }
		}
		let first = MedicationPersistenceTransactions(directory: fixture.directory, medicationsStore: fixture.store.medicationsStore, eventsStore: fixture.store.eventsStore, fault: observe)
		let second = independentInstances ? MedicationPersistenceTransactions(directory: fixture.directory, medicationsStore: fixture.store.medicationsStore, eventsStore: fixture.store.eventsStore, fault: observe) : first
		let owner = Task { try await first.withRecoveredStorage { await gate.hold() } }
		await gate.waitUntilHeld()
		let contender = Task { try await second.perform { $0.medications[0].quantity = 9.5 } }
		await gate.waitUntilContended()
		#expect(!gate.acquiredBeforeRelease)
		gate.release()
		try await owner.value
		try await contender.value
		#expect(try await first.read().medications.first?.quantity == 9.5)
	}

	@MainActor
	final class LockGate {
		var attempts = 0
		var acquiredBeforeRelease = false
		private var held = false
		private var released = false
		private var heldWaiter: CheckedContinuation<Void, Never>?
		private var contentionWaiter: CheckedContinuation<Void, Never>?
		private var releaseWaiter: CheckedContinuation<Void, Never>?
		func noteAttempt() {
			attempts += 1
			if attempts == 2 { contentionWaiter?.resume(); contentionWaiter = nil }
		}
		func noteAcquired() { if attempts == 2 && !released { acquiredBeforeRelease = true } }
		func hold() async {
			held = true
			heldWaiter?.resume(); heldWaiter = nil
			await withCheckedContinuation { releaseWaiter = $0 }
		}
		func waitUntilHeld() async { if !held { await withCheckedContinuation { heldWaiter = $0 } } }
		func waitUntilContended() async { if attempts < 2 { await withCheckedContinuation { contentionWaiter = $0 } } }
		func release() { released = true; releaseWaiter?.resume(); releaseWaiter = nil }
	}

	@Test("Rollback restores absence rather than persisting a registered default")
	func registeredDefaultsRemainUnpersisted() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		try await fixture.store.addMedication(ANMedicationConcept(clinicalName: "Current example"))
		let registeredDefaults = fixture.defaults.volatileDomain(forName: UserDefaults.registrationDomain)
		defer { fixture.defaults.setVolatileDomain(registeredDefaults, forName: UserDefaults.registrationDomain) }
		fixture.defaults.register(defaults: [UserDefaultsKeys.hapticsEnabled: false])
		#expect(fixture.defaults.persistentDomain(forName: fixture.suite)?[UserDefaultsKeys.hapticsEnabled] == nil)
		var settings = AppSettings()
		settings.hapticsEnabled = true
		let data = try encode(medications: [ANMedicationConcept(clinicalName: "Imported example")], events: [], settings: settings)
		fixture.fault.phase = .beforeCommit
		await #expect(throws: (any Error).self) { try await fixture.store.importDataFromJSON(data, applySettings: true) }
		#expect(fixture.defaults.persistentDomain(forName: fixture.suite)?[UserDefaultsKeys.hapticsEnabled] == nil)
		#expect(fixture.defaults.bool(forKey: UserDefaultsKeys.hapticsEnabled) == false)
	}

	@Test("Legacy-format records survive an upgrade and interrupted saves on the device filesystem")
	func legacyUpgradeAndRecoveryOnDeviceStorage() async throws {
		let fixture = try AtomicFixture()
		defer { fixture.cleanup() }
		let legacyDocuments = fixture.directory.appendingPathComponent("LegacyDocuments")
		let legacyMedicationDirectory = legacyDocuments.appendingPathComponent("medications.sqlite")
		let legacyEventDirectory = legacyDocuments.appendingPathComponent("events.sqlite")
		let medication = ANMedicationConcept(clinicalName: "Upgrade example", quantity: 10.5, prescribedUnit: .tablet)
		let originalEvent = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date(timeIntervalSince1970: 1_700_000_000), note: "Retained upgrade note")
		try await seedLegacy([medication], directory: legacyMedicationDirectory)
		try await seedLegacy([originalEvent], directory: legacyEventDirectory)
		let migration = DataMigrationManager(documentsURL: legacyDocuments, applicationSupportURL: nil, appGroupURL: fixture.directory, defaults: fixture.defaults)
		try await migration.migrateIfNeeded()
		try await migration.migrateIfNeeded()
		let upgraded = try await fixture.store.prepareForAccess()
		#expect(upgraded.medications == [medication])
		#expect(upgraded.events.map(\.id) == [originalEvent.id])
		#expect(upgraded.events.first?.note == originalEvent.note)
		#expect(upgraded.medications.first?.nextDoseNotificationEnabled == nil)
		let newEvent = ANEventConcept(eventType: .doseTaken, medication: medication, dose: ANDoseConcept(amount: 0.5, unit: .tablet), date: Date())
		fixture.fault.cancelAt = .afterMedications
		await #expect(throws: (any Error).self) { try await fixture.store.recordDose(newEvent) }
		let restarted = DataStore(storageDirectory: fixture.directory, defaults: fixture.defaults, sharedDefaults: fixture.sharedDefaults, defaultsDomainName: fixture.suite, sharedDefaultsDomainName: fixture.suite + ".shared")
		let recovered = try await restarted.prepareForAccess()
		#expect(recovered.medications == [medication])
		#expect(recovered.events.map(\.id) == [originalEvent.id])
		try await restarted.recordDose(newEvent)
		try await restarted.recordDose(newEvent)
		#expect(restarted.medications.first?.quantity == 10)
		#expect(restarted.events.count == 2)
	}

	private func seedLegacy<T: Codable & Identifiable & Sendable>(_ records: [T], directory: URL) async throws where T.ID == UUID {
		let engine = try #require(SQLiteStorageEngine(directory: FileManager.Directory(url: directory), databaseFilename: "data"))
		let store = try await Store<T>(storage: engine, cacheIdentifier: \.id.uuidString)
		try await store.insert(records)
	}

	private func makeCoordinator(_ fixture: AtomicFixture, preferences: [String: PersistencePreferenceDomain]) -> MedicationPersistenceTransactions {
		MedicationPersistenceTransactions(directory: fixture.directory, medicationsStore: fixture.store.medicationsStore, eventsStore: fixture.store.eventsStore, preferences: preferences)
	}

	private func encode(medications: [ANMedicationConcept], events: [ANEventConcept], settings: AppSettings? = nil) throws -> Data {
		let export = DataExport(medications: medications, events: events, exportDate: Date(), appVersion: "1.1.2", dataVersion: "1.0", settings: settings)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		return try encoder.encode(export)
	}

	@MainActor
	final class Fault {
		var phase: PersistenceTransactionPhase?
		var phases: Set<PersistenceTransactionPhase> = []
		var cancelAt: PersistenceTransactionPhase?
		var onPhase: ((PersistenceTransactionPhase) -> Void)?
		func check(_ candidate: PersistenceTransactionPhase) throws {
			onPhase?(candidate)
			if cancelAt == candidate { cancelAt = nil; throw CancellationError() }
			if phase == candidate || phases.remove(candidate) != nil {
				phase = nil
				throw CocoaError(.fileWriteOutOfSpace)
			}
		}
	}

	@MainActor
	struct AtomicFixture {
		let directory: URL
		let defaults: UserDefaults
		let sharedDefaults: UserDefaults
		let suite: String
		let store: DataStore
		let fault: Fault

		init() throws {
			let id = UUID().uuidString
			#if targetEnvironment(simulator)
			directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
			#else
			// Hardware tests use an owned child of the real App Group, never the primary databases.
			let group = try #require(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: StorageConstants.appGroupIdentifier))
			directory = group.appendingPathComponent("StabilizationVerification-" + id)
			try #require(!FileManager.default.fileExists(atPath: directory.path))
			#endif
			suite = "AtomicPersistenceTests.\(id)"
			defaults = try #require(UserDefaults(suiteName: suite))
			sharedDefaults = try #require(UserDefaults(suiteName: suite + ".shared"))
			fault = Fault()
			let faults = fault
			store = DataStore(storageDirectory: directory, defaults: defaults, sharedDefaults: sharedDefaults, defaultsDomainName: suite, sharedDefaultsDomainName: suite + ".shared", transactionFault: { try faults.check($0) })
		}

		func cleanup() {
			try? FileManager.default.removeItem(at: directory)
			defaults.removePersistentDomain(forName: suite)
			sharedDefaults.removePersistentDomain(forName: suite + ".shared")
		}
	}
}
