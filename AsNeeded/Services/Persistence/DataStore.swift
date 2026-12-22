// DataStore.swift
// Centralized Boutique stores and high-level persistence operations.

import ANModelKit
import Boutique
import DHLoggingKit
import Foundation
import WidgetKit

@MainActor
public final class DataStore {
    public static let shared = DataStore()
    private let logger = DHLogger.data
	private let isTestStore: Bool
	var allowsReviewTracking: Bool { !isTestStore }
	private let storageDirectory: URL
	private let defaults: UserDefaults
	private let navigationManager: NavigationManager
	private let sharedDefaults: UserDefaults?
	private let defaultsDomainName: String
	private let sharedDefaultsDomainName: String
	private var snapshotObservers: [UUID: AsyncStream<MedicationPersistenceSnapshot>.Continuation] = [:]
	private let transactionFault: (PersistenceTransactionPhase) throws -> Void
	private let notificationCleanup: @MainActor (Set<UUID>) async -> Void
	private let reloadWidgets: () -> Void
	struct CommittedState {
		let snapshot: MedicationPersistenceSnapshot
		let legacySafetyProfileData: Data?
	}
	private(set) var latestCommittedState: CommittedState?
	private lazy var widgetRefreshObserver = WidgetRefreshObserver(reload: reloadWidgets)
	private let reminderAcknowledgement: @MainActor (UUID) async -> Void

    // Underlying Boutique stores
    public let medicationsStore: Store<ANMedicationConcept>
    public let eventsStore: Store<ANEventConcept>

    public var medications: [ANMedicationConcept] { transactions.visibleSnapshot?.medications ?? medicationsStore.items }
    public var events: [ANEventConcept] { transactions.visibleSnapshot?.events ?? eventsStore.items }

	/// Most recently recorded dose target, resolved against current active records.
	public var lastLoggedMedication: ANMedicationConcept? {
		LastLoggedMedicationResolver.resolve(
			medications: medications,
			events: events,
			lastLoggedEventIDs: (defaults.stringArray(forKey: UserDefaultsKeys.lastLoggedDoseEventIDs) ?? []).compactMap(UUID.init(uuidString:))
		)
	}

    private init() {
		isTestStore = false
		reloadWidgets = { WidgetCenter.shared.reloadAllTimelines() }
		defaults = .standard
		navigationManager = .shared
		defaultsDomainName = Bundle.main.bundleIdentifier ?? StorageConstants.Legacy.bundleIdentifier
		sharedDefaultsDomainName = StorageConstants.appGroupIdentifier
		sharedDefaults = UserDefaults(suiteName: StorageConstants.appGroupIdentifier)
		transactionFault = { _ in }
		notificationCleanup = { await NotificationManager.shared.removeMedicationNotificationArtifacts(for: $0) }
		reminderAcknowledgement = { await NotificationManager.shared.acknowledgeDeliveredReminders(for: $0) }
        logger.info("Initializing DataStore with persistent storage in App Group")

        // Get shared container URL for App Group
        guard let sharedContainerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: StorageConstants.appGroupIdentifier
        ) else {
            // CRITICAL: App Group is REQUIRED for data storage
            // If App Group is unavailable, the app cannot function correctly
            // This should NEVER happen if MigrationCoordinator succeeded
            logger.error("❌ FATAL: Unable to access App Group container: \(StorageConstants.appGroupIdentifier)")
            logger.error("This indicates a critical configuration issue:")
            logger.error("1. App Group entitlement may be missing or misconfigured")
            logger.error("2. Provisioning profile may not include App Group")
            logger.error("3. Migration may have failed (check MigrationCoordinator error)")
            logger.error("")
            logger.error("Cannot continue without App Group access - app will crash")
            logger.error("User data is at risk if we fall back to default container")

            fatalError("""
                App Group container is unavailable: \(StorageConstants.appGroupIdentifier)

                This is a CRITICAL error. The app requires App Group access for data storage.

                Possible causes:
                1. App Group entitlement missing or misconfigured
                2. Provisioning profile doesn't include App Group
                3. Data migration failed (check migration logs)

                Please check:
                - Xcode project capabilities
                - Provisioning profile configuration
                - Migration coordinator error state

                If you're seeing this error, please report it with full logs.
                """)
        }

		storageDirectory = sharedContainerURL
        logger.info("Using shared App Group container")

        // Initialize stores with shared container path using FileManager.Directory
        logger.info("Creating SQLiteStorageEngine for medications database...")
        guard let medicationsStorage = SQLiteStorageEngine(
            directory: FileManager.Directory(url: sharedContainerURL),
            databaseFilename: StorageConstants.medicationsDBName
        ) else {
            logger.error("❌ FATAL: Failed to create SQLiteStorageEngine for medications")
            fatalError("Failed to initialize medications storage engine")
        }
        logger.info("✅ Medications storage engine created successfully")

