import ANModelKit
import Combine
import SwiftUI
import WatchKit

struct DoseLoggerView: View {
	@Environment(\.colorScheme) private var colorScheme
	private let initialMedication: WatchMedication
	@Binding var doseAmount: Double
	@EnvironmentObject var sender: WCSender
	@Environment(\.dismiss) private var dismiss
	@State private var selectedUnit: String
	@State private var conversion: ANFriendlyDoseConversion?
	@State private var displayMode: DoseDisplayMode = .friendly
	@State private var needsReview = false
	@State private var isLogging = false
	@State private var eventID = UUID()
	@State private var loggedAt: Date?
	@State private var isQueued = false
	@State private var now = Date()

	private let availableUnits = ["tablet", "capsule", "mg", "mL", "puff", "dose", "unit"]
	private let eligibilityTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

	init(medication: WatchMedication, doseAmount: Binding<Double>) {
		initialMedication = medication
		_doseAmount = doseAmount
		// Use prescribed unit from medication
		_selectedUnit = State(initialValue: medication.friendlyStoredUnit?.rawValue ?? medication.prescribedUnit ?? "dose")
		_conversion = State(initialValue: medication.friendlyDoseConversion)
	}

	private var medication: WatchMedication {
		sender.medications.first { $0.id == initialMedication.id } ?? initialMedication
	}

