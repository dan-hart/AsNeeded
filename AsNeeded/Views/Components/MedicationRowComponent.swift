import ANModelKit
import SFSafeSymbols
import SwiftUI

struct MedicationRowComponent: View {
	@ObservedObject private var demoMode = DemoModeState.shared
    let medication: ANMedicationConcept
	var statusSummary: MedicationStatusSummaryService.CardSummary?
    var onLogTapped: () -> Void = {}
	var onOpen: (() -> Void)?
	var onQuickLog: (() async -> Bool)?
    var onAppearanceChanged: ((String?, String?) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.editMode) private var editMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.fontFamily) private var fontFamily
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingAppearancePicker = false
    @State private var tempSelectedColor: String?
    @State private var tempSelectedSymbol: String?
    private let hapticsManager = HapticsManager.shared

    private let rowPadding: CGFloat = 16
    @ScaledMetric private var medicationIconSize: CGFloat = 40

    var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 10) {
				if !dynamicTypeSize.isAccessibilitySize, editMode?.wrappedValue != .active {
					medicationIcon.frame(minWidth: 44, minHeight: 44)
				}
				VStack(alignment: .leading, spacing: 4) {
					medicationHeader
					if editMode?.wrappedValue != .active {
						lastDose
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			if editMode?.wrappedValue != .active {
				medicationDetails
				if !medication.isArchived {
					logButton
				}
			}
		}
		.padding(dynamicTypeSize.isAccessibilitySize ? rowPadding : 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(colorScheme == .dark ?
                    Color(uiColor: .secondarySystemGroupedBackground) :
                    Color.white
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.15 : 0.06),
                    radius: 8,
                    x: 0,
                    y: 3
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.1 : 0.5),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
        )
        .padding(.horizontal, 4)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: editMode?.wrappedValue)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Medication: \(medication.demoDisplayName)")
		.accessibilityAction(named: "View details") { if editMode?.wrappedValue != .active { onOpen?() } }
	}

	// MARK: - View Components
	@ViewBuilder
	private var lastDose: some View {
		if let event = statusSummary?.lastDose {
			VStack(alignment: .leading, spacing: 2) {
				Text("Last logged · \(event.recordedAmountText(mode: .friendly, demo: demoMode.isEnabled))")
					.font(.customFont(fontFamily, style: .subheadline, weight: .medium))
				Text(event.date.formatted(date: .abbreviated, time: .shortened))
					.font(.customFont(fontFamily, style: .subheadline))
					.foregroundStyle(.secondary)
			}
			.accessibilityElement(children: .combine)
		} else {
			Text("No doses logged yet")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
		}
	}

    private var medicationIcon: some View {
        Button {
			guard !demoMode.isEnabled else { return }
            hapticsManager.lightImpact()
            tempSelectedColor = medication.displayColorHex
            tempSelectedSymbol = medication.symbolInfo?.name
            showingAppearancePicker = true
        } label: {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                medication.demoDisplayColor.opacity(0.15),
                                medication.demoDisplayColor.opacity(0.08),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: medicationIconSize, height: medicationIconSize)

                Image(systemName: medication.demoDisplaySymbol)
                    .font(.title3.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(medication.demoDisplayColor)
            }
        }
        .buttonStyle(.plain)
		.disabled(demoMode.isEnabled)
		.accessibilityHidden(demoMode.isEnabled)
        .accessibilityLabel("Change medication appearance")
        .accessibilityHint("Tap to change the color and symbol for \(medication.demoDisplayName)")
        .sheet(isPresented: $showingAppearancePicker) {
            medicationAppearanceSheet
        }
    }

    private var medicationHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
				CopyableText(
					medication.demoDisplayName,
					font: .customFont(fontFamily, style: .headline, weight: .bold),
					color: .primary,
					onTap: { if editMode?.wrappedValue != .active { onOpen?() } }
				)
                    .accessibilityAddTraits(.isHeader)

                if medication.isArchived {
                    Image(systemSymbol: .archiveboxFill)
                        .font(.customFont(fontFamily, style: .caption, weight: .medium))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Archived")
                }
            }

            if !medication.clinicalName.isEmpty && medication.clinicalName != medication.displayName {
                CopyableText(
                    medication.demoClinicalName,
                    font: .customFont(fontFamily, style: .caption),
                    color: .secondary,
					onTap: { if editMode?.wrappedValue != .active { onOpen?() } }
                )
            }
        }
    }

	private var medicationDetails: some View {
		VStack(alignment: .leading, spacing: 6) {
			if let quantity = medication.quantity {
				HStack(spacing: 6) {
					Image(systemSymbol: .squareStack3dUp)
						.font(.caption2.weight(.semibold))
						.foregroundStyle(quantityColor(for: quantity))
						.accessibilityHidden(true)

					Text(quantityText(for: quantity))
						.font(.customFont(fontFamily, style: .caption, weight: .semibold))
						.fontDesign(.rounded)
						.foregroundStyle(quantityColor(for: quantity))
				}
				.padding(.horizontal, 10)
				.padding(.vertical, 5)
				.background(Capsule().fill(quantityColor(for: quantity).opacity(0.12)))
				.accessibilityLabel(quantityText(for: quantity))
			}

			if !demoMode.isEnabled, let nextWindowText = statusSummary?.nextWindowText {
				Text(nextWindowText)
					.font(.customFont(fontFamily, style: .caption2))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}

			if let statusSummary, !medication.isArchived {
				DoseReviewButton(medicationName: medication.displayName, summary: statusSummary)
			}
		}
	}

	@ViewBuilder
	private var logButton: some View {
		let foreground = medication.demoDisplayColor.dynamicFilledButtonForeground
		let label = Text("Log Dose")
			.font(.customFont(fontFamily, style: .headline, weight: .semibold))
			.foregroundStyle(foreground)
			.padding(.vertical, 10)
			.frame(maxWidth: .infinity, minHeight: 44)
			.background(medication.demoDisplayColor.dynamicFilledButtonBackground, in: RoundedRectangle(cornerRadius: 14))
			.contentShape(Rectangle())

		if QuickLogHintPolicy.canQuickLogFromCard(medication), let onQuickLog {
			label
				.modifier(QuickLogActions(cornerRadius: 14, color: foreground,
					onSelect: onLogTapped, onQuickLog: onQuickLog))
				.accessibilityLabel("Log Dose for \(medication.demoDisplayName)")
		} else {
			Button(action: onLogTapped) { label }
				.buttonStyle(.plain)
				.accessibilityLabel("Log Dose for \(medication.demoDisplayName)")
				.accessibilityHint("Review the amount and time before saving.")
		}
	}

	// MARK: - Helper Methods
    private func quantityColor(for quantity: Double) -> Color {
        if quantity < 10 {
            return .red
        } else if quantity < 30 {
            return .orange
        } else {
            return .green
        }
    }

    private func quantityText(for quantity: Double) -> String {
		let unitForStock = medication.prescribedUnit ?? .unit
		let friendly = demoMode.isEnabled ? nil : FriendlyDoseConversionService.text(
			for: .init(amount: quantity, unit: unitForStock), mode: .friendly, using: medication.friendlyDoseConversion)
		let value = if demoMode.isEnabled {
			ANUnitConcept.unit.localizedCompactAmount(for: quantity)
		} else {
			friendly ?? medication.prescribedUnit.map { $0.localizedCompactAmount(for: quantity) } ?? quantity.formattedAmount
		}
		return String(localized: "\(String(localized: "Remaining")): \(value)", comment: "Stock quantity label. The second interpolation is the complete localized quantity and unit. Use a count-neutral category label, not a verb agreeing with the hidden quantity.")
    }

    // MARK: - Medication Appearance Sheet

    private var medicationAppearanceSheet: some View {
        MedicationAppearancePickerComponent(
            medication: medication,
            selectedColorHex: $tempSelectedColor,
            selectedSymbol: $tempSelectedSymbol,
            onSave: {
                onAppearanceChanged?(tempSelectedColor, tempSelectedSymbol)
                showingAppearancePicker = false
            },
            onCancel: {
                tempSelectedColor = medication.displayColorHex
                tempSelectedSymbol = medication.symbolInfo?.name
                showingAppearancePicker = false
            }
        )
    }
}

