import ANModelKit
import SFSafeSymbols
import SwiftUI
import UIKit

/// Medication chooser adapted from 8fab48f, opening the existing dose form.
struct LogDosePickerSheet: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	let medications: [ANMedicationConcept]
	@Binding var query: String
	let onSelect: (ANMedicationConcept) -> Void
	var onQuickLog: ((ANMedicationConcept) async -> Bool)? = nil
	var onQuickLogSuccess: ((ANMedicationConcept) -> Void)? = nil

	@State private var quickLogError = false
	@State private var unfilteredContentHeight: CGFloat = 0
	@State private var windowContentHeight: CGFloat = 0
	@ScaledMetric(relativeTo: .body) private var chromeHeight = 112.0
	@Environment(\.verticalSizeClass) private var verticalSizeClass
	@Environment(\.dismiss) private var dismiss
	@Environment(\.fontFamily) private var fontFamily

	private var matches: [ANMedicationConcept] {
		LogDosePickerModel.medications(from: medications, matching: query)
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVStack(spacing: 6) {
					if matches.isEmpty {
						Text("No medications match your search")
							.font(.customFont(fontFamily, style: .body))
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity, minHeight: 60)
					} else {
						ForEach(matches) { medication in
							LogDosePickerRow(medication: medication, onSelect: { onSelect(medication) },
								onQuickLog: quickLogAction(for: medication),
								onSuccess: { onQuickLogSuccess?(medication) })
						}
					}
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 6)
				.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
					// Search results scroll within the original sheet, rather than resizing it on each keystroke.
					if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
						unfilteredContentHeight = height
					}
				}
			}
			.scrollDismissesKeyboard(.interactively)
			.alert("Couldn’t Log Dose", isPresented: $quickLogError) {
				Button("OK", role: .cancel) {}
			} message: { Text("Your dose was not saved. Please try again.") }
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
		.background {
			PickerWindowHeightReader { windowContentHeight = $0 }
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
		.presentationDetents([pickerDetent])
		.presentationContentInteraction(.scrolls)
		.presentationDragIndicator(.visible)
	}

	private var pickerDetent: PresentationDetent {
		guard verticalSizeClass != .compact,
			let height = LogDosePickerModel.fittingHeight(contentHeight: unfilteredContentHeight,
				chromeHeight: chromeHeight, availableHeight: windowContentHeight)
		else { return .large }
		return .height(height)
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
	var body: some View {
		let palette = medication.demoDisplayColor.filledButtonColors(for: colorScheme, contrast: contrast)
		HStack(spacing: 12) {
			Image(systemName: medication.demoDisplaySymbol)
				.font(.customFont(fontFamily, style: .title3))
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 4) {
				Text(medication.demoDisplayName)
					.demoNameRedacted()
					.font(.customFont(fontFamily, style: .headline))
					.noTruncate()
				Text(QuickLogHintPolicy.canQuickLog(medication)
					? QuickLogHintPolicy.hintText(for: medication, displayUnit: demoMode.isEnabled ? .unit : nil)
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
		.modifier(QuickLogActions(cornerRadius: 12, color: palette.foreground,
			onSelect: onSelect, onQuickLog: onQuickLog, onSuccess: onSuccess))
		.accessibilityLabel("Log dose for \(medication.demoDisplayName)")
	}
}

/// Measure this presentation's window, not an arbitrary scene or the keyboard-reduced sheet viewport.
private struct PickerWindowHeightReader: UIViewRepresentable {
	let onHeight: (CGFloat) -> Void

	func makeUIView(context: Context) -> HeightView {
		HeightView(onHeight: onHeight)
	}

	func updateUIView(_ view: HeightView, context: Context) {
		view.onHeight = onHeight
	}

	final class HeightView: UIView {
		var onHeight: (CGFloat) -> Void
		private var lastHeight: CGFloat = 0

		init(onHeight: @escaping (CGFloat) -> Void) {
			self.onHeight = onHeight
			super.init(frame: .zero)
		}

		@available(*, unavailable)
		required init?(coder: NSCoder) { nil }

		override func didMoveToWindow() {
			super.didMoveToWindow()
			publishHeight()
		}

		override func layoutSubviews() {
			super.layoutSubviews()
			publishHeight()
		}

		private func publishHeight() {
			guard let window else { return }
			// Native large detents leave the status area, home indicator and a top separation.
			let height = window.bounds.height - window.safeAreaInsets.top - window.safeAreaInsets.bottom - 24
			guard height > 0, height != lastHeight else { return }
			lastHeight = height
			Task { @MainActor in onHeight(height) }
		}
	}
}
