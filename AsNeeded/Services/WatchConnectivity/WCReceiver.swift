import ANModelKit
import Boutique
import DHLoggingKit
import Foundation
import WatchConnectivity

// MARK: - Watch Message Data Types

/// Sendable wrapper for watch messages to enable safe concurrency
struct SendableMessage: Sendable {
    let getMedications: Bool
    let logDoseData: LogDoseData?
    let quantityUpdateData: QuantityUpdateData?

    init(from message: [String: Any]) {
        getMedications = message[SharedPlatformContracts.WatchMessage.getMedications] != nil

        if let logDose = message[SharedPlatformContracts.WatchMessage.logDose] as? [String: Any] {
            logDoseData = LogDoseData(from: logDose)
        } else {
            logDoseData = nil
        }

        if let quantityUpdate = message[SharedPlatformContracts.WatchMessage.updateQuantity] as? [String: Any] {
            quantityUpdateData = QuantityUpdateData(from: quantityUpdate)
        } else {
            quantityUpdateData = nil
        }
    }
}

/// Data structure for dose logging from watch
struct LogDoseData: Sendable {
    let medicationId: String
    let doseAmount: Double
    let doseUnit: String
    let quantityConsumed: Double?
	let eventID: UUID?
	let date: Date?
	let friendlyDoseConversion: ANFriendlyDoseConversion?
	let expectsDoseSaveStatus: Bool
	private let invalidRetryMetadata: Bool

	var isValid: Bool {
		!invalidRetryMetadata && UUID(uuidString: medicationId) != nil &&
			ANUnitConcept(rawValue: doseUnit) != nil &&
			doseAmount.isFinite && doseAmount > 0 &&
			(quantityConsumed.map { $0.isFinite && $0 > 0 } ?? true)
	}

    init(from dict: [String: Any]) {
        medicationId = dict[SharedPlatformContracts.WatchMessage.medicationId] as? String ?? ""
        doseAmount = dict[SharedPlatformContracts.WatchMessage.doseAmount] as? Double ?? 0.0
        doseUnit = dict[SharedPlatformContracts.WatchMessage.doseUnit] as? String ?? ""
        quantityConsumed = dict[SharedPlatformContracts.WatchMessage.quantityConsumed] as? Double
		eventID = (dict[SharedPlatformContracts.WatchMessage.eventID] as? String).flatMap(UUID.init(uuidString:))
		date = dict[SharedPlatformContracts.WatchMessage.date] as? Date
		let conversionData = dict[SharedPlatformContracts.WatchMessage.friendlyDoseConversion] as? Data
		friendlyDoseConversion = conversionData.flatMap { try? JSONDecoder().decode(ANFriendlyDoseConversion.self, from: $0) }
		expectsDoseSaveStatus = dict[SharedPlatformContracts.WatchMessage.expectsDoseSaveStatus] as? Bool == true
		invalidRetryMetadata = (dict[SharedPlatformContracts.WatchMessage.friendlyDoseConversion] != nil &&
			(friendlyDoseConversion == nil || eventID == nil)) || (dict[SharedPlatformContracts.WatchMessage.eventID] != nil && eventID == nil) ||
			(dict[SharedPlatformContracts.WatchMessage.date] != nil && (date == nil || date?.timeIntervalSince1970.isFinite != true))
    }
}

/// Data structure for quantity updates from watch
struct QuantityUpdateData: Sendable {
    let medicationId: String
    let quantity: Double

	var isValid: Bool {
		UUID(uuidString: medicationId) != nil && quantity.isFinite && quantity >= 0
	}

    init(from dict: [String: Any]) {
        medicationId = dict[SharedPlatformContracts.WatchMessage.medicationId] as? String ?? ""
		quantity = dict[SharedPlatformContracts.WatchMessage.quantity] as? Double ?? .nan
    }
}

/// WatchConnectivity's reply callback may be retained until the main-actor save finishes.
private struct WatchMessageReply: @unchecked Sendable {
	let handler: ([String: Any]) -> Void
}

// MARK: - Watch Connectivity Receiver