        logger.info("Creating SQLiteStorageEngine for events database...")
        guard let eventsStorage = SQLiteStorageEngine(
            directory: FileManager.Directory(url: sharedContainerURL),
            databaseFilename: StorageConstants.eventsDBName
        ) else {
            logger.error("❌ FATAL: Failed to create SQLiteStorageEngine for events")
            fatalError("Failed to initialize events storage engine")
        }
        logger.info("✅ Events storage engine created successfully")

        logger.info("Initializing Boutique stores...")
        medicationsStore = Store<ANMedicationConcept>(
            storage: medicationsStorage,
            cacheIdentifier: \ANMedicationConcept.id.uuidString
        )
        eventsStore = Store<ANEventConcept>(
            storage: eventsStorage,
            cacheIdentifier: \ANEventConcept.id.uuidString
        )
        logger.info("✅ Boutique stores initialized successfully")

        // Log detailed initialization diagnostics
        logInitializationDiagnostics(containerURL: sharedContainerURL)

        logger.info("✅ DataStore initialized in APP GROUP: \(medications.count) medications, \(events.count) events")

        // Note: Migration is now handled by MigrationCoordinator before DataStore is accessed
        // See AsNeededApp.swift and MigrationCoordinator.swift for migration flow


    }

	// Isolated stores can be reopened to test interruption and recovery.
	public convenience init(testIdentifier: String) {
		self.init(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("AsNeededTests-\(UUID().uuidString)"))
	}

	init(storageDirectory: URL, defaults: UserDefaults = .standard, sharedDefaults: UserDefaults? = nil, defaultsDomainName: String? = nil, sharedDefaultsDomainName: String? = nil, navigationManager: NavigationManager = .shared, transactionFault: @escaping (PersistenceTransactionPhase) throws -> Void = { _ in }, notificationCleanup: @escaping @MainActor (Set<UUID>) async -> Void = { _ in }, reminderAcknowledgement: @escaping @MainActor (UUID) async -> Void = { _ in }, widgetReload: @escaping () -> Void = {}) {
		isTestStore = true
		reloadWidgets = widgetReload
		self.storageDirectory = storageDirectory
		self.defaults = defaults
		self.navigationManager = navigationManager
		self.sharedDefaults = sharedDefaults
		self.defaultsDomainName = defaultsDomainName ?? Bundle.main.bundleIdentifier ?? StorageConstants.Legacy.bundleIdentifier
		self.sharedDefaultsDomainName = sharedDefaultsDomainName ?? StorageConstants.appGroupIdentifier
		self.transactionFault = transactionFault
		self.notificationCleanup = notificationCleanup
		self.reminderAcknowledgement = reminderAcknowledgement
		guard let medicationsStorage = SQLiteStorageEngine(directory: FileManager.Directory(url: storageDirectory), databaseFilename: StorageConstants.medicationsDBName),
			let eventsStorage = SQLiteStorageEngine(directory: FileManager.Directory(url: storageDirectory), databaseFilename: StorageConstants.eventsDBName) else {
			fatalError("Unable to initialize isolated persistence stores")
		}
		medicationsStore = Store<ANMedicationConcept>(storage: medicationsStorage, cacheIdentifier: \.id.uuidString)
		eventsStore = Store<ANEventConcept>(storage: eventsStorage, cacheIdentifier: \.id.uuidString)
	}

	private lazy var transactions: MedicationPersistenceTransactions = {
		let applicationKeys = UserDefaultsKeys.safeToExportKeys.union([
			UserDefaultsKeys.lastLoggedDoseEventIDs, UserDefaultsKeys.acknowledgedWatchDoseEventIDs,
			UserDefaultsKeys.stockExcludedEventIDs,
		])
		var domains = ["application": PersistencePreferenceDomain(defaults: defaults, keys: applicationKeys, persistentDomainName: defaultsDomainName)]
		if let sharedDefaults {
			domains["shared"] = PersistencePreferenceDomain(defaults: sharedDefaults, keys: [UserDefaultsKeys.medicationSafetyProfiles], persistentDomainName: sharedDefaultsDomainName)
		}
		let beginActivity: PersistenceActivity.Begin?
		if isTestStore {
			beginActivity = nil
		} else {
			beginActivity = AppPersistenceActivity.begin
		}
		return MedicationPersistenceTransactions(directory: storageDirectory, medicationsStore: medicationsStore, eventsStore: eventsStore, preferences: domains, beginActivity: beginActivity, fault: transactionFault, didStabilize: { [weak self] snapshot in
			self?.publishCommittedSnapshot(snapshot)
		})
	}()

	/// Subscribe before prepareForAccess() to receive the initial recovered read and later atomic commits.
	/// Intermediate Boutique writes intentionally do not escape through this stream.
	func committedSnapshots() -> AsyncStream<MedicationPersistenceSnapshot> {
		let id = UUID()
		return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
			snapshotObservers[id] = continuation
			continuation.onTermination = { [weak self] _ in
				Task { @MainActor [weak self] in self?.snapshotObservers.removeValue(forKey: id) }
			}
		}
	}

	private func publishCommittedSnapshot(_ snapshot: MedicationPersistenceSnapshot) {
		let appProfileData = defaults.data(forKey: UserDefaultsKeys.medicationSafetyProfiles)
		let sharedProfileData = sharedDefaults?.data(forKey: UserDefaultsKeys.medicationSafetyProfiles)
		latestCommittedState = CommittedState(snapshot: snapshot, legacySafetyProfileData: appProfileData ?? sharedProfileData)
		widgetRefreshObserver.receive(snapshot, profileData: sharedProfileData ?? appProfileData)
		for observer in snapshotObservers.values { observer.yield(snapshot) }
	}

	@discardableResult
	func prepareForAccess() async throws -> MedicationPersistenceSnapshot { try await transactions.read() }

	func recoverAndMigrateLegacy(_ migration: () async throws -> Void) async throws {
		try await transactions.withRecoveredStorage(migration)
	}

	func saveMigratedMedication(_ medication: ANMedicationConcept) async throws {
		try await transactions.perform { snapshot in
			guard let index = snapshot.medications.firstIndex(where: { $0.id == medication.id }) else { throw PersistenceTransactionError.recordUnavailable }
			if snapshot.medications[index].minimumHoursBetweenDoses == nil { snapshot.medications[index].minimumHoursBetweenDoses = medication.minimumHoursBetweenDoses }
			if snapshot.medications[index].maximumDailyDoseAmount == nil { snapshot.medications[index].maximumDailyDoseAmount = medication.maximumDailyDoseAmount }
		}
	}

	func updateQuantity(medicationID: UUID, quantity: Double) async throws {
		guard quantity.isFinite, quantity >= 0 else { throw PersistenceTransactionError.invalidDose }
		try await transactions.perform { snapshot in
			guard let index = snapshot.medications.firstIndex(where: { $0.id == medicationID }) else { throw PersistenceTransactionError.recordUnavailable }
			var updated = snapshot.medications[index]
			updated.quantity = quantity
			snapshot.replaceMedication(updated, at: index)
		}
		await refreshDoseAvailability()
	}

	public func recordDose(_ event: ANEventConcept, shouldRecordForReview: Bool = true) async throws {
		_ = try await recordDose(shouldRecordForReview: shouldRecordForReview, makeEvent: { _ in event })
	}

	/// Resolve notification targets and guidance under the same lock as dose/stock mutation.
	@discardableResult
	func recordDose(shouldRecordForReview: Bool, makeEvent: (MedicationPersistenceSnapshot) throws -> ANEventConcept) async throws -> ANEventConcept {
		guard let event = try await persistDose(shouldRecordForReview: shouldRecordForReview, makeEvent: makeEvent) else {
			throw PersistenceTransactionError.invalidDose
		}
		return event
	}

	func recordWatchDose(eventID: UUID?, makeEvent: (MedicationPersistenceSnapshot) throws -> ANEventConcept) async throws {
		_ = try await persistDose(shouldRecordForReview: true, watchEventID: eventID, makeEvent: makeEvent)
	}

	private func persistDose(shouldRecordForReview: Bool, watchEventID: UUID? = nil,
		makeEvent: (MedicationPersistenceSnapshot) throws -> ANEventConcept) async throws -> ANEventConcept? {
		if !isTestStore {
			AppReviewManager.shared.noteDoseActivity()
			try await MedicationDoseLimitMigration().migrate(dataStore: self)
		}
		var insertedNewDose = false
		var savedEvent: ANEventConcept?
		var updatedWatchReceipts: [String]?
		let didSave = try await transactions.perform(
			changeWithPreferenceKeys: { snapshot in
				var preferenceKeys = Set<String>()
				if let watchEventID {
					let receipts = defaults.stringArray(forKey: UserDefaultsKeys.acknowledgedWatchDoseEventIDs) ?? []
					if receipts.contains(watchEventID.uuidString) {
						// A previously acknowledged dose removed from history is a no-op.
						// Live matches still go through the caller's payload validation.
						guard snapshot.events.contains(where: { $0.id == watchEventID }) else { return [:] }
					} else {
						updatedWatchReceipts = receipts + [watchEventID.uuidString]
						preferenceKeys.insert(UserDefaultsKeys.acknowledgedWatchDoseEventIDs)
					}
				}
				let event = try makeEvent(snapshot)
				guard watchEventID == nil || watchEventID == event.id else { throw PersistenceTransactionError.invalidDose }
				savedEvent = event
				insertedNewDose = !snapshot.events.contains { $0.id == event.id }
				try snapshot.recordDose(event)
				if let committed = snapshot.events.last(where: { $0.id == event.id }),
					committed.friendlyDoseConversion != nil {
					savedEvent = committed
				}
				if insertedNewDose { preferenceKeys.insert(UserDefaultsKeys.lastLoggedDoseEventIDs) }
				return preferenceKeys.isEmpty ? [:] : ["application": preferenceKeys]
			}, applyPreferences: { snapshot in
				// The journal restores recording order with the records if commit fails.
				// Replaying an older operation must never change recording recency.
				if insertedNewDose, let event = savedEvent {
					let validIDs = Set(snapshot.events.map { $0.id.uuidString })
					let previous = defaults.stringArray(forKey: UserDefaultsKeys.lastLoggedDoseEventIDs) ?? []
					let order = [event.id.uuidString] + previous.filter { $0 != event.id.uuidString && validIDs.contains($0) }
					defaults.set(order, forKey: UserDefaultsKeys.lastLoggedDoseEventIDs)
				}
				if let updatedWatchReceipts {
					defaults.set(updatedWatchReceipts, forKey: UserDefaultsKeys.acknowledgedWatchDoseEventIDs)
				}
			})
		guard let event = savedEvent else { return nil }
		// A successful retry can finish notification cleanup interrupted after the original commit.
		if event.eventType == .doseTaken, let medicationID = event.medication?.id {
			await reminderAcknowledgement(medicationID)
		}
		guard didSave, insertedNewDose else { return event }
		await refreshDoseAvailability()
		if !isTestStore {
			if shouldRecordForReview { AppReviewManager.shared.recordMedicationEvent() }
			AutomaticBackupManager.shared.triggerBackup()
		}
		return event
	}

	public func updateEvent(_ event: ANEventConcept) async throws {
		try await transactions.perform { try $0.updateEvent(event) }
		await refreshDoseAvailability()
	}

	/// Applies a partial edit to the current event inside the same transaction as its stock adjustment.
	func editEvent(id: UUID, _ edit: (inout ANEventConcept) throws -> Void) async throws {
		try await transactions.perform { try $0.editEvent(id: id, edit) }
		await refreshDoseAvailability()
	}

	public func deleteEvents(ids: Set<UUID>) async throws {
		try await transactions.perform { $0.deleteEvents(ids: ids) }
		await refreshDoseAvailability()
	}

	/// History deletion must still match the records that were shown to the user.
	func deleteEvents(matching expected: [ANEventConcept]) async throws {
		let ids = Set(expected.map(\.id))
		try await transactions.perform { snapshot in
			let current = snapshot.events.filter { ids.contains($0.id) }
			guard Set(current) == Set(expected) else { throw PersistenceTransactionError.recordUnavailable }
			snapshot.deleteEvents(ids: ids)
		}
		await refreshDoseAvailability()
	}

	private func refreshDoseAvailability() async {
		// Isolated test stores never schedule device notifications.
		guard !isTestStore else { return }
		do {
			try await MedicationDoseLimitMigration().migrate(dataStore: self)
			try await NotificationManager.shared.startAvailabilityObservation(dataStore: self)
			await NotificationManager.shared.refreshAvailabilityNotifications()
		} catch {
			logger.logPrivacySafeError("Unable to refresh dose availability", error: error)
		}
	}

    // MARK: - Medication Operations

    func medicationLabel(for id: UUID) -> MedicationLabelDetails? {
		latestCommittedState?.snapshot.medicationLabels?[id]
	}

	public func addMedication(_ med: ANMedicationConcept, label: MedicationLabelDetails? = nil) async throws {
        logger.logMedicationOperation("Adding", id: med.id)
        do {
            try await transactions.perform { snapshot in
				if let index = snapshot.medications.firstIndex(where: { $0.id == med.id }) { snapshot.replaceMedication(med, at: index) }
				else { snapshot.medications.append(med) }
				try snapshot.setLabel(label, for: med.id)
			}
			await refreshDoseAvailability()
            logger.logMedicationOperation("Successfully added to local storage", id: med.id)
        } catch {
            logger.logPrivacySafeError("Failed to add medication record", error: error)
            throw error
        }
    }

    public func updateMedication(_ med: ANMedicationConcept, original: ANMedicationConcept? = nil, label: MedicationLabelDetails? = nil) async throws {
		if !isTestStore { try await MedicationDoseLimitMigration().migrate(dataStore: self) }
        logger.logMedicationOperation("Updating", id: med.id)
        do {
            // Boutique replaces items with matching cache identifiers in place.
            try await transactions.perform { snapshot in
				if let index = snapshot.medications.firstIndex(where: { $0.id == med.id }) {
					var updated = med
					if let original, original.id == med.id, original.quantity == med.quantity {
						updated.quantity = snapshot.medications[index].quantity
					}
					snapshot.replaceMedication(updated, at: index)
				} else if original == nil { snapshot.medications.append(med) }
				else { throw PersistenceTransactionError.recordUnavailable }
				try snapshot.setLabel(label, for: med.id)
			}
			await refreshDoseAvailability()
            logger.logMedicationOperation("Successfully updated in local storage", id: med.id)
        } catch {
            logger.logPrivacySafeError("Failed to update medication record", error: error)
            throw error
        }
    }

    public func deleteMedication(_ med: ANMedicationConcept) async throws {
		if !isTestStore { try await MedicationDoseLimitMigration().migrate(dataStore: self) }
        logger.logMedicationOperation("Deleting", id: med.id)
        do {
			let associatedEvents = events.filter { $0.medication?.id == med.id }
			try await transactions.perform { snapshot in
				snapshot.events.removeAll { $0.medication?.id == med.id }
				snapshot.medications.removeAll { $0.id == med.id }
			}
			await notificationCleanup([med.id])
			await refreshDoseAvailability()

            // Clear the deleted medication ID from AppStorage selections to prevent crashes
            let deletedIDString = med.id.uuidString

            // Clear from history view selection
            if defaults.string(forKey: UserDefaultsKeys.historySelectedMedicationID) == deletedIDString {
                defaults.removeObject(forKey: UserDefaultsKeys.historySelectedMedicationID)
                logger.info("Cleared deleted medication from history selection")
            }

            // Clear from trends view selection
            if defaults.string(forKey: UserDefaultsKeys.trendsSelectedMedicationID) == deletedIDString {
                defaults.removeObject(forKey: UserDefaultsKeys.trendsSelectedMedicationID)
                logger.info("Cleared deleted medication from trends selection")
            }

            // Clear from medication order array
            if var order = defaults.storedMedicationOrder {
                order.removeAll { $0 == deletedIDString }
                defaults.setMedicationOrder(order)
                logger.info("Removed deleted medication from order array")
            }

            // Clear from navigation manager if it matches
            if navigationManager.historyTargetMedicationID == deletedIDString {
                navigationManager.historyTargetMedicationID = nil
                logger.info("Cleared deleted medication from navigation target")
            }

            // Synchronize UserDefaults to ensure changes are persisted


            logger.logMedicationOperation("Successfully deleted", id: med.id, details: "\(associatedEvents.count) associated events")
        } catch {
            logger.logPrivacySafeError("Failed to delete medication record", error: error)
            throw error
        }
    }

    // MARK: - Events

    public func addEvent(_ event: ANEventConcept, shouldRecordForReview: Bool = true) async throws {
		if !isTestStore && event.eventType == .doseTaken { AppReviewManager.shared.noteDoseActivity() }
        let eventCountBefore = events.count
        logger.logEventOperation("Adding", eventType: event.eventType.rawValue, medicationId: event.medication?.id)
        logger.info("Adding event details: eventCountBefore=\(eventCountBefore), shouldRecordForReview=\(shouldRecordForReview)")
        do {
            try await transactions.perform { snapshot in
				if let index = snapshot.events.firstIndex(where: { $0.id == event.id }) { snapshot.events[index] = event }
				else { snapshot.events.append(event) }
			}
			await refreshDoseAvailability()
            logger.info("Successfully added event to local storage: eventCountBefore=\(eventCountBefore), eventCountAfter=\(events.count)")

            // Track medication event for review eligibility (skip for quick log)
            if shouldRecordForReview && !isTestStore {
                await MainActor.run {
                    AppReviewManager.shared.recordMedicationEvent()
                }
            }

            // Trigger automatic backup (debounced)
			if !isTestStore { AutomaticBackupManager.shared.triggerBackup() }
        } catch {
            logger.logPrivacySafeError("Failed to add event record", error: error)
            throw error
        }
    }

    // MARK: - Data Management

    /// Export app settings from UserDefaults
    /// - Returns: AppSettings object with current settings
    private func exportSettings() -> AppSettings {
        logger.debug("Exporting app settings")
        return AppSettings(from: defaults, sharedDefaults: sharedDefaults)
    }

    /// Export all data as JSON
    public func exportDataAsJSON(redactNames: Bool = false, redactNotes: Bool = false, includeSettings: Bool = false) async throws -> Data {
		let snapshot = try await prepareForAccess()
        let startTime = Date()
        logger.info("Starting data export (redactNames: \(redactNames), redactNotes: \(redactNotes), includeSettings: \(includeSettings))")

        // Count items before processing
        let medicationCount = snapshot.medications.count
        let eventCount = snapshot.events.count
        logger.debug("Source data: \(medicationCount) medications, \(eventCount) events")

        // Redact medication names if requested
        let exportMedications = redactNames ? snapshot.medications.map { medication in
            var redacted = medication
            redacted.clinicalName = "[REDACTED]"
            redacted.nickname = medication.nickname != nil ? "[REDACTED]" : nil
			redacted.dailySchedule = nil
			redacted.friendlyDoseConversion = medication.redacted().friendlyDoseConversion
            return redacted
        } : snapshot.medications

        // Handle event redaction - redact medication names and/or notes as requested
        var notesRedactedCount = 0
        let exportEvents = snapshot.events.map { event in
            var modifiedEvent = event

            // Redact medication names if requested (uses built-in redacted() for medication)
            if redactNames {
                modifiedEvent = event.redacted()
            }

            // Additionally redact notes if requested
            if redactNotes, event.note != nil {
                modifiedEvent.note = nil
                notesRedactedCount += 1
            }

            return modifiedEvent
        }

        // Log redaction statistics
        if redactNames || redactNotes {
            let redactedMedCount = redactNames ? medicationCount : 0
            logger.debug("Redaction applied: \(redactedMedCount) medication names, \(notesRedactedCount) notes")
        }

        // Export settings if requested
        var exportedSettings: AppSettings? = includeSettings ? exportSettings() : nil
		if redactNames {
			exportedSettings?.recentMedicationSearches = nil
		}
        if let settings = exportedSettings {
            logger.info("Including app settings in export: \(settings.settingsCategories.joined(separator: ", "))")
        }

        guard let labels = snapshot.medicationLabels else { throw PersistenceTransactionError.storageUnavailable }
		let exportData = DataExport(
            medications: exportMedications,
            events: exportEvents,
            exportDate: Date(),
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown",
            dataVersion: "1.0",
            settings: exportedSettings,
			stockExcludedEventIDs: snapshot.stockExcludedEventIDs.isEmpty ? nil : snapshot.stockExcludedEventIDs.sorted { $0.uuidString < $1.uuidString },
			medicationLabels: redactNames || redactNotes || labels.isEmpty ? nil : labels
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted

        do {
            let data = try encoder.encode(exportData)
            let duration = Date().timeIntervalSince(startTime)

            // Use enhanced privacy-safe logging
            logger.logExportOperation(
                medicationCount: medicationCount,
                eventCount: eventCount,
                includeSettings: includeSettings,
                redactedMedications: redactNames ? medicationCount : 0,
                redactedNotes: notesRedactedCount,
                fileSize: data.count
            )

            logger.info(String(format: "Export completed in %.2fs", duration))
            return data
        } catch {
            logger.logPrivacySafeError("Failed to export data", error: error)
            throw error
        }
    }

    /// Import app settings to UserDefaults
    /// - Parameter settings: AppSettings to apply
    /// - Parameter defaults: UserDefaults instance to write to
    private func importSettings(_ settings: AppSettings, to defaults: UserDefaults = .standard) {
        logger.info("Importing app settings: \(settings.settingsCategories.joined(separator: ", "))")

        // Get valid medication IDs after import
        let validMedicationIDs = Set(medications.map { $0.id.uuidString })

        // Apply settings with validation
        settings.apply(to: defaults, validateMedicationIDs: { validMedicationIDs })

        logger.info("App settings imported successfully")
    }

    /// Import data from JSON, with options for merge or replace
    public func importDataFromJSON(_ data: Data, mergeExisting: Bool = false, applySettings: Bool = false) async throws {
        let startTime = Date()
        let fileSizeFormatted = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        logger.info("Starting data import (merge: \(mergeExisting), applySettings: \(applySettings), size: \(fileSizeFormatted))")

		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		let imported: DataExport
		do { imported = try decoder.decode(DataExport.self, from: data) }
		catch { throw DataImportError.invalidFormat }
		let importedExcludedIDs = Set(imported.stockExcludedEventIDs ?? [])
		let importedLabels = imported.medicationLabels ?? [:]
		guard Set(importedLabels.keys).isSubset(of: Set(imported.medications.map(\.id))),
			importedLabels.values.allSatisfy(\.isValid) else { throw DataImportError.invalidFormat }
		guard !Self.hasConflictingRecordIDs(imported.medications), !Self.hasConflictingRecordIDs(imported.events),
			importedExcludedIDs.isSubset(of: Set(imported.events.lazy.filter { $0.eventType == .doseTaken }.map(\.id))) else {
			throw DataImportError.invalidFormat
		}
		if !isTestStore { try await MedicationDoseLimitMigration().migrate(dataStore: self) }
		var domains: [String: Set<String>] = [:]
		if applySettings, let settings = imported.settings {
			domains["application"] = settings.importedPreferenceKeys
			if sharedDefaults != nil, settings.medicationSafetyProfiles != nil { domains["shared"] = [UserDefaultsKeys.medicationSafetyProfiles] }
		}
		var removedMedicationIDs: Set<UUID> = []
		try await transactions.perform(preferenceKeys: domains, change: { snapshot in
			let priorIDs = Set(snapshot.medications.map(\.id))
			var medications = mergeExisting ? snapshot.medications : []
			for medication in imported.medications {
				if let index = medications.firstIndex(where: { $0.id == medication.id }) {
					if !mergeExisting { medications[index] = medication }
				} else { medications.append(medication) }
			}
			var events = mergeExisting ? snapshot.events : []
			var stockExcludedEventIDs = mergeExisting ? snapshot.stockExcludedEventIDs : []
			for var event in imported.events {
				if let reference = event.medication {
					guard let resolved = resolveMedicationReference(reference, in: medications) else { throw DataImportError.invalidFormat }
					if resolved.id != reference.id {
						var rebound = resolved
						rebound.prescribedUnit = reference.prescribedUnit
						rebound.quantity = reference.quantity
						event.medication = rebound
					}
				}
				if let index = events.firstIndex(where: { $0.id == event.id }) {
					if mergeExisting { continue }
					events[index] = event
				} else {
					events.append(event)
				}
				// Merging History into existing stock does not deduct those doses.
				if importedExcludedIDs.contains(event.id) ||
					(mergeExisting && event.eventType == .doseTaken && event.medication.map { priorIDs.contains($0.id) } == true) {
					stockExcludedEventIDs.insert(event.id)
				}
			}
			removedMedicationIDs = priorIDs.subtracting(medications.map(\.id))
			guard var labels = snapshot.medicationLabels else { throw PersistenceTransactionError.storageUnavailable }
			if !mergeExisting { labels = [:] }
			for (id, label) in importedLabels where !mergeExisting || !priorIDs.contains(id) { labels[id] = label }
			snapshot = MedicationPersistenceSnapshot(medications: medications, events: events,
				stockExcludedEventIDs: stockExcludedEventIDs, medicationLabels: labels)
		}, applyPreferences: { snapshot in
			if applySettings, let settings = imported.settings {
				settings.apply(to: defaults, sharedDefaults: sharedDefaults, validateMedicationIDs: { Set(snapshot.medications.map { $0.id.uuidString }) })
			}
		})
		await notificationCleanup(removedMedicationIDs)
		await refreshDoseAvailability()
		logger.info("Import committed successfully in \(Date().timeIntervalSince(startTime))s")
	}

	/// Identical entries can collapse, while conflicting versions have no unambiguous value to restore.
	private static func hasConflictingRecordIDs<Record: Equatable & Identifiable>(_ records: [Record]) -> Bool {
		var byID: [Record.ID: Record] = [:]
		for record in records {
			if let prior = byID.updateValue(record, forKey: record.id), prior != record { return true }
		}
		return false
	}

	private func resolveMedicationReference(_ reference: ANMedicationConcept, in medications: [ANMedicationConcept]) -> ANMedicationConcept? {
		if let exact = medications.first(where: { $0.id == reference.id }) { return exact }
		let matches = medications.filter { $0.clinicalName == reference.clinicalName && $0.nickname == reference.nickname }
		return matches.count == 1 ? matches.first : nil
	}

    /// Clear only user data (medications and events)
    public func clearUserData() async throws {
        logger.warning("Clearing user data (medications and events)")
        do {
			var removedMedicationIDs: Set<UUID> = []
			try await transactions.perform { snapshot in
				removedMedicationIDs = Set(snapshot.medications.map(\.id))
				snapshot.medications = []
				snapshot.events = []
			}
			await notificationCleanup(removedMedicationIDs)
			await refreshDoseAvailability()
            logger.info("Successfully cleared all user data")
        } catch {
            logger.logPrivacySafeError("Failed to clear user data", error: error)
            throw error
        }
    }

	@MainActor
	static func resetAppSettings(
		defaults: UserDefaults = .standard,
		sharedDefaults: UserDefaults? = UserDefaults(suiteName: StorageConstants.appGroupIdentifier),
		navigationManager: NavigationManager = .shared
	) {
		for key in UserDefaultsKeys.keysToRemove {
			defaults.removeObject(forKey: key)
		}

		for (key, value) in UserDefaultsKeys.defaultValues {
			defaults.set(value, forKey: key)
		}

		// Medication safety profiles are mirrored for widget access, so reset must
		// clear the shared copy as well or the value will rehydrate on next read.
		sharedDefaults?.removeObject(forKey: UserDefaultsKeys.medicationSafetyProfiles)

		navigationManager.clearHistoryNavigation()
	}

	/// Reset only app settings and user preferences to defaults
	public func resetAppSettings() async {
		logger.warning("Resetting app settings to defaults")
		await MainActor.run {
			Self.resetAppSettings(defaults: defaults, sharedDefaults: sharedDefaults, navigationManager: navigationManager)
			reloadWidgets()
			logger.info("Successfully reset all app settings to defaults")
		}
	}

    /// Clear all data from both stores and reset all user preferences
    public func clearAllData() async throws {
        logger.warning("Clearing all data and resetting user preferences")
        do {
            try await clearUserData()
            await resetAppSettings()
            logger.info("Successfully cleared all data and reset preferences")
        } catch {
            logger.logPrivacySafeError("Failed to clear data", error: error)
            throw error
        }
    }

    // MARK: - Initialization Diagnostics

    /// Logs detailed diagnostics during DataStore initialization
    private func logInitializationDiagnostics(containerURL: URL) {
        logger.info("=== DataStore Initialization Diagnostics ===")

        let fileManager = FileManager.default

        // Database file paths (using centralized StorageConstants to prevent path drift)
        let medicationsDBPath = containerURL.appendingPathComponent(StorageConstants.medicationsDBPath)
        let eventsDBPath = containerURL.appendingPathComponent(StorageConstants.eventsDBPath)

        logger.info("Database paths resolved")

        // Check file existence and sizes
        logFileInfo(at: medicationsDBPath, name: "Medications DB")
        logFileInfo(at: eventsDBPath, name: "Events DB")

        // Check for WAL/SHM files
        checkForWALFiles(basePath: medicationsDBPath.path, name: "Medications")
        checkForWALFiles(basePath: eventsDBPath.path, name: "Events")

        // Available disk space
        if let volumeURL = try? fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) {
            if let resourceValues = try? volumeURL.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
               let availableCapacity = resourceValues.volumeAvailableCapacity {
                let capacityMB = Double(availableCapacity) / 1_048_576 // Convert to MB
                logger.info("Available disk space: \(String(format: "%.2f", capacityMB)) MB")

                if capacityMB < 50 {
                    logger.warning("⚠️ Low disk space: \(String(format: "%.2f", capacityMB)) MB (minimum 50 MB recommended)")
                }
            }
        }

        // Test write permissions
        let testFile = containerURL.appendingPathComponent(".datastore_write_test")
        do {
            try "test".write(to: testFile, atomically: true, encoding: .utf8)
            try? fileManager.removeItem(at: testFile)
            logger.info("✅ App Group container is writable")
        } catch {
            logger.logPrivacySafeError("❌ App Group container is NOT writable", error: error)
        }

        // List directory contents
        if let contents = try? fileManager.contentsOfDirectory(atPath: containerURL.path) {
            logger.info("App Group contents count: \(contents.count) item(s)")
        }

        logger.info("=== End Initialization Diagnostics ===")
    }

    /// Logs file information (existence, size, permissions)
    private func logFileInfo(at url: URL, name: String) {
        let fileManager = FileManager.default
        let exists = fileManager.fileExists(atPath: url.path)

        if exists {
            if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
               let size = attributes[.size] as? Int64 {
                let sizeMB = Double(size) / 1_048_576
                logger.info("  \(name): EXISTS (size: \(String(format: "%.2f", sizeMB)) MB)")
            } else {
                logger.info("  \(name): EXISTS (size unknown)")
            }
        } else {
            logger.info("  \(name): DOES NOT EXIST (will be created)")
        }
    }

    /// Checks for and logs WAL (Write-Ahead Log) and SHM (Shared Memory) files
    private func checkForWALFiles(basePath: String, name: String) {
        let fileManager = FileManager.default
        let walPath = "\(basePath)-wal"
        let shmPath = "\(basePath)-shm"

        let walExists = fileManager.fileExists(atPath: walPath)
        let shmExists = fileManager.fileExists(atPath: shmPath)

        if walExists || shmExists {
            logger.info("  \(name) SQLite WAL files:")
            if walExists {
                if let attributes = try? fileManager.attributesOfItem(atPath: walPath),
                   let size = attributes[.size] as? Int64 {
                    logger.info("    - WAL: \(size) bytes")
                }
            }
            if shmExists {
                logger.info("    - SHM: present")
            }
        }
    }
}

/// Structure for data export/import
struct DataExport: Codable {
    let medications: [ANMedicationConcept]
    let events: [ANEventConcept]
    let exportDate: Date
    let appVersion: String
    let dataVersion: String?
    let settings: AppSettings? // Optional app settings for import/export
	var stockExcludedEventIDs: [UUID]? = nil
	var medicationLabels: [UUID: MedicationLabelDetails]? = nil
}

/// Errors for data import/export operations
public enum DataImportError: LocalizedError {
    case invalidFormat
    case versionMismatch(expected: String, actual: String)
    case partialImport(imported: Int, failed: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return String(localized: "The import file format is invalid or corrupted")
        case let .versionMismatch(expected, actual):
            return String(localized: "Data version mismatch: expected \(expected), got \(actual)")
        case let .partialImport(imported, failed):
            return String(localized: "Partial import: \(imported) items imported, \(failed) failed")
        }
    }
}
