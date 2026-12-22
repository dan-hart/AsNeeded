import ANModelKit
import SFSafeSymbols
import SwiftUI

/// Use the same scheduled dose review from the medication list and the detail screen.
struct ScheduledDosePicker: View {
	let day: ScheduledDay
	let selected: DailyPlan.Slot?
	let choose: (DailyPlan.Slot) -> Void
	@Environment(\.fontFamily) private var fontFamily

	var body: some View {
		Menu {
			ForEach(day.plan.slots) { slot in
				let logged = !day.records(for: slot).isEmpty
				let label = "\(slot.period) · \(slot.clock)\n\(day.plan.unit.plannedAmount(slot.amount))"
				Button {
					choose(slot)
				} label: {
					if logged {
						Label("\(label) · Logged", systemSymbol: .checkmarkCircleFill)
					} else {
						Text(verbatim: label)
					}
				}
				.disabled(logged)
			}
		} label: {
			HStack(spacing: 12) {
				Image(systemSymbol: .calendar).foregroundStyle(.accent)
				VStack(alignment: .leading, spacing: 4) {
					if let selected {
						Text("\(summary(selected)) planned")
						Text("Check the amount and the time you actually took it.")
							.font(.customFont(fontFamily, style: .subheadline))
							.foregroundStyle(.secondary)
					} else {
						Text("Choose a Scheduled Dose").foregroundStyle(.accent)
						Text("Or enter a dose below.")
							.font(.customFont(fontFamily, style: .subheadline))
							.foregroundStyle(.secondary)
					}
				}
				.font(.customFont(fontFamily, style: .headline, weight: .semibold))
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
				Image(systemSymbol: .chevronUpChevronDown).foregroundStyle(.accent)
			}
			.multilineTextAlignment(.leading)
			.glassCard(padding: 16)
		}
		.buttonStyle(.plain)
		.accessibilityIdentifier("schedule.choose")
	}

	private func summary(_ slot: DailyPlan.Slot) -> String {
		"\(slot.period) · \(slot.clock) · \(day.plan.unit.plannedAmount(slot.amount))"
	}
}
