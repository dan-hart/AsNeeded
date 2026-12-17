//
//  WCSender.swift
//  WristAsNeeded Watch App
//
//  Created by Dan Hart on 9/24/24.
//

import WatchConnectivity
import WatchKit

final class WCSender: NSObject, ObservableObject {
    var session: WCSession

    @Published var isConnected = false
    @Published var medications: [WatchMedication] = []
	@Published var hasLoadedMedications = false
	@Published var loadErrorMessage: String?
	@Published var actionMessage: String?
	@Published var isSendingAction = false
	@Published private(set) var doseResults: [UUID: SharedPlatformContracts.WatchMessage.DoseSaveStatus] = [:]
	private var pendingDoseIDs: Set<UUID> = []

	enum ActionOutcome {
		case saved
		case queued
		case failed
		case conversionChanged
	}

	/// A queued transfer is not a saved dose. Only the phone's persistence reply confirms saving.
	@MainActor
	func sendAction(key: String, value: Any) async -> ActionOutcome {
		guard !isSendingAction else { return .failed }
		guard session.activationState == .activated else {
			actionMessage = String(localized: "iPhone connection is starting. Try again shortly.")
			return .failed
		}
		var payload = value
		var doseID: UUID?
		if key == SharedPlatformContracts.WatchMessage.logDose, var dose = value as? [String: Any] {
			if dose[SharedPlatformContracts.WatchMessage.eventID] == nil { dose[SharedPlatformContracts.WatchMessage.eventID] = UUID().uuidString }
			if dose[SharedPlatformContracts.WatchMessage.date] == nil { dose[SharedPlatformContracts.WatchMessage.date] = Date() }
			if dose[SharedPlatformContracts.WatchMessage.friendlyDoseConversion] != nil {
				dose[SharedPlatformContracts.WatchMessage.expectsDoseSaveStatus] = true
				doseID = (dose[SharedPlatformContracts.WatchMessage.eventID] as? String).flatMap(UUID.init(uuidString:))
			}
			payload = dose
		}
		let message = [key: payload]
		guard session.isReachable else {
			if let doseID { pendingDoseIDs.insert(doseID) }
			session.transferUserInfo(message)
			actionMessage = key == SharedPlatformContracts.WatchMessage.logDose
				? String(localized: "Waiting to sync with iPhone. Don’t log this dose again.")
				: String(localized: "Quantity is waiting to sync with iPhone.")
			return .queued
		}
		isSendingAction = true
		actionMessage = String(localized: "Saving on iPhone…")
		let expectedID = doseID
		let status: SharedPlatformContracts.WatchMessage.DoseSaveStatus = await withCheckedContinuation { continuation in
			session.sendMessage(message, replyHandler: { reply in
				if let expectedID, let result = Self.doseResult(reply) {
					continuation.resume(returning: result.id == expectedID ? result.status : .failed)
				} else {
					continuation.resume(returning: reply[SharedPlatformContracts.WatchMessage.saved] as? Bool == true ? .saved : .failed)
				}
			}, errorHandler: { _ in
				continuation.resume(returning: .failed)
			})
		}
		isSendingAction = false
		return present(status)
	}

	private static func doseResult(_ message: [String: Any]) -> (id: UUID, status: SharedPlatformContracts.WatchMessage.DoseSaveStatus)? {
		guard let id = (message[SharedPlatformContracts.WatchMessage.eventID] as? String).flatMap(UUID.init(uuidString:)),
			let raw = message[SharedPlatformContracts.WatchMessage.doseSaveStatus] as? String,
			let status = SharedPlatformContracts.WatchMessage.DoseSaveStatus(rawValue: raw) else { return nil }
		return (id, status)
	}

	func consumeDoseResult(_ id: UUID) {
		doseResults.removeValue(forKey: id)
	}

	@discardableResult
	private func present(_ status: SharedPlatformContracts.WatchMessage.DoseSaveStatus) -> ActionOutcome {
		switch status {
		case .saved:
			actionMessage = String(localized: "Saved on iPhone.")
			return .saved
		case .conversionChanged:
			actionMessage = String(localized: "Dose not saved. The conversion changed. Refresh the medication and review the amount.")
			sendMessage(key: SharedPlatformContracts.WatchMessage.getMedications, value: true)
			return .conversionChanged
		case .failed:
			actionMessage = String(localized: "Couldn’t confirm saving. Check iPhone before trying again.")
			return .failed
		}
	}

    init(session: WCSession = .default) {
        self.session = session
        super.init()
        if WCSession.isSupported() {
            self.session.delegate = self
            session.activate()
        }
    }

    func sendMessage(key: String, value: Any) {
        // Try to send message even if not immediately reachable
        // The system will queue it and send when possible
        let messages: [String: Any] = [key: value]

        if session.isReachable {
            session.sendMessage(messages, replyHandler: nil) { error in
                print("Error sending message: \(error)")
				DispatchQueue.main.async {
					self.loadErrorMessage = String(localized: "Couldn’t load medications. Open AsNeeded on iPhone, then refresh.")
				}
            }
        } else {
            // Try to transfer user info when not reachable
            // This will be queued and delivered when the phone app opens
            session.transferUserInfo(messages)
            print("Session not reachable, queued message for later delivery")
        }
    }

    private func handleMessage(_ message: [String: Any]) {
        DispatchQueue.main.async {
            if let medicationsData = message[SharedPlatformContracts.WatchMessage.medications] as? [[String: Any]] {
                self.medications = medicationsData.map { WatchMedication(from: $0) }
				self.hasLoadedMedications = true
				self.loadErrorMessage = nil
            }

			if let result = Self.doseResult(message) {
				guard self.pendingDoseIDs.remove(result.id) != nil else { return }
				if self.doseResults.count >= 32, let discarded = self.doseResults.keys.first {
					self.doseResults.removeValue(forKey: discarded)
				}
				self.doseResults[result.id] = result.status
				self.present(result.status)
				return
			}

            // Handle confirmations from iPhone
            if let doseLogged = message[SharedPlatformContracts.WatchMessage.doseLogged] as? Bool, doseLogged {
                // Dose was successfully logged
                WKInterfaceDevice.current().play(.notification)
				self.actionMessage = String(localized: "Dose saved on iPhone.")
            }

            if let quantityUpdated = message[SharedPlatformContracts.WatchMessage.quantityUpdated] as? Bool, quantityUpdated {
                // Quantity was successfully updated
                print("Quantity updated successfully")
				self.actionMessage = String(localized: "Quantity saved on iPhone.")
            }
			if message[SharedPlatformContracts.WatchMessage.saveFailed] as? Bool == true {
				self.actionMessage = String(localized: "Couldn’t confirm saving. Check iPhone before trying again.")
			}
        }
    }
}

extension WCSender: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let error = error {
                self.isConnected = false
                print("WC Session activation failed: \(error)")
            } else {
                self.isConnected = (activationState == .activated && session.isReachable)
                print("WC Session activated: \(activationState), reachable: \(session.isReachable)")
            }
        }
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        handleMessage(message)
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handleMessage(message)
        replyHandler([SharedPlatformContracts.WatchMessage.received: true])
    }

    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        handleMessage(userInfo)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isConnected = session.isReachable
            print("Session reachability changed: \(session.isReachable)")
        }
    }
}