@MainActor
final class WCReceiver: NSObject, ObservableObject {
    var session: WCSession
    private let logger = DHLogger.network

    @Published var isConnected = false

    // MARK: - Initialization

    override init() {
        session = WCSession.default
        super.init()

        if WCSession.isSupported() {
            session.delegate = self
            session.activate()
        }
    }

    // MARK: - Message Handling

    /// Handle messages from watch in a thread-safe manner
    private nonisolated func handleMessage(_ message: [String: Any], reply: WatchMessageReply? = nil) {
        let sendableMessage = SendableMessage(from: message)
        Task { @MainActor in
			let status = await self.processMessage(sendableMessage)
			let saved = status == .saved
			var payload: [String: Any] = [SharedPlatformContracts.WatchMessage.saved: saved]
			let dose = sendableMessage.logDoseData
			if let eventID = dose?.eventID, dose?.expectsDoseSaveStatus == true {
				payload[SharedPlatformContracts.WatchMessage.eventID] = eventID.uuidString
				payload[SharedPlatformContracts.WatchMessage.doseSaveStatus] = status.rawValue
			}
			if !saved { payload[SharedPlatformContracts.WatchMessage.saveFailed] = true }
			if let reply {
				reply.handler(payload)
			} else if payload[SharedPlatformContracts.WatchMessage.doseSaveStatus] != nil || (!saved && !sendableMessage.getMedications) {
				self.session.transferUserInfo(payload)
			}
			if status == .conversionChanged { await self.sendMedicationsToWatch() }
        }
    }

	private func processMessage(_ message: SendableMessage) async -> SharedPlatformContracts.WatchMessage.DoseSaveStatus {
		guard await ensureStorageReady() else { return .failed }
		do {
			try await MedicationDoseLimitMigration().migrate(dataStore: DataStore.shared)
			if message.getMedications {
				await sendMedicationsToWatch()
				return .saved
			}
			if let logDoseData = message.logDoseData {
				return try await handleDoseLogging(logDoseData) ? .saved : .failed
			}
			if let quantityUpdateData = message.quantityUpdateData {
				return try await handleQuantityUpdate(quantityUpdateData) ? .saved : .failed
			}
		} catch PersistenceTransactionError.conversionChanged {
			return .conversionChanged
		} catch {
			logger.logPrivacySafeError("Error handling watch message", error: error)
		}
		return .failed
	}

    // MARK: - Private Methods

	private func ensureStorageReady() async -> Bool {
		// WatchConnectivity can wake the app before the SwiftUI startup task.
		let coordinator = MigrationCoordinator.shared
		if !coordinator.isComplete { await coordinator.runMigrationIfNeeded(waitForRunningMigration: true) }
		return coordinator.isComplete
	}

