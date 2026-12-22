import ANModelKit
import Foundation
import UserNotifications

/// Only the medication and plan IDs are kept in device preferences. All times come from committed plans.
struct DailyScheduleOptIns {
	let defaults: UserDefaults
	private let key = UserDefaultsKeys.dailyScheduleReminderIDs

	var entries: [String: String]? {
		guard defaults.object(forKey: key) != nil else { return [:] }
		return defaults.dictionary(forKey: key) as? [String: String]
	}

	func contains(_ medication: ANMedicationConcept) -> Bool {
		guard let plan = medication.dailySchedule else { return false }
		return entries?[medication.id.uuidString] == plan.id.uuidString
	}

	@discardableResult
	func replace(_ values: [String: String]) -> Bool {
		guard let current = entries else { return false }
		if current == values { return true }
		if values.isEmpty { defaults.removeObject(forKey: key) }
		else { defaults.set(values, forKey: key) }
		return entries == values
	}
}

struct DailyScheduleReminder: Equatable, Sendable {
	static let category = "DAILY_SCHEDULE_REMINDER"
	static var title: String { String(localized: "Medication schedule") }
	static var body: String { String(localized: "Review your scheduled dose and recent logs.") }

	struct Inventory: Equatable {
		let name: String
		let schedule: ANDailyMedicationSchedule?
		let archived: Bool

		init(_ medication: ANMedicationConcept) {
			name = medication.displayName
			schedule = medication.dailySchedule
			archived = medication.isArchived
		}
	}

	let medicationID: UUID
	let planID: UUID
	let slotID: UUID
	let minute: Int

	var identifier: String {
		["daily", medicationID.uuidString, planID.uuidString, slotID.uuidString, String(minute)].joined(separator: "|")
	}

	init(medicationID: UUID, planID: UUID, slot: ANDailyMedicationSchedule.Slot) {
		self.medicationID = medicationID
		self.planID = planID
		slotID = slot.id
		minute = slot.minuteOfDay
	}

	init?(identifier: String) {
		let parts = identifier.split(separator: "|", omittingEmptySubsequences: false)
		guard parts.count == 5, parts[0] == "daily", let medicationID = UUID(uuidString: String(parts[1])),
			let planID = UUID(uuidString: String(parts[2])), let slotID = UUID(uuidString: String(parts[3])),
			let minute = Int(parts[4]), (0..<1440).contains(minute) else { return nil }
		self.medicationID = medicationID
		self.planID = planID
		self.slotID = slotID
		self.minute = minute
	}

	func slot(in medication: ANMedicationConcept) -> ANDailyMedicationSchedule.Slot? {
		guard medication.id == medicationID, !medication.isArchived,
			let plan = medication.dailySchedule, plan.id == planID else { return nil }
		return plan.slots.first { $0.id == slotID && $0.minuteOfDay == minute }
	}

	func request(name: String?, urgent: Bool) -> UNNotificationRequest {
		let content = UNMutableNotificationContent()
		content.categoryIdentifier = Self.category
		content.title = name ?? Self.title
		content.body = Self.body
		content.userInfo = [MedicationReminderRequest.medicationIDKey: medicationID.uuidString]
		content.sound = .default
		content.interruptionLevel = urgent ? .timeSensitive : .active
		let components = DateComponents(hour: minute / 60, minute: minute % 60)
		return UNNotificationRequest(identifier: identifier, content: content,
			trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true))
	}

	func overlaps(_ manual: UNNotificationRequest) -> Bool {
		guard let identity = MedicationReminderRequest.identity(for: manual) else { return false }
		return identity.medicationID == medicationID && identity.repeats && identity.weekday == nil &&
			identity.hour == minute / 60 && identity.minute == minute % 60
	}

	static func matches(_ request: UNNotificationRequest, expected: UNNotificationRequest) -> Bool {
		guard let clock = request.trigger as? UNCalendarNotificationTrigger, clock.repeats else { return false }
		return request.identifier == expected.identifier && request.content.categoryIdentifier == category &&
			request.content.title == expected.content.title && request.content.body == expected.content.body &&
			request.content.subtitle.isEmpty && request.content.interruptionLevel == expected.content.interruptionLevel &&
			(request.content.userInfo[MedicationReminderRequest.medicationIDKey] as? String) ==
				(expected.content.userInfo[MedicationReminderRequest.medicationIDKey] as? String) &&
			clock.dateComponents == (expected.trigger as? UNCalendarNotificationTrigger)?.dateComponents
	}
}
