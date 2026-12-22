import ANModelKit
@testable import AsNeeded
import Foundation
import Testing
import UserNotifications

@MainActor
struct DailyScheduleReminderTests {
	@MainActor
	private final class Device {
		let suite = "DailyScheduleReminderTests.\(UUID())"
		let defaults: UserDefaults
		var pending: [UNNotificationRequest] = []
		var delivered: [UNNotificationRequest] = []
		var status: UNAuthorizationStatus = .authorized
		var medication: ANMedicationConcept
		var deleted = false
		var failedSlot: UUID?
		var dropAdds = false
		var deleteOnAdd = false
		var adds = 0
		var failRead = false
		lazy var manager = makeManager()

		init() throws {
			defaults = try #require(UserDefaults(suiteName: suite))
			let plan = try #require(DailyScheduleDraft.parse(DailyScheduleTests.example)?.plan)
			medication = ANMedicationConcept(clinicalName: "Fictional A", dailySchedule: plan)
		}

		func makeManager() -> NotificationManager {
			let client = MedicationNotificationClient(
				notificationSettings: { [unowned self] in status },
				pendingRequests: { [unowned self] in pending },
				deliveredRequests: { [unowned self] in delivered },
				add: { [unowned self] request in
					adds += 1
					if let failedSlot, DailyScheduleReminder(identifier: request.identifier)?.slotID == failedSlot {
						throw Failure.unavailable
					}
					if deleteOnAdd { deleted = true }
					if dropAdds { return }
					pending.removeAll { $0.identifier == request.identifier }
					pending.append(request)
				},
				removePending: { [unowned self] ids in pending.removeAll { ids.contains($0.identifier) } },
				removeDelivered: { [unowned self] ids in delivered.removeAll { ids.contains($0.identifier) } }
			)
			return NotificationManager(notificationClient: client, defaults: defaults,
				medicationExists: { [unowned self] id in !deleted && id == medication.id },
				currentMedications: { [unowned self] in
					if failRead { throw Failure.unavailable }
					return deleted ? [] : [medication]
				})
		}

		func cleanUp() { defaults.removePersistentDomain(forName: suite) }

		func enable() async throws { try await manager.setScheduleEnabled(true, for: medication) }

		var managed: [UNNotificationRequest] { pending.filter { $0.content.categoryIdentifier == DailyScheduleReminder.category } }
		var active: Int? { manager.scheduleStatus[medication.id]?.active }
		var minutes: [Int] {
			managed.compactMap { request in
				guard let trigger = request.trigger as? UNCalendarNotificationTrigger, trigger.repeats,
					let hour = trigger.dateComponents.hour, let minute = trigger.dateComponents.minute,
					trigger.dateComponents.weekday == nil, trigger.dateComponents.day == nil else { return nil }
				return hour * 60 + minute
			}.sorted()
		}

		enum Failure: Error { case unavailable }
	}