    private func sendMedicationsToWatch() async {
		guard await ensureStorageReady() else { return }
		do {
			try await MedicationDoseLimitMigration().migrate(dataStore: DataStore.shared)
		} catch {
			logger.logPrivacySafeError("Unable to load medication dose limits for watch", error: error)
			return
		}
		let now = Date()
        let medications = DataStore.shared.medications
        let events = DataStore.shared.events
        let safetyProfileStore = MedicationSafetyProfileStore.shared
        let guidanceService = MedicationDoseGuidanceService()

        let medicationData = medications.map { medication -> [String: Any] in
            let profile = safetyProfileStore.profile(for: medication.id)
			let availability = guidanceService.availability(
				for: medication, at: now, events: events, profile: profile
			)
            let refillProjection = guidanceService.refillProjection(
                for: medication,
                events: events,
                profile: profile
            )

            var payload: [String: Any] = [
                SharedPlatformContracts.WatchMessage.id: medication.id.uuidString,
                SharedPlatformContracts.WatchMessage.displayName: medication.displayName,
                SharedPlatformContracts.WatchMessage.quantity: medication.quantity ?? 0.0,
                SharedPlatformContracts.WatchMessage.prescribedDoseAmount: medication.prescribedDoseAmount ?? 1.0,
                SharedPlatformContracts.WatchMessage.prescribedUnit: medication.prescribedUnit?.rawValue ?? ANUnitConcept.dose.rawValue,
                SharedPlatformContracts.WatchMessage.lowStock: refillProjection.lowStock,
                SharedPlatformContracts.WatchMessage.refillSoon: refillProjection.refillSoon,
            ]

			if let mapping = medication.friendlyDoseConversion,
				let unit = FriendlyDoseConversionService.storageUnit(for: mapping, prescribedUnit: medication.prescribedUnit,
					tracksUnspecifiedStock: medication.quantity != nil || medication.initialQuantity != nil),
				let encoded = try? JSONEncoder().encode(mapping) {
				payload[SharedPlatformContracts.WatchMessage.friendlyDoseConversion] = encoded
				payload[SharedPlatformContracts.WatchMessage.friendlyStoredUnit] = unit.rawValue
				payload[SharedPlatformContracts.WatchMessage.friendlyHasDefault] = medication.prescribedDoseAmount != nil
			}
			payload.merge(Self.availabilityFields(for: availability, at: now)) { _, availabilityValue in availabilityValue }

            return payload
        }

        if session.isReachable {
            logger.debug("Sending medications to watch: \(medications.count) medications")
            session.sendMessage([SharedPlatformContracts.WatchMessage.medications: medicationData], replyHandler: nil) { [weak self] error in
                self?.logger.logPrivacySafeError("Error sending medications to watch", error: error)
            }
        }
    }

	/// Wire fields retain unknown states instead of interpreting a missing date as clearance.
	static func availabilityFields(for availability: MedicationDoseGuidanceService.Availability, at date: Date) -> [String: Any] {
		guard let nextDate = availability.eligibleDate else {
			return [SharedPlatformContracts.WatchMessage.canTakeNow: false, SharedPlatformContracts.WatchMessage.statusMessage: availability.message, SharedPlatformContracts.WatchMessage.statusMessageKey: availability.messageKey]
		}
		return [
			SharedPlatformContracts.WatchMessage.canTakeNow: nextDate <= date,
			SharedPlatformContracts.WatchMessage.nextDoseDate: nextDate,
			SharedPlatformContracts.WatchMessage.statusMessageKey: nextDate > date ? "" : "Saved limits met based on logged doses. Follow your prescription and care instructions.",
			SharedPlatformContracts.WatchMessage.statusMessage: nextDate > date
				? String(localized: "Next saved window: \(nextDate.formatted(date: .abbreviated, time: .shortened)). Follow your prescription and care instructions.")
				: String(localized: "Saved limits met based on logged doses. Follow your prescription and care instructions.")
		]
	}

	/// Persist the decoded Watch request before the session can acknowledge it.
	static func recordDose(
		_ logDoseData: LogDoseData,
		in dataStore: DataStore,
		now: () -> Date = Date.init,
		migrate: (DataStore) async throws -> Void = { try await MedicationDoseLimitMigration().migrate(dataStore: $0) }
	) async throws -> Bool {
		try await dataStore.prepareForAccess()
		try await migrate(dataStore)
		guard logDoseData.isValid,
			let medicationId = UUID(uuidString: logDoseData.medicationId),
			let doseUnit = ANUnitConcept(rawValue: logDoseData.doseUnit) else {
			DHLogger.network.warning("Invalid dose logging data from watch")
			return false
		}

		let eventID = logDoseData.eventID ?? UUID()
		let date = logDoseData.date ?? now()
		do {
			try await dataStore.recordWatchDose(eventID: logDoseData.eventID) { snapshot in
				guard let medication = snapshot.medications.first(where: { $0.id == medicationId }) else {
					throw PersistenceTransactionError.recordUnavailable
				}
				if let existing = snapshot.events.first(where: { $0.id == eventID }) {
					guard existing.eventType == .doseTaken, existing.medication?.id == medicationId,
						existing.dose?.amount == logDoseData.doseAmount, existing.dose?.unit == doseUnit,
						logDoseData.date.map({ $0 == existing.date }) ?? true else {
						throw PersistenceTransactionError.invalidDose
					}
					if let requested = logDoseData.friendlyDoseConversion, existing.friendlyDoseConversion != requested {
						throw PersistenceTransactionError.invalidDose
					}
					// The wire ID identifies the event. Reuse its persisted dose ID as well.
					return existing
				}
				let dose = ANDoseConcept(amount: logDoseData.doseAmount, unit: doseUnit)
				return ANEventConcept(id: eventID, eventType: .doseTaken, medication: medication, dose: dose,
					date: date, friendlyDoseConversion: logDoseData.friendlyDoseConversion)
			}
		} catch PersistenceTransactionError.recordUnavailable {
			DHLogger.network.warning("Medication not found for dose logging")
			return false
		}
		return true
	}

