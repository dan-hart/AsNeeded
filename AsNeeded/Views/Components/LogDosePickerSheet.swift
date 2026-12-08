import ANModelKit
import SFSafeSymbols
import SwiftUI

/// Medication chooser adapted from 8fab48f, opening the existing dose form.
struct LogDosePickerSheet: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	let medications: [ANMedicationConcept]
	@Binding var query: String
	let onSelect: (ANMedicationConcept) -> Void
	var onQuickLog: ((ANMedicationConcept) async -> Bool)? = nil
	var onQuickLogSuccess: ((ANMedicationConcept) -> Void)? = nil

	@State private var quickLogError = false
	@Environment(\.dismiss) private var dismiss
	@Environment(\.fontFamily) private var fontFamily

	private var matches: [ANMedicationConcept] {
		LogDosePickerModel.medications(from: medications, matching: query)
	}

	var body: some View {
		NavigationStack {
			List {
				if matches.isEmpty {
					Text("No medications match your search")
						.font(.customFont(fontFamily, style: .body))
						.foregroundStyle(.secondary)
				} else {
					ForEach(matches) { medication in
						LogDosePickerRow(medication: medication, onSelect: { onSelect(medication) },
							onQuickLog: quickLogAction(for: medication),
							onSuccess: { onQuickLogSuccess?(medication) })
							.listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16))

					}
				}
			}
			.alert("Couldn’t Log Dose", isPresented: $quickLogError) {
				Button("OK", role: .cancel) {}
			} message: { Text("Your dose was not saved. Please try again.") }
			.listStyle(.plain)
			.demoMedicationSearch(query: $query)
			.customNavigationTitle("Choose Medication", displayMode: .inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(role: .close) { dismiss() }
						.accessibilityLabel("Close medication picker")
				}
			}
			.tint(.accent)
		}
		.presentationDetents([.medium, .large])
		.presentationDragIndicator(.visible)
	}
	private func quickLogAction(for medication: ANMedicationConcept) -> (() async -> Bool)? {
		guard QuickLogHintPolicy.canQuickLog(medication), let onQuickLog else { return nil }
		return {
			let saved = await onQuickLog(medication)
			if !saved { quickLogError = true }
			return saved
		}
	}

}

private struct LogDosePickerRow: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	let medication: ANMedicationConcept
	let onSelect: () -> Void
	let onQuickLog: (() async -> Bool)?
	let onSuccess: () -> Void
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.colorSchemeContrast) private var contrast
	@State private var isPressed = false
	@State private var isLongPressing = false
	@State private var holdProgress: Double = 0

	var body: some View {
		let palette = medication.displayColor.filledButtonColors(for: colorScheme, contrast: contrast)
		Button(action: onSelect) {
			HStack(spacing: 12) {
				Image(systemName: medication.effectiveDisplaySymbol)
					.font(.customFont(fontFamily, style: .title3))
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 4) {
					Text(medication.demoDisplayName)
						.demoNameRedacted()
						.font(.customFont(fontFamily, style: .headline))
						.noTruncate()
					Text(QuickLogHintPolicy.canQuickLog(medication)
						? QuickLogHintPolicy.hintText(for: medication, displayUnit: demoMode.isEnabled ? .dose : nil)
						: String(localized: "Enter dose amount"))
						.font(.customFont(fontFamily, style: .caption))
						.noTruncate()
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.foregroundStyle(palette.foreground)
			.padding(8)
			.padding(.leading, 8)
			.frame(minHeight: 60)
			.background(palette.background, in: RoundedRectangle(cornerRadius: 12))
			.doseLogHoldRing(RoundedRectangle(cornerRadius: 12), color: palette.foreground,
				isHolding: isPressed && onQuickLog != nil, progress: holdProgress)
		}
		.buttonStyle(.plain)
		.listRowSeparator(.hidden)
		.doseLogPressGesture(isPressed: $isPressed, isLongPressing: $isLongPressing,
			holdProgress: $holdProgress, onTap: onSelect, onQuickLog: onQuickLog, onQuickLogSuccess: onSuccess)
		.accessibilityLabel("Log dose for \(medication.demoDisplayName)")
		.accessibilityHint(onQuickLog == nil && medication.friendlyDoseConversion != nil
			? Text("Tap to enter dose amount")
			: Text("Tap to customize dose, hold to log default dose"))
		.accessibilityAction(named: "Quick log default dose") {
			guard let onQuickLog else { return }
			Task { if await onQuickLog() { onSuccess() } }
		}
	}
}
