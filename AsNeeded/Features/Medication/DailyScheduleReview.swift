import ANModelKit
import SFSafeSymbols
import SwiftUI

struct DailyScheduleReview: View {
	@ObservedObject var editor: MedicationEditViewModel
	@Binding var draft: DailyScheduleDraft
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dismiss) private var dismiss
	@Environment(\.dynamicTypeSize) private var typeSize
	@FocusState private var typing: Bool
		@State private var failed = false
	@State private var removing = false

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: draft.reviewing ? 12 : 16) {
					HStack {
						Image(systemSymbol: .pills).foregroundStyle(.accent).accessibilityHidden(true)
						Text(verbatim: editor.clinicalName).noTruncate()
					}
					.font(.customFont(fontFamily, style: .title2, weight: .bold))
					if draft.reviewing { review } else { entry }
				}
				.padding(16)
				.frame(maxWidth: 550, alignment: .leading)
				.frame(maxWidth: .infinity)
			}
			.background(Color(.systemGroupedBackground))
			.scrollDismissesKeyboard(.interactively)
			.safeAreaInset(edge: .bottom) { action }
			.customNavigationTitle(draft.reviewing ? "Review Schedule" : "Daily Schedule")
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button { dismiss() } label: { Image(systemSymbol: .xmark) }
						.accessibilityLabel("Cancel schedule")
				}
			}
			.sheet(item: $editor.scheduleItem) { item in
				ScheduleItemEditor(item: item, draft: $draft)
			}
			.tint(.accent)
			.font(.customFont(fontFamily, style: .body))
		}
	}

	@ViewBuilder private var entry: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text("Daily directions")
				.font(.customFont(fontFamily, style: .headline, weight: .semibold))
			Text("Enter the daily total, then each amount and time. You can also start with just the total.")
				.foregroundStyle(.secondary)
			TextField("Paste or type your directions", text: $draft.source, axis: .vertical)
				.lineLimit(5...12)
				.autocorrectionDisabled()
				.focused($typing)
				.padding(14)
				.background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
				.accessibilityIdentifier("schedule.input")
				.onChange(of: draft.source) { _, _ in failed = false }
			if draft.source.isEmpty {
				if let directions = editor.label?.directions {
					Button("Use Reviewed Label") { draft.source = directions }
						.frame(minHeight: 44)
				} else {
					PasteButton(payloadType: String.self) { strings in
						if strings.count == 1, let text = strings.first { draft.source = text }
					}
				}
			} else {
				Button("Clear") { draft.source = "" }.frame(minHeight: 44)
			}
			if failed {
				Text("Couldn’t match the full directions. Enter the total and times by hand.")
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
			}
			Divider()
			Button("Enter Manually") { editor.scheduleItem = .total }.frame(minHeight: 44)
				.accessibilityIdentifier("schedule.manual")
		}
		.glassCard()
		Label {
			Text("Use the amounts on your label. A daily total alone won’t fill in individual doses.")
		} icon: {
			Image(systemSymbol: .infoCircle)
		}
		.font(.customFont(fontFamily, style: .subheadline))
		.foregroundStyle(.secondary)
	}

	@ViewBuilder private var review: some View {
		VStack(alignment: .leading, spacing: 8) {
			row("Daily total", detail: nil, amount: draft.total, checked: draft.totalChecked, id: "total",
				item: .total) { draft.totalChecked.toggle() }
			ProgressView(value: min(1, NSDecimalNumber(decimal: draft.sum / draft.total).doubleValue))
				.tint(draft.sum > draft.total ? .orange : .accent)
			Text(balance)
				.font(.customFont(fontFamily, style: .subheadline, weight: .medium))
				.foregroundStyle(draft.sum == draft.total ? Color.secondary : Color.primary)
				.fixedSize(horizontal: false, vertical: true)
				.accessibilityIdentifier("schedule.balance")
		}
		.glassCard(padding: 16)
		VStack(alignment: .leading, spacing: 0) {
			ForEach(draft.slots) { slot in
				row(slot.period, detail: slot.clock, amount: slot.amount, checked: draft.checked.contains(slot.id),
					id: String(slot.minuteOfDay), item: .dose(slot)) {
					if !draft.checked.insert(slot.id).inserted { draft.checked.remove(slot.id) }
				}
				Divider()
			}
			Button {
				editor.scheduleItem = .dose(nil)
			} label: {
				Label("Add a Time", systemSymbol: .plus)
					.font(.customFont(fontFamily, style: .body, weight: .medium))
					.frame(maxWidth: .infinity, minHeight: 48)
			}
			.accessibilityIdentifier("schedule.add")
		}
		.padding(.horizontal, 16)
		.padding(.vertical, 4)
		.glassCard(padding: 0)
		if !draft.source.isEmpty {
			DisclosureGroup("Original directions") {
				Text(verbatim: draft.source).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
			}
			.font(.customFont(fontFamily, style: .subheadline))
			.frame(minHeight: 44)
		}
		if editor.dailySchedule != nil {
			Button(removing ? "Confirm Removal" : "Remove Schedule", role: .destructive) {
				if removing {
					editor.dailySchedule = nil
					dismiss()
				} else { removing = true }
			}
		}
	}

	private var balance: String {
		let unit = draft.unit
		let assigned = unit.plannedAmount(draft.sum)
		if draft.slots.isEmpty { return String(localized: "Add each time and amount from your directions.") }
		if draft.sum == draft.total { return String(localized: "The amounts add up to \(assigned).") }
		if draft.sum > draft.total {
			return String(localized: "\(assigned) scheduled · \(unit.plannedAmount(draft.sum - draft.total)) over total")
		}
		return String(localized: "\(assigned) scheduled · \(unit.plannedAmount(draft.total - draft.sum)) below total")
	}

	private func row(_ name: String, detail: String?, amount: Decimal, checked: Bool,
		id: String, item: ScheduleItem, toggle: @escaping () -> Void) -> some View {
		let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
		return HStack(spacing: 0) {
			Button(action: toggle) {
				HStack(spacing: 12) {
					Image(systemSymbol: checked ? .checkmarkCircleFill : .circle)
						.font(.customFont(fontFamily, style: .title2))
						.foregroundStyle(checked ? Color.accent : Color.secondary)
						.accessibilityHidden(true)
					layout {
						VStack(alignment: .leading, spacing: 2) {
							Text(verbatim: name).font(.customFont(fontFamily, style: .body, weight: .medium))
							if let detail {
								Text(verbatim: detail).font(.customFont(fontFamily, style: .subheadline)).foregroundStyle(.secondary)
							}
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						Text(verbatim: draft.unit.plannedAmount(amount))
							.font(.customFont(fontFamily, style: detail == nil ? .title2 : .body, weight: .semibold))
							.layoutPriority(1)
					}
				}
				.multilineTextAlignment(.leading)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.vertical, detail == nil ? 0 : 7)
				.frame(minHeight: detail == nil ? 44 : 58)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityValue(checked ? Text("Checked") : Text("Unchecked"))
			.accessibilityIdentifier("schedule.check.\(id)")
			Button { editor.scheduleItem = item } label: {
				Image(systemSymbol: .pencil).frame(width: 44, height: 44).contentShape(Rectangle())
			}
			.accessibilityLabel("Edit \(name)")
			.accessibilityIdentifier("schedule.edit.\(id)")
		}
	}

	private var action: some View {
		let disabled = draft.reviewing ? !draft.ready : draft.source.isEmpty
		let color: Color = disabled ? .gray : .accent
		return VStack(spacing: 10) {
			if draft.reviewing {
				Text(draft.ready ? "Review the medication before saving." : "Check the total and each dose against your label.")
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}
			Button {
				typing = false
				if draft.reviewing {
					guard draft.ready, let plan = draft.plan, !editor.isSaving else { return }
					editor.dailySchedule = plan
					dismiss()
				} else if let parsed = DailyScheduleDraft.parse(draft.source) {
					draft = parsed
				} else { failed = true }
			} label: {
				Text(draft.reviewing ? "Apply Schedule" : "Review Schedule")
					.font(.customFont(fontFamily, style: .headline, weight: .semibold))
					.frame(maxWidth: .infinity)
					.padding(.vertical, 16)
					.filledButtonForeground(against: color)
					.background(color, in: RoundedRectangle(cornerRadius: 16))
			}
			.buttonStyle(.plain)
			.disabled(disabled)
			.accessibilityIdentifier("schedule.continue")
		}
		.padding(16)
		.background(.regularMaterial)
	}
}
