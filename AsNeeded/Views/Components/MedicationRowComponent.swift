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
    @Environment(\.fontFamily) private var fontFamily
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingAppearancePicker = false
    @State private var tempSelectedColor: String?
    @State private var tempSelectedSymbol: String?
    private let hapticsManager = HapticsManager.shared

	private let cardInset: CGFloat = 16
	@ScaledMetric private var medicationIconSize: CGFloat = 40

	private var isEditing: Bool { editMode?.wrappedValue == .active }
	private var stacksStatus: Bool { dynamicTypeSize >= .xxLarge }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			identityHeader
			if !isEditing {
				cardBody
			}
		}
		.glassCard(padding: 0)
		.padding(.horizontal, 4)
		.animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: editMode?.wrappedValue)
		.accessibilityElement(children: .contain)
		.accessibilityLabel("Medication: \(medication.demoDisplayName)")
		.accessibilityAction(named: "View details") { if !isEditing { onOpen?() } }
	}

	private var identityHeader: some View {
		HStack(alignment: .center, spacing: 12) {
			if !dynamicTypeSize.isAccessibilitySize, !isEditing {
				medicationIcon
					.frame(minWidth: 44, minHeight: 44)
			}
			medicationHeader
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(.horizontal, cardInset)
		.padding(.top, cardInset)
		.padding(.bottom, 12)
	}

	private var cardBody: some View {
		VStack(alignment: .leading, spacing: 10) {
			statusPanel
			doseGuidance
			if !medication.isArchived {
				logButton
			}
		}
		.padding([.horizontal, .bottom], cardInset)
	}

	@ViewBuilder
	private var doseGuidance: some View {
		let nextWindow = demoMode.isEnabled ? nil : statusSummary?.nextWindowDate
		if nextWindow != nil || (statusSummary != nil && !medication.isArchived) {
			let layout = stacksStatus
				? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
				: AnyLayout(HStackLayout(alignment: .center, spacing: 8))
			layout {
				if let nextWindow {
					DoseTimestampButton(date: nextWindow, context: .doseWindow)
						.id(nextWindow)
						.frame(maxWidth: stacksStatus ? nil : .infinity, alignment: .leading)
				}
				if let statusSummary, !medication.isArchived {
					DoseReviewButton(medicationName: medication.displayName, summary: statusSummary, compactLabel: nextWindow != nil)
				}
			}
		}
	}

	private var statusPanel: some View {
		let layout = stacksStatus
			? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
			: AnyLayout(HStackLayout(alignment: .center, spacing: 14))
		return layout {
			lastDose
				.frame(maxWidth: .infinity, alignment: .leading)
			if let quantity = medication.quantity {
				if !stacksStatus {
					Divider()
						.frame(height: 32)
						.accessibilityHidden(true)
				}
				stockSummary(quantity)
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
		.background(Color(uiColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 14))
	}

	private func stockSummary(_ quantity: Double) -> some View {
		VStack(alignment: .leading, spacing: 3) {
			Text("Remaining")
				.font(.customFont(fontFamily, style: .caption))
				.foregroundStyle(.secondary)
			HStack(spacing: 5) {
				Image(systemSymbol: .squareStack3dUp)
					.font(.caption2.weight(.semibold))
					.foregroundStyle(quantityColor(for: quantity))
					.accessibilityHidden(true)
				Text(verbatim: quantityValue(for: quantity))
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					.foregroundStyle(.primary)
			}
		}
		.fixedSize(horizontal: false, vertical: true)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(quantityText(for: quantity))
	}

	// MARK: - View Components
	@ViewBuilder
	private var lastDose: some View {
		if let event = statusSummary?.lastDose {
			DoseTimestampButton(
				date: event.date,
				heading: Text("Last logged · \(event.recordedAmountText(mode: .friendly, demo: demoMode.isEnabled))")
			)
			.id(event.id)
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
					font: .customFont(fontFamily, style: isEditing ? .headline : .title3, weight: .bold),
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

		if let onQuickLog {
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

    private func quantityValue(for quantity: Double) -> String {
		let unitForStock = medication.prescribedUnit ?? .unit
		let friendly = demoMode.isEnabled ? nil : FriendlyDoseConversionService.text(
			for: .init(amount: quantity, unit: unitForStock), mode: .friendly, using: medication.friendlyDoseConversion)
		return if demoMode.isEnabled {
			ANUnitConcept.unit.localizedCompactAmount(for: quantity)
		} else {
			friendly ?? medication.prescribedUnit.map { $0.localizedCompactAmount(for: quantity) } ?? quantity.formattedAmount
		}
	}

	private func quantityText(for quantity: Double) -> String {
		String(localized: "\(String(localized: "Remaining")): \(quantityValue(for: quantity))", comment: "Stock quantity label. The second interpolation is the complete localized quantity and unit. Use a count-neutral category label, not a verb agreeing with the hidden quantity.")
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
