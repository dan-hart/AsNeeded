import ANModelKit
import SFSafeSymbols
import SwiftUI

// MARK: - Add Medication
struct DirectionsEntry: View {
	@ObservedObject var draft: MedicationEditViewModel
	@Environment(\.fontFamily) private var fontFamily

	private var emptyFields: Bool {
		draft.prescribedDoseText.isEmpty && draft.prescribedUnit == nil && draft.minimumHoursBetweenDosesText.isEmpty &&
			draft.maxDailyAmountText.isEmpty && draft.maxDoseAmountText.isEmpty && !draft.requiresQuantityLimitReview
	}

	private var name: String {
		draft.clinicalName.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	var body: some View {
		Group {
			if let applied = draft.appliedDirections, stillMatches(applied) {
				HStack(spacing: 12) {
					Image(systemSymbol: .checkmarkCircleFill)
						.font(.customFont(fontFamily, style: .title2))
						.foregroundStyle(.accent)
						.accessibilityHidden(true)
					VStack(alignment: .leading, spacing: 5) {
						Text("Directions applied")
							.font(.customFont(fontFamily, style: .headline, weight: .semibold))
						Text(summary(applied))
							.font(.customFont(fontFamily, style: .subheadline))
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
					Spacer(minLength: 0)
					Button("Undo") { undo(applied) }
						.font(.customFont(fontFamily, style: .body, weight: .medium))
						.frame(minHeight: 44)
						.accessibilityIdentifier("directions.undo")
				}
				.glassCard(padding: 16)
				.padding(.horizontal)
			} else if !name.isEmpty {
				VStack(spacing: 0) {
					if emptyFields && draft.originalMedication == nil && draft.dailySchedule == nil {
						option(.documentOnClipboard, "Use My Directions", "Fill in an as-needed dose and limits.") {
							draft.clearDirectionsReview()
							draft.presentingDirections = true
						}
						.accessibilityIdentifier("directions.begin")
						Divider().padding(.leading, 56)
					}
					let plan = draft.dailySchedule
					option(.calendar, plan == nil ? "Set a Daily Schedule" : "Daily Schedule",
						plan.map { String(localized: "\($0.unit.plannedAmount($0.dailyTotal)) daily · \($0.slots.count) scheduled times") }
							?? String(localized: "Set amounts for different times of day.")) {
						draft.scheduleItem = nil
						draft.scheduleDraft = DailyScheduleDraft(plan: plan)
						draft.presentingSchedule = true
					}
					.accessibilityIdentifier("schedule.begin")
				}
				.padding(.horizontal, 16)
				.glassCard(padding: 0)
				.padding(.horizontal)
			}
		}
		.sheet(isPresented: $draft.presentingSchedule, onDismiss: {
			if !draft.presentingSchedule { draft.scheduleDraft = DailyScheduleDraft() }
		}) {
			DailyScheduleReview(editor: draft, draft: $draft.scheduleDraft)
		}
		.onChange(of: name) { _, _ in
			draft.presentingDirections = false
			draft.presentingSchedule = false
			if draft.originalMedication == nil { draft.dailySchedule = nil }
			draft.clearDirectionsReview()
			if let applied = draft.appliedDirections { undo(applied) }
		}
		.sheet(isPresented: $draft.presentingDirections, onDismiss: {
			if !draft.presentingDirections { draft.clearDirectionsReview() }
		}) {
			DirectionsReview(medication: name, source: $draft.directionsText, reviewing: $draft.reviewingDirections,
				checked: $draft.checkedDirections) { original, suggestion in
				guard !draft.isSaving, emptyFields, name == original else { return }
				if let tablets = suggestion.tablets {
					draft.selectPrescribedUnit(.tablet)
					draft.prescribedDoseText = String(tablets)
				}
				draft.minimumHoursBetweenDosesText = String(suggestion.hours)
				if let maximum = suggestion.maximum { draft.maxDailyAmountText = String(maximum) }
				draft.appliedDirections = suggestion
			}
		}
	}

	private func option(_ symbol: SFSymbol, _ title: LocalizedStringKey, _ subtitle: String,
		action: @escaping () -> Void) -> some View {
		Button(action: action) {
			HStack(spacing: 12) {
				Image(systemSymbol: symbol)
					.font(.customFont(fontFamily, style: .title3, weight: .medium))
					.frame(width: 44, height: 44)
					.background(.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) {
					Text(title).font(.customFont(fontFamily, style: .headline, weight: .semibold))
					Text(verbatim: subtitle)
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(Color.primary.opacity(0.7))
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
				Image(systemSymbol: .chevronForward)
					.font(.customFont(fontFamily, style: .footnote, weight: .semibold))
					.accessibilityHidden(true)
			}
			.foregroundStyle(.accent)
			.multilineTextAlignment(.leading)
			.padding(.vertical, 14)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}

	private func stillMatches(_ value: DirectionSuggestion) -> Bool {
		draft.minimumHoursBetweenDosesText == String(value.hours) &&
			draft.maxDailyAmountText == (value.maximum.map(String.init) ?? "") &&
			draft.prescribedDoseText == (value.tablets.map(String.init) ?? "") &&
			draft.prescribedUnit == (value.tablets == nil ? nil : .tablet) &&
			draft.maxDoseAmountText.isEmpty
	}

	private func undo(_ value: DirectionSuggestion) {
		if stillMatches(value) {
			draft.minimumHoursBetweenDosesText = ""
			draft.maxDailyAmountText = ""
			draft.prescribedDoseText = ""
			if value.tablets != nil { draft.selectPrescribedUnit(nil) }
		}
		draft.appliedDirections = nil
	}

	private func summary(_ value: DirectionSuggestion) -> String {
		var lines = [String(localized: "At least \(value.hours) hours apart")]
		if let tablets = value.tablets { lines.insert(ANUnitConcept.tablet.localizedAmount(for: Double(tablets)), at: 0) }
		if let maximum = value.maximum {
			let amount = ANUnitConcept.tablet.localizedAmount(for: Double(maximum))
			lines.append(String(localized: "Max \(amount) in 24 hours"))
		}
		return lines.joined(separator: "\n")
	}
}
