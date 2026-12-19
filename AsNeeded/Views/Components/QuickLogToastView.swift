import Accessibility
import ANModelKit
import SFSafeSymbols
import SwiftUI

/// A compact toast notification for quick dose logging confirmation
///
/// **Appearance:**
/// - Compact top-aligned toast with glass morphism
/// - Checkmark success indicator
/// - Medication-themed color accent
/// - Manual dismiss button
/// - Scrollable details with persistent dismiss and undo controls
///
/// **Use Cases:**
/// - Quick action confirmations
/// - Medication dose logging feedback
/// - Non-intrusive success messages
struct QuickLogToastView: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	let medicationName: String
	let doseAmount: Double
	let doseUnit: ANUnitConcept
	let accentColor: Color
	let isVisible: Bool
	var feedback: QuickLogFeedbackService.Feedback?
	var isUndoing = false
	let onDismiss: () -> Void
	var onUndo: ((UUID) -> Void)?

	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.locale) private var locale
	private let toastPadding: CGFloat = 16
	private let contentSpacing: CGFloat = 12
	@ScaledMetric private var iconSize: CGFloat = 24
	private let dismissButtonSize: CGFloat = 44
	private let toastCornerRadius: CGFloat = 16
	private let topPadding: CGFloat = 60

	var body: some View {
		if isVisible {
			GeometryReader { geometry in
				let topInset = min(topPadding, geometry.size.height * 0.1)
				ScrollView {
				VStack(spacing: 12) {
					VStack(alignment: .leading, spacing: contentSpacing) {
						HStack(alignment: .top, spacing: contentSpacing) {
							Image(systemSymbol: toneIcon)
								.font(.customFont(fontFamily, style: .title3))
								.foregroundStyle(toneColor)
								.accessibilityHidden(true)

							Spacer(minLength: 8)

							Button(action: onDismiss) {
								Image(systemSymbol: .xmark)
									.font(.customFont(fontFamily, style: .caption, weight: .semibold))
									.foregroundStyle(.secondary)
									.frame(width: dismissButtonSize, height: dismissButtonSize)
									.contentShape(Circle())
							}
							.buttonStyle(.plain)
							.accessibilityLabel("Dismiss")
						}

						ViewThatFits(in: .vertical) {
							messageContent
							ScrollView {
								messageContent
							}
							.scrollBounceBehavior(.basedOnSize)
						}
						.frame(maxHeight: max(32, (geometry.size.height - topInset) * 0.5 - 100))

						if let eventID = feedback?.undoEventID, let onUndo {
							Button {
								onUndo(eventID)
							} label: {
								Label("Undo log", systemSymbol: .arrowCounterclockwise)
									.font(.customFont(fontFamily, style: .caption, weight: .semibold))
									.foregroundStyle(toneColor.dynamicFilledButtonForeground)
									.frame(maxWidth: .infinity)
									.padding(.vertical, 8)
									.frame(minHeight: 44)
									.background(
										RoundedRectangle(cornerRadius: 10, style: .continuous)
											.fill(toneColor.dynamicFilledButtonBackground)
									)
							}
							.buttonStyle(.plain)
							.disabled(isUndoing)
							.accessibilityHint("Removes the dose event and restores the medication quantity")
						}
					}
					.padding(toastPadding)
					.background(
						RoundedRectangle(cornerRadius: toastCornerRadius, style: .continuous)
							.fill(.regularMaterial)
							.shadow(color: .black.opacity(0.1), radius: 12, y: 4)
							.overlay(
								RoundedRectangle(cornerRadius: toastCornerRadius, style: .continuous)
									.strokeBorder(
										LinearGradient(
											colors: [.white.opacity(0.5), .clear],
											startPoint: .topLeading,
											endPoint: .bottomTrailing
										),
										lineWidth: 0.5
									)
							)
					)
					.padding(.horizontal, toastPadding)
					.padding(.top, topInset)

				}
				}
				.scrollBounceBehavior(.basedOnSize)
			}
			.transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
			.animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: isVisible)
			.zIndex(1000)
			.accessibilityElement(children: .contain)
			.onChange(of: feedback?.undoEventID) { previousID, eventID in
				if previousID != nil, eventID == nil, feedback != nil {
					AccessibilityNotification.Announcement(titleText).post()
				}
			}
		}
	}

	// MARK: - Helper Methods
	private var messageContent: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(titleText)
				.font(.customFont(fontFamily, style: .caption, weight: .semibold))
				.foregroundStyle(toneColor)
			if showsDemoWarning {
				Text("Dose logged")
					.font(.customFont(fontFamily, style: .caption, weight: .medium))
					.foregroundStyle(.secondary)
			}
			Text(messageText)
				.font(.customFont(fontFamily, style: .subheadline, weight: .bold))
				.foregroundStyle(.primary)
				.noTruncate()
			if !demoMode.isEnabled, let detail = feedback?.detail, !detail.isEmpty {
				Text(detail)
					.font(.customFont(fontFamily, style: .caption, weight: .medium))
					.foregroundStyle(.secondary)
					.noTruncate()
			}
			if !demoMode.isEnabled, let nextWindowText = feedback?.nextWindowText {
				Text(nextWindowText)
					.font(.customFont(fontFamily, style: .caption, weight: .semibold))
					.foregroundStyle(toneColor)
					.noTruncate()
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.accessibilityElement(children: .combine)
	}

	private var formattedDose: String {
		demoMode.displayUnit(doseUnit).localizedCompactAmount(for: doseAmount, locale: locale)
	}

	private var showsDemoWarning: Bool {
		demoMode.isEnabled && (feedback?.tone == .caution || feedback?.tone == .warning)
	}

	private var titleText: String {
		if showsDemoWarning { return demoMode.warningTitle }
		return feedback?.title ?? String(localized: "Logged")
	}

	private var messageText: String {
		if !demoMode.isEnabled, let feedback {
			return feedback.message
		}
		if feedback?.isRemoval == true { return demoMode.name(medicationName) }
		return String(localized: "\(formattedDose) · \(demoMode.name(medicationName))", locale: locale)
	}

	private var toneColor: Color {
		if showsDemoWarning { return demoMode.warningColor }
		let presentedAccent = demoMode.medicationColor(accentColor)
		guard let feedback else { return presentedAccent }

		switch feedback.tone {
		case .success:
			return presentedAccent
		case .caution:
			return .orange
		case .warning:
			return .red
		}
	}

	private var toneIcon: SFSymbol {
		if showsDemoWarning { return demoMode.warningSymbol }
		guard let feedback else { return .checkmarkCircleFill }

		switch feedback.tone {
		case .success:
			return .checkmarkCircleFill
		case .caution:
			return .exclamationmarkTriangleFill
		case .warning:
			return .exclamationmarkTriangleFill
		}
	}
}

#if DEBUG
	#Preview("Quick Log Toast") {
		ZStack {
			Color(.systemGroupedBackground)
				.ignoresSafeArea()

			QuickLogToastView(
				medicationName: "Lisinopril",
				doseAmount: 2,
				doseUnit: .tablet,
				accentColor: .blue,
				isVisible: true,
				onDismiss: {}
			)
		}
	}

	#Preview("Quick Log Toast - Decimal Dose") {
		ZStack {
			Color(.systemGroupedBackground)
				.ignoresSafeArea()

			QuickLogToastView(
				medicationName: "Albuterol Inhaler",
				doseAmount: 1.5,
				doseUnit: .puff,
				accentColor: .purple,
				isVisible: true,
				onDismiss: {}
			)
		}
	}
#endif
