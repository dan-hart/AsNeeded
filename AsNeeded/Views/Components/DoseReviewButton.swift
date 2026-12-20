import SFSafeSymbols
import SwiftUI

struct DoseReviewButton: View {
	let medicationName: String
	let summary: MedicationStatusSummaryService.CardSummary

	@ObservedObject private var demoMode = DemoModeState.shared
	@Environment(\.fontFamily) private var fontFamily
	@State private var showingReview = false

	var body: some View {
		Group {
			if !summary.reviewReasons.isEmpty || showingReview {
				VStack {
					if !summary.reviewReasons.isEmpty {
						reviewButton
					}
				}
				.sheet(isPresented: $showingReview) {
					reviewSheet
				}
			}
		}
	}

	private var reviewButton: some View {
		Button {
			showingReview = true
		} label: {
			HStack(alignment: .firstTextBaseline, spacing: 7) {
				Image(systemSymbol: demoMode.warningSymbol)
					.foregroundStyle(demoMode.warningColor)
					.accessibilityHidden(true)
				Text(demoMode.warningText(String(localized: "Review before logging")))
					.fixedSize(horizontal: false, vertical: true)
				Image(systemSymbol: .chevronForward)
					.foregroundStyle(.secondary)
					.accessibilityHidden(true)
			}
			.font(.customFont(fontFamily, style: .caption, weight: .semibold))
			.foregroundStyle(.primary)
			.padding(.horizontal, 10)
			.padding(.vertical, 7)
			.background(demoMode.warningColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
			.frame(minHeight: 44)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}

	private var reviewSheet: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					Text(demoMode.name(medicationName))
						.font(.customFont(fontFamily, style: .title3, weight: .semibold))
						.noTruncate()
						.accessibilityAddTraits(.isHeader)

					if demoMode.isEnabled {
						Text(demoMode.warningPrivacyDetail)
							.font(.customFont(fontFamily, style: .body))
					} else if summary.reviewReasons.isEmpty {
						Text("Dose warning no longer applies")
							.font(.customFont(fontFamily, style: .body))
					} else {
						ForEach(summary.reviewReasons, id: \.self) { reason in
							Label {
								Text(reason)
									.fixedSize(horizontal: false, vertical: true)
							} icon: {
								Image(systemSymbol: demoMode.warningSymbol)
									.foregroundStyle(demoMode.warningColor)
									.accessibilityHidden(true)
							}
							.font(.customFont(fontFamily, style: .body))
						}
						if let nextWindowText = summary.nextWindowText {
							Text(nextWindowText)
								.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
						}
					}

					Text("Based only on your saved limits and logged doses. Follow your prescription and care instructions.")
						.font(.customFont(fontFamily, style: .footnote))
						.foregroundStyle(.secondary)
				}
				.frame(maxWidth: 560, alignment: .leading)
				.padding(20)
				.frame(maxWidth: .infinity)
			}
			.customNavigationTitle("Dose Check", displayMode: .inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(role: .close) { showingReview = false }
						.accessibilityLabel("Close")
				}
			}
		}
		.presentationDetents([.medium, .large])
	}
}