#if DEBUG
    #Preview("Medication Row Samples") {
        List {
            MedicationRowComponent(medication: ANMedicationConcept(
                clinicalName: "Lisinopril",
                nickname: "Blood Pressure",
                quantity: 28.5,
                initialQuantity: 90.0,
                lastRefillDate: Calendar.current.date(byAdding: .day, value: -15, to: Date()),
                nextRefillDate: Calendar.current.date(byAdding: .day, value: 5, to: Date()),
                prescribedUnit: .tablet,
                prescribedDoseAmount: 10.0
            )) {
                print("Log dose tapped")
            }

            MedicationRowComponent(medication: ANMedicationConcept(
                clinicalName: "Albuterol Inhaler",
                nickname: "Rescue Inhaler",
                quantity: 5,
                initialQuantity: 60,
                lastRefillDate: Calendar.current.date(byAdding: .day, value: -30, to: Date()),
                nextRefillDate: Calendar.current.date(byAdding: .day, value: -5, to: Date()),
                prescribedUnit: .puff,
                prescribedDoseAmount: 2.0
            )) {
                print("Log dose tapped")
            }

            MedicationRowComponent(medication: ANMedicationConcept(
                clinicalName: "Vitamin D3",
                nickname: "",
                quantity: 45,
                initialQuantity: 60,
                lastRefillDate: Calendar.current.date(byAdding: .day, value: -10, to: Date()),
                nextRefillDate: Calendar.current.date(byAdding: .day, value: 20, to: Date()),
                prescribedUnit: .tablet,
                prescribedDoseAmount: 1000.0
            )) {
                print("Log dose tapped")
            }
        }
        .listStyle(.plain)
    }

    #Preview("Single Row") {
        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Lisinopril",
            nickname: "Blood Pressure Med",
            quantity: 15,
            initialQuantity: 30,
            prescribedUnit: .tablet,
            prescribedDoseAmount: 10.0
        )) {
            print("Log dose tapped")
        }
        .padding()
    }
#endif