	@Test func explicitOptInAndRestart() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty)
		try await device.enable()
		#expect(device.minutes == [480, 630, 750, 930, 1140])
		#expect(device.active == 5)
		#expect(Set(device.pending.map(\.identifier)).count == 5)
		#expect(device.managed.allSatisfy {
			$0.content.title == DailyScheduleReminder.title && $0.content.body == DailyScheduleReminder.body &&
				$0.content.userInfo.count == 1 && $0.content.interruptionLevel == .active
		})
		let restarted = device.makeManager()
		await restarted.reconcileScheduledReminders()
		#expect(device.adds == 5)
		device.pending.removeLast()
		await restarted.reconcileScheduledReminders()
		#expect(device.adds == 6 && device.pending.count == 5)
		try await restarted.setScheduleEnabled(false, for: device.medication)
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty)
		#expect(!device.manager.scheduleEnabled(for: device.medication))
	}

	@Test func editArchiveRemoveAndReplace() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		try await device.enable()
		let original = try #require(device.medication.dailySchedule)
		let first = try #require(original.slots.first)
		let changed = try #require(DailyPlan.Slot(id: first.id, minuteOfDay: 510, amount: 2))
		device.delivered = device.pending
		let updated = try #require(DailyPlan(id: original.id, unit: .milligram,
			dailyTotal: 5, slots: [changed] + original.slots.dropFirst(2)))
		device.medication.dailySchedule = updated
		await device.manager.reconcileScheduledReminders()
		#expect(device.minutes == [510, 750, 930, 1140])
		#expect(device.delivered.count == 3)
		#expect(device.adds == 6)
		device.medication.isArchived = true
		await device.manager.reconcileScheduledReminders()
		#expect(device.managed.isEmpty && device.delivered.isEmpty)
		device.medication.isArchived = false
		await device.manager.reconcileScheduledReminders()
		#expect(device.managed.count == 4)
		device.medication.dailySchedule = nil
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty)
		device.medication.dailySchedule = original
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty)
		try await device.enable()
		device.medication.dailySchedule = DailyPlan(unit: .milligram, dailyTotal: 5, slots: original.slots)
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty)
	}

	@Test func preservesManualReminders() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		let manual = MedicationReminderRequest.make(medication: device.medication, date: .now,
			isRecurring: true, repeatInterval: DateComponents(hour: 8, minute: 0), showMedicationNames: false)
		device.pending = [manual]
		try await device.enable()
		#expect(device.pending.count == 5)
		#expect(device.active == 4)
		#expect(device.manager.scheduleStatus[device.medication.id]?.conflicts == 1)
		#expect(await device.manager.getPendingReminders(for: device.medication).map(\.identifier) == [manual.identifier])
		await #expect(throws: NotificationManager.OperationError.self) {
			try await device.manager.scheduleReminder(for: device.medication, date: .now, isRecurring: true,
				repeatInterval: DateComponents(hour: 10, minute: 30))
		}
		try await device.manager.setScheduleEnabled(false, for: device.medication)
		#expect(device.pending.map(\.identifier) == [manual.identifier])
		try await device.enable()
		await device.manager.cancelSpecificReminder(withIdentifier: manual.identifier)
		#expect(device.active == 5)
		#expect(device.minutes == [480, 630, 750, 930, 1140])
	}

	@Test func permissionFailuresAndRetry() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		device.status = .denied
		await #expect(throws: NotificationManager.OperationError.self) { try await device.enable() }
		#expect(!device.manager.scheduleEnabled(for: device.medication))
		device.status = .authorized
		device.failedSlot = device.medication.dailySchedule?.slots.first?.id
		try await device.enable()
		#expect(device.active == 4)
		device.failedSlot = nil
		device.dropAdds = true
		await device.manager.reconcileScheduledReminders()
		#expect(device.active == 4)
		device.dropAdds = false
		await device.manager.reconcileScheduledReminders()
		#expect(device.active == 5)
		device.failRead = true
		await device.manager.reconcileScheduledReminders()
		#expect(device.managed.count == 5)
		device.failRead = false
		device.status = .denied
		await device.manager.reconcileScheduledReminders()
		#expect(device.pending.isEmpty && device.active == 0)
		device.status = .authorized
		await device.manager.reconcileScheduledReminders()
		#expect(device.active == 5)
	}

	@Test func urgencyPrivacyAndRemoval() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		device.defaults.set(true, forKey: UserDefaultsKeys.showMedicationNamesInNotifications)
		try await device.enable()
		#expect(device.pending.allSatisfy { $0.content.title == device.medication.displayName })
		try await device.manager.setUrgent(true, for: device.medication.id)
		#expect(device.pending.allSatisfy { $0.content.interruptionLevel == .timeSensitive })
		device.delivered = device.pending
		device.defaults.set(false, forKey: UserDefaultsKeys.showMedicationNamesInNotifications)
		await device.manager.reconcileScheduledReminders()
		#expect(device.delivered.isEmpty)
		#expect(device.pending.count == 5)
		#expect(device.pending.allSatisfy { $0.content.title == DailyScheduleReminder.title && $0.content.interruptionLevel == .timeSensitive })
		device.delivered = device.pending
		await device.manager.acknowledgeDeliveredReminders(for: device.medication.id)
		#expect(device.delivered.isEmpty && device.pending.count == 5)
		device.deleted = true
		await device.manager.removeMedicationNotificationArtifacts(for: [device.medication.id])
		#expect(device.pending.isEmpty && !device.manager.scheduleEnabled(for: device.medication))
	}

	@Test func deletionWhileAdding() async throws {
		let device = try Device()
		defer { device.cleanUp() }
		device.deleteOnAdd = true
		try await device.enable()
		#expect(device.pending.isEmpty)
		await device.manager.reconcileScheduledReminders()
		#expect(!device.manager.scheduleEnabled(for: device.medication))
	}

	@Test func reviewOnlyAndSkip() throws {
		let device = try Device()
		defer { device.cleanUp() }
		let med = device.medication
		let plan = try #require(med.dailySchedule)
		let slot = try #require(plan.slots.first)
		let route = DailyScheduleReminder(medicationID: med.id, planID: plan.id, slot: slot)
		let category = try #require(MedicationNotificationAction.categories.first { $0.identifier == DailyScheduleReminder.category })
		#expect(category.actions.map(\.identifier) == ["REVIEW_DOSE_ACTION", "SKIP_ACTION"])
		let navigation = NavigationManager(defaults: device.defaults)
		var dismissed: [String] = []
		let dispatcher = MedicationNotificationActionDispatcher(navigationManager: navigation, removeDelivered: { dismissed.append($0) })
		func action(_ name: String, date: Date = .now) -> MedicationNotificationAction? {
			MedicationNotificationAction(actionIdentifier: name, requestIdentifier: route.identifier,
				categoryIdentifier: category.identifier, medicationID: med.id.uuidString, deliveredAt: date)
		}
		#expect(action("LOG_ACTION") == nil)
		dispatcher.handle(try #require(action("SKIP_ACTION")))
		#expect(dismissed == [route.identifier] && navigation.pendingLogMedicationID == nil)
		dispatcher.handle(try #require(action("REVIEW_DOSE_ACTION")))
		#expect(navigation.pendingScheduleReminder?.slot(in: med) == slot)
		#expect(navigation.pendingLogMedicationID == med.id.uuidString)
		dispatcher.handle(try #require(action(UNNotificationDefaultActionIdentifier, date: .distantPast)))
		#expect(navigation.pendingScheduleReminder == nil && navigation.pendingMedicationDetail == med.id.uuidString)
	}
}