	private func handleDoseLogging(_ logDoseData: LogDoseData) async throws -> Bool {
		guard try await Self.recordDose(logDoseData, in: .shared) else { return false }
		if logDoseData.expectsDoseSaveStatus {
			await sendMedicationsToWatch()
			return true
		}
        // Send confirmation back to watch
        if session.isReachable {
            logger.debug("Dose logged successfully, sending confirmation to watch")
            session.sendMessage([SharedPlatformContracts.WatchMessage.doseLogged: true], replyHandler: nil) { [weak self] error in
                self?.logger.logPrivacySafeError("Error sending dose confirmation to watch", error: error)
            }
		} else {
			session.transferUserInfo([SharedPlatformContracts.WatchMessage.doseLogged: true])
        }
		await sendMedicationsToWatch()
		return true
    }

    private func handleQuantityUpdate(_ quantityUpdateData: QuantityUpdateData) async throws -> Bool {
		try await MedicationDoseLimitMigration().migrate(dataStore: DataStore.shared)
		guard quantityUpdateData.isValid,
			  let medicationId = UUID(uuidString: quantityUpdateData.medicationId) else {
            logger.warning("Invalid quantity update data from watch")
            return false
        }

        // Find the medication
		try await DataStore.shared.updateQuantity(medicationID: medicationId, quantity: quantityUpdateData.quantity)

        // Send confirmation back to watch
        if session.isReachable {
            logger.debug("Quantity updated successfully, sending confirmation to watch")
            session.sendMessage([SharedPlatformContracts.WatchMessage.quantityUpdated: true], replyHandler: nil) { [weak self] error in
                self?.logger.logPrivacySafeError("Error sending quantity update confirmation to watch", error: error)
            }
		} else {
			session.transferUserInfo([SharedPlatformContracts.WatchMessage.quantityUpdated: true])
        }
		await sendMedicationsToWatch()
		return true
    }
}

// MARK: - WCSessionDelegate

extension WCReceiver: WCSessionDelegate {
    nonisolated func session(_: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            if let error = error {
                self.isConnected = false
                self.logger.logPrivacySafeError("WC Session activation failed", error: error)
            } else {
                self.isConnected = (activationState == .activated)
                self.logger.oslog.info("WC Session activated: \(String(describing: activationState), privacy: .public)")
            }
        }
    }

    nonisolated func sessionDidBecomeInactive(_: WCSession) {
        Task { @MainActor in
            self.logger.info("WC Session became inactive")
            self.isConnected = false
        }
    }

    nonisolated func sessionDidDeactivate(_: WCSession) {
        Task { @MainActor in
            self.logger.info("WC Session deactivated")
            self.isConnected = false
        }
    }

    nonisolated func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.logger.debug("Received message from watch")
        }
        handleMessage(message)
    }

    nonisolated func session(_: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            self.logger.debug("Received message from watch with reply handler")
        }
		handleMessage(message, reply: WatchMessageReply(handler: replyHandler))
    }

    nonisolated func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in
            self.logger.debug("Received user info from watch")
        }
        handleMessage(userInfo)
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isReachable = session.isReachable
        Task { @MainActor in
            self.isConnected = isReachable
            self.logger.oslog.info("Session reachability changed: \(isReachable, privacy: .public)")

            // If reachable and watch requested medications, send them
            if isReachable {
                await self.sendMedicationsToWatch()
            }
        }
    }
}
