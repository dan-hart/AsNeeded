import ANModelKit
import SFSafeSymbols
import SwiftUI

struct ScheduleReminderToggle: View {
	let medication: ANMedicationConcept
	let plan: ANDailyMedicationSchedule
	@ObservedObject var manager: NotificationManager
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.openURL) private var openURL
	@State private var updating = false
	@State private var failed = false

	private var status: NotificationManager.ScheduleStatus? {
		guard let value = manager.scheduleStatus[medication.id], value.planID == plan.id else { return nil }
		return value
	}

	private var enabled: Bool { manager.scheduleEnabled(for: medication) }

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			Toggle(isOn: Binding(get: { enabled }, set: change)) {
				Label("Schedule Reminders", systemSymbol: .bell)
					.foregroundStyle(Color.primary)
					.font(.customFont(fontFamily, style: .body, weight: .medium))
			}
			.tint(.accent)
			.frame(minHeight: 44)
			.accessibilityIdentifier("schedule.reminders")
			if updating {
				ProgressView("Updating reminders…")
			} else if manager.authorizationStatus == .denied {
				Text("Notifications are off for As Needed. Your schedule is still saved.")
				Button("Open Settings") {
					if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
				}
				.frame(minHeight: 44)
			} else if enabled, let status {
				if status.active == plan.slots.count {
					Text(status.active == 1 ? "One daily reminder is active on this device." : "\(status.active) daily reminders are active on this device.")
						.accessibilityIdentifier("schedule.reminders.active")
				} else {
					Text("\(status.active) of \(plan.slots.count) reminders active.")
					if status.conflicts > 0 {
						Text("A manual daily reminder already uses a scheduled time. Remove it under Manual Reminders to use this schedule instead.")
					}
					Button("Retry") { change(true) }.frame(minHeight: 44)
				}
			} else if enabled {
				Text("Checking scheduled reminders…")
			} else {
				Text("Get a daily reminder at each scheduled time on this device.")
			}
		}
		.foregroundStyle(.secondary)
		.font(.customFont(fontFamily, style: .footnote))
		.fixedSize(horizontal: false, vertical: true)
		.disabled(updating)
		.alert("Couldn’t update schedule reminders", isPresented: $failed) {
			Button("OK", role: .cancel) {}
		} message: {
			Text("Reopen the medication and check the scheduled times. Your dose history hasn’t changed.")
		}
	}

	private func change(_ requested: Bool) {
		guard !updating else { return }
		updating = true
		Task {
			defer { updating = false }
			if requested {
				await manager.checkAuthorizationStatus()
				if manager.authorizationStatus == .notDetermined {
					guard await manager.requestAuthorization() else { return }
				}
				guard manager.authorizationStatus != .denied else { return }
			}
			do { try await manager.setScheduleEnabled(requested, for: medication) }
			catch { failed = true }
		}
	}
}