	var body: some View {
		let canTakeNow = medication.canTake(at: now)

		NavigationStack {
			ScrollView {
				VStack(spacing: 16) {
					// Medication name
					Text(medication.displayName)
						.font(.headline)
						.multilineTextAlignment(.center)
						.padding(.bottom, 8)

					if !canTakeNow {
						Label(medication.nextDoseDate == nil ? medication.statusMessage ?? String(localized: "Review saved limits") : nextDoseLabel, systemImage: "clock.fill")
							.font(.caption)
							.foregroundColor(.orange)
						VStack(alignment: .leading, spacing: 2) {
							Text("Follow your prescription and care instructions.")
							Text("Consult a licensed medical professional before making any changes to your medication.")
						}
						.font(.caption2)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
					} else if medication.lowStock || medication.refillSoon {
						Label(medication.lowStock ? String(localized: "Low stock") : String(localized: "Refill soon"), systemImage: medication.lowStock ? "exclamationmark.triangle.fill" : "shippingbox.fill")
							.font(.caption)
							.foregroundColor(medication.lowStock ? .orange : .yellow)
					}

					// Dose amount selector
					VStack(alignment: .leading, spacing: 8) {
						HStack {
							Text("Amount")
								.font(.caption)
								.foregroundColor(.secondary)
							Spacer()
							if let prescribedAmount = medication.prescribedDoseAmount, medication.friendlyHasDefault != false {
								Group {
									if conversion != nil {
										let quantity = medication.doseText(prescribedAmount, unit: medication.prescribedUnit ?? selectedUnit)
										Text("Prescribed: \(quantity)")
									} else {
										Text("Prescribed: \(prescribedAmount.approximateFormattedAmount)")
									}
								}
								.font(.caption2)
								.foregroundColor(.secondary)
							}
						}

						if let conversion {
							Picker("Dose units", selection: $displayMode) {
								ForEach(DoseDisplayMode.allCases, id: \.self) { mode in
									Text(mode.title).tag(mode)
								}
							}
							if let stored = ANUnitConcept(rawValue: selectedUnit),
								let equivalent = FriendlyDoseConversionService.text(for: .init(amount: doseAmount, unit: stored),
									mode: displayMode == .friendly ? .measured : .friendly, using: conversion) {
								Text(equivalent).font(.caption2).foregroundStyle(.secondary)
							}
						}

						Text(formattedDose)
							.font(.title2)
							.fontWeight(.semibold)
							.frame(maxWidth: .infinity)
						HStack {
							Button {
								stepDose(by: -0.25)
								WKInterfaceDevice.current().play(.click)
							} label: {
								Image(systemName: "minus")
									.frame(minWidth: 44, minHeight: 44)
							}
							.accessibilityLabel("Decrease amount")
							.font(.title2)
							.background(Color.gray.opacity(0.2))
							.cornerRadius(8)

							Spacer()

							Button {
								stepDose(by: 0.25)
								WKInterfaceDevice.current().play(.click)
							} label: {
								Image(systemName: "plus")
									.frame(minWidth: 44, minHeight: 44)
							}
							.accessibilityLabel("Increase amount")
							.font(.title2)
							.background(Color.gray.opacity(0.2))
							.cornerRadius(8)
						}
					}
					.padding()
					.background(Color.gray.opacity(0.2))
					.cornerRadius(12)
					.disabled(isLogging || isQueued)

					// Unit selector - show only if no prescribed unit
					Group {
						if conversion != nil {
							EmptyView()
						} else if medication.prescribedUnit == nil {
							VStack(alignment: .leading, spacing: 8) {
								Text("Unit")
									.font(.caption)
									.foregroundColor(.secondary)

								Picker("Unit", selection: $selectedUnit) {
									ForEach(availableUnits, id: \.self) { unit in
										Text(WatchMedication.localizedUnit(unit)).tag(unit)
									}
								}
								.pickerStyle(WheelPickerStyle())
								.frame(height: 80)
							}
						} else {
							// Show prescribed unit as read-only
							HStack {
								Text("Unit")
									.font(.caption)
									.foregroundColor(.secondary)
								Spacer()
								Text(WatchMedication.localizedUnit(selectedUnit))
									.font(.headline)
							}
						}
					}
					.padding()
					.background(Color.gray.opacity(0.2))
					.cornerRadius(12)
					.disabled(isLogging || isQueued)

					// Log button
					if let message = sender.actionMessage {
						Text(message)
							.font(.caption)
							.fixedSize(horizontal: false, vertical: true)
					}
					Button(action: logDose) {
						if isLogging {
							HStack {
								ProgressView()
									.scaleEffect(0.8)
								Text("Logging...")
							}
						} else {
							HStack {
								Image(systemName: "checkmark.circle.fill")
								Text(isQueued ? String(localized: "Waiting to Sync") : String(localized: "Log Dose"))
							}
						}
					}
					.frame(maxWidth: .infinity)
					.padding()
					.background(isLogging ? Color.gray : Color.accent)
					.foregroundStyle(colorScheme == .dark ? .black : .white)
					.cornerRadius(12)
					.disabled(isLogging || isQueued || needsReview || (conversion != nil && (!doseAmount.isFinite || doseAmount <= 0)))
				}
				.padding()
			}
			.navigationTitle("Log Dose")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
						Button(isQueued ? String(localized: "Close") : String(localized: "Cancel")) {
						dismiss()
					}
					.disabled(isLogging)
				}
			}
		}
		.onAppear {
			sender.actionMessage = nil
			if conversion != nil, initialMedication.friendlyHasDefault == false { doseAmount = 0 }
		}
		.onChange(of: medication.friendlyDoseConversion) { _, updated in
			if needsReview { refreshConversion(updated) }
		}
		.onChange(of: medication.friendlyStoredUnit) { _, _ in
			if needsReview { refreshConversion(medication.friendlyDoseConversion) }
		}
		.onChange(of: sender.doseResults[eventID]) { _, result in
			guard let result else { return }
			sender.consumeDoseResult(eventID)
			if result == .saved {
				WKInterfaceDevice.current().play(.success)
				dismiss()
			} else if result == .conversionChanged {
				reviewChangedConversion()
			} else {
				isQueued = false
			}
		}
		.onReceive(eligibilityTimer) { now = $0 }
	}

	private func logDose() {
		guard !isLogging else { return }
		isLogging = true

		if loggedAt == nil { loggedAt = Date() }
		var eventData = medication.dosePayload(amount: doseAmount, unit: selectedUnit, conversion: conversion)
		eventData[SharedPlatformContracts.WatchMessage.eventID] = eventID.uuidString
		eventData[SharedPlatformContracts.WatchMessage.date] = loggedAt ?? Date()

		Task {
			let outcome = await sender.sendAction(key: SharedPlatformContracts.WatchMessage.logDose, value: eventData)
			isLogging = false
			switch outcome {
			case .saved:
				WKInterfaceDevice.current().play(.success)
				dismiss()
			case .queued:
				isQueued = true
			case .conversionChanged:
				reviewChangedConversion()
			case .failed:
				break
			}
		}
	}

	private var formattedDose: String {
		if let conversion, let unit = ANUnitConcept(rawValue: selectedUnit),
			let text = FriendlyDoseConversionService.text(for: .init(amount: doseAmount, unit: unit), mode: displayMode, using: conversion) {
			return text
		}
		return doseAmount.approximateFormattedAmount
	}

	private func stepDose(by delta: Double) {
		if let conversion, let unit = ANUnitConcept(rawValue: selectedUnit) {
			// Use friendly steps, expressing the same resulting dose in either display mode.
			let current = FriendlyDoseConversionService.amount(for: .init(amount: doseAmount, unit: unit), mode: .friendly, using: conversion) ?? 0
			doseAmount = FriendlyDoseConversionService.dose(max(0.25, current + delta), mode: .friendly,
				using: conversion, storedUnit: unit)?.amount ?? doseAmount
		} else {
			doseAmount = delta < 0 ? max(0.25, doseAmount + delta) : doseAmount + delta
		}
	}

	private func reviewChangedConversion() {
		isQueued = false
		needsReview = true
		eventID = UUID()
		loggedAt = nil
		if medication.friendlyDoseConversion != conversion ||
			medication.friendlyStoredUnit?.rawValue != selectedUnit {
			refreshConversion(medication.friendlyDoseConversion)
		}
	}

	private func refreshConversion(_ updated: ANFriendlyDoseConversion?) {
		conversion = updated
		selectedUnit = medication.friendlyStoredUnit?.rawValue ?? medication.prescribedUnit ?? "dose"
		doseAmount = medication.friendlyHasDefault == false ? 0 : medication.prescribedDoseAmount ?? 0
		needsReview = false
	}

	private var nextDoseLabel: String {
		guard let nextDoseDate = medication.nextDoseDate else {
			return String(localized: "This medication is not ready yet.")
		}

		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .short
		return String(localized: "Saved interval ends \(formatter.localizedString(for: nextDoseDate, relativeTo: now))")
	}
}

#if DEBUG
	#Preview {
		DoseLoggerView(
			medication: WatchMedication(
				id: UUID(),
				displayName: "Ibuprofen",
				quantity: 24,
				prescribedDoseAmount: 2.0,
				prescribedUnit: "tablet"
			),
			doseAmount: .constant(2.0)
		)
	}
#endif
