import ANModelKit
import SwiftUI

enum ScheduleItem: Identifiable {
	case total
	case dose(DailyPlan.Slot?)

	var id: String {
		switch self {
		case .total: "total"
		case let .dose(slot): slot?.id.uuidString ?? "new"
		}
	}
}

struct ScheduleItemEditor: View {
	let item: ScheduleItem
	@Binding var draft: DailyScheduleDraft
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dismiss) private var dismiss
	@State private var amount: String
	@State private var time: Date
	@State private var unit: ANUnitConcept
	@State private var timeChosen: Bool
	@State private var removing = false

	init(item: ScheduleItem, draft: Binding<DailyScheduleDraft>) {
		self.item = item
		_draft = draft
		_unit = State(initialValue: draft.wrappedValue.unit)
		let value: Decimal?
		var minute: Int?
		switch item {
		case .total:
			value = draft.wrappedValue.total > 0 ? draft.wrappedValue.total : nil
		case let .dose(slot):
			value = slot?.amount
			minute = slot?.minuteOfDay
		}
		_amount = State(initialValue: value.map { DoseAmountInput.text(for: $0) } ?? "")
		_time = State(initialValue: Date(timeIntervalSince1970: Double((minute ?? 720) * 60)))
		_timeChosen = State(initialValue: minute != nil)
	}

	private var minute: Int { Int(time.timeIntervalSince1970) / 60 % 1440 }
	private var duplicate: Bool {
		guard case let .dose(slot) = item, timeChosen else { return false }
		return draft.slots.contains { $0.id != slot?.id && $0.minuteOfDay == minute }
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					if case .dose = item {
						DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
							.environment(\.timeZone, .gmt)
							.onChange(of: time) { _, _ in timeChosen = true }
						if !timeChosen {
							Button("Use noon") { timeChosen = true }
						}
					}
					HStack {
						Text("Amount")
						TextField("Amount", text: $amount)
							.multilineTextAlignment(.trailing)
							.keyboardType(.decimalPad)
							.accessibilityIdentifier("schedule.amount")
						Text(verbatim: unit.localizedAbbreviation).foregroundStyle(.secondary)
					}
					if case .total = item, !draft.reviewing {
						Picker("Unit", selection: $unit) {
							ForEach([ANUnitConcept.milligram, .milliliter, .tablet, .capsule], id: \.self) { choice in
								Text(verbatim: choice.localizedAbbreviation).tag(choice)
							}
						}
					}
				} footer: {
					if duplicate { Text("That time is already on your schedule.") }
					else if case .dose = item { Text("Use the time and amount from your directions.") }
					else { Text("Enter the full daily amount. You’ll set the individual doses next.") }
				}
				if case let .dose(slot?) = item {
					Button(removing ? "Confirm Removal" : "Remove Time", role: .destructive) {
						if removing {
							draft.replace(id: slot.id, with: nil)
							dismiss()
						} else { removing = true }
					}
					.accessibilityIdentifier("schedule.remove")
				}
			}
			.font(.customFont(fontFamily, style: .body))
			.customNavigationTitle(item.id == "total" ? "Daily Total" : "Scheduled Dose")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { save() }
						.disabled(DailyScheduleDraft.amount(amount) == nil || duplicate || (item.id != "total" && !timeChosen))
						.accessibilityIdentifier("schedule.done")
				}
			}
		}
		.presentationDetents([.medium, .large])
	}

	private func save() {
		guard let value = DailyScheduleDraft.amount(amount) else { return }
		switch item {
		case .total:
			draft.total = value
			draft.unit = unit
			draft.totalChecked = false
			draft.reviewing = true
		case let .dose(old):
			guard !duplicate, timeChosen,
				let slot = DailyPlan.Slot(id: old?.id ?? UUID(), minuteOfDay: minute, amount: value) else { return }
			draft.replace(id: slot.id, with: slot)
		}
		dismiss()
	}
}
