import ANModelKit
import SFSafeSymbols
import SwiftUI

// MARK: - Logged events for a local calendar day
struct ScheduledDay {
	let plan: DailyPlan
	let events: [ANEventConcept]

	init(plan: DailyPlan, medicationID: UUID, events: [ANEventConcept], day: Date, calendar: Calendar = .current) {
		self.plan = plan
		self.events = events.filter {
			$0.eventType == .doseTaken && $0.medication?.id == medicationID && calendar.isDate($0.date, inSameDayAs: day)
		}
	}

	func records(for slot: DailyPlan.Slot) -> [ANEventConcept] {
		events.filter { $0.scheduledSlotID == slot.id }
	}

	var hasOtherEntries: Bool {
		events.contains { event in !plan.slots.contains(where: { $0.id == event.scheduledSlotID }) }
	}

	// Include unscheduled doses in the day's amount. Never assign a time by proximity.
	var logged: Decimal? {
		var amount = Decimal.zero
		for event in events {
			guard let dose = event.dose, dose.unit == plan.unit, dose.amount.isFinite, dose.amount > 0,
				let value = Decimal(string: String(dose.amount), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
			amount += value
			guard amount.isFinite else { return nil }
		}
		return amount
	}
}

// MARK: - Medication detail
struct DailyScheduleCard: View {
	let day: ScheduledDay
	let medication: ANMedicationConcept
	let review: (DailyPlan.Slot) -> Void
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var typeSize

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: 9) {
				Label("Today’s Schedule", systemSymbol: .calendar)
					.font(.customFont(fontFamily, style: .headline, weight: .semibold))
				let total = day.plan.unit.plannedAmount(day.plan.dailyTotal)
				if let logged = day.logged {
					let actual = day.plan.unit.plannedAmount(logged)
					Text("\(actual) logged · \(total) planned")
						.font(.customFont(fontFamily, style: .body, weight: .medium))
						.accessibilityIdentifier("schedule.progress")
					ProgressView(value: min(1, NSDecimalNumber(decimal: logged / day.plan.dailyTotal).doubleValue))
						.tint(logged > day.plan.dailyTotal ? .orange : .accent)
				} else {
					Text("\(total) planned. Check History for entries with different units or missing amounts.")
				}
				if day.hasOtherEntries {
					Text("Some doses aren’t linked to a time. Check History before logging.")
						.font(.customFont(fontFamily, style: .subheadline, weight: .medium))
				}
			}
			.padding(.bottom, 12)
			ForEach(day.plan.slots) { slot in
				Divider()
				line(slot)
			}
			Divider()
			ScheduleReminderToggle(medication: medication, plan: day.plan, manager: .shared)
				.padding(.top, 8)
		}
		.fixedSize(horizontal: false, vertical: true)
		.glassCard(padding: 18)
	}

	@ViewBuilder private func line(_ slot: DailyPlan.Slot) -> some View {
		let records = day.records(for: slot)
		let logged = !records.isEmpty
		let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
		let content = HStack(spacing: 12) {
			Image(systemSymbol: logged ? .checkmarkCircleFill : .clock)
				.font(.customFont(fontFamily, style: .title3))
				.foregroundStyle(logged ? Color.accent : Color.secondary)
			layout {
				VStack(alignment: .leading, spacing: 3) {
					Text(verbatim: slot.period)
						.font(.customFont(fontFamily, style: .body, weight: .medium))
					Text(verbatim: slot.clock).foregroundStyle(.secondary)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
					Text(verbatim: day.plan.unit.plannedAmount(slot.amount))
						.font(.customFont(fontFamily, style: .body, weight: .semibold))
					if let record = records.first {
						if records.count == 1, let dose = record.dose {
							let value = dose.unit.localizedCompactAmount(for: dose.amount, exactDraft: true)
							let time = record.date.formatted(date: .omitted, time: .shortened)
							Text("Logged \(value) at \(time)").foregroundStyle(.secondary)
						} else { Text("See History").foregroundStyle(.secondary) }
					}
				}
				.layoutPriority(1)
				.multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
			}
			.fixedSize(horizontal: false, vertical: true)
			if !logged { Image(systemSymbol: .chevronForward).foregroundStyle(.accent) }
		}
		.font(.customFont(fontFamily, style: .subheadline))
		.padding(.vertical, 10)
		.multilineTextAlignment(.leading)
		.contentShape(Rectangle())
		if logged {
			content.accessibilityElement(children: .combine)
		} else {
			Button { review(slot) } label: { content }
				.buttonStyle(.plain)
				.accessibilityIdentifier("schedule.log.\(slot.minuteOfDay)")
		}
	}
}
