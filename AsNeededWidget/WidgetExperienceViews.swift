import ANModelKit
import Foundation
import SFSafeSymbols
import SwiftUI
import WidgetKit

private func widgetQuantity(_ amount: Double, unit: ANUnitConcept?, conversion: ANFriendlyDoseConversion? = nil) -> String {
	if let conversion, let unit,
		let value = FriendlyDoseConversionService.text(for: .init(amount: amount, unit: unit), mode: .friendly, using: conversion) {
		return value
	}
	return unit?.localizedCompactAmount(for: amount) ?? amount.formattedAmount
}

struct MedicationExperienceView: View {
	let entry: WidgetExperienceEntry
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.widgetFamily) private var family
	@Environment(\.dynamicTypeSize) private var typeSize
	private var projection: WidgetExperienceProjection { entry.projection }
	private var selected: WidgetExperienceProjection.Medication? {
		projection.medications.first { $0.id == (entry.selectedID ?? projection.automaticID) }
	}
	var body: some View {
		Group {
			if projection.state != .populated {
				WidgetEmptyView(state: projection.state)
			} else if family == .systemSmall, let medication = selected {
				VStack(alignment: .leading, spacing: 8) {
					WidgetMedicationHeading(medication: medication, name: projection.visibleName(for: medication))
					Spacer(minLength: 0)
					WidgetMedicationFacts(medication: medication, compact: typeSize.isAccessibilitySize)
				}
				.widgetURL(WidgetNavigationRoute.medication(medication.id).url)
			} else {
				VStack(alignment: .leading, spacing: 8) {
					HStack {
						Text(entry.selectedID == nil ? String(localized: "Medications") : String(localized: "Medication"))
							.font(.customFont(fontFamily, style: .headline))
						Spacer(minLength: 0)
						WidgetRouteLink(route: .logDose(entry.selectedID)) {
							Label("Log Dose", systemSymbol: .plusCircleFill)
								.font(.customFont(fontFamily, style: .caption, weight: .semibold))
						}
					}
					if entry.selectedID != nil, let medication = selected {
						WidgetRouteLink(route: .medication(medication.id)) {
							VStack(alignment: .leading, spacing: 8) {
								WidgetMedicationHeading(medication: medication, name: projection.visibleName(for: medication))
								WidgetMedicationFacts(medication: medication, compact: false)
							}
						}
					} else {
						ForEach(Array(projection.medications.prefix(rowLimit))) { medication in
							WidgetRouteLink(route: .medication(medication.id)) {
								HStack(alignment: .top, spacing: 8) {
									WidgetMedicationHeading(medication: medication, name: projection.visibleName(for: medication))
									Spacer(minLength: 0)
									WidgetMedicationFacts(medication: medication, compact: true)
								}
							}
							if medication.id != projection.medications.prefix(rowLimit).last?.id { Divider() }
						}
					}
					Spacer(minLength: 0)
				}
				.widgetURL(WidgetNavigationRoute.medications.url)
			}
		}
		.tint(Color.accentColor)
	}
	private var rowLimit: Int {
		if typeSize.isAccessibilitySize { return family == .systemLarge ? 2 : 1 }
		return family == .systemLarge ? 5 : 2
	}
}

struct WidgetMedicationHeading: View {
	let medication: WidgetExperienceProjection.Medication
	let name: String
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.widgetRenderingMode) private var renderingMode
	var body: some View {
		HStack(alignment: .top, spacing: 6) {
			Image(systemSymbol: SFSymbol(rawValue: medication.symbol))
				.font(.customFont(fontFamily, style: .title3))
				.foregroundStyle(renderingMode == .fullColor ? (medication.colorHex.flatMap { Color(hex: $0) } ?? .accentColor) : .primary)
				.widgetAccentable()
				.accessibilityHidden(true)
			Text(name)
				.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
				.noTruncate()
				.privacySensitive()
		}
	}
}

struct WidgetMedicationFacts: View {
	let medication: WidgetExperienceProjection.Medication
	let compact: Bool
	@Environment(\.fontFamily) private var fontFamily
	var body: some View {
		VStack(alignment: .leading, spacing: 3) {
			if let last = medication.lastDose {
				Text("Last logged \(last, style: .relative) ago")
			} else { Text("No doses logged") }
			if let next = medication.nextWindow {
				if Calendar.current.isDateInToday(next) { Text("Saved window \(next, style: .time)") }
				else { Text("Saved window \(next, format: .dateTime.weekday(.abbreviated).hour().minute())") }
			} else if medication.timingUnknown {
				Text("Review timing in app")
			} else if let supply = medication.supply {
				Text("\(String(localized: "Remaining")): \(widgetQuantity(supply, unit: medication.supplyUnit, conversion: medication.supplyConversion))")
			}
			if !compact, let refill = medication.refillDate {
				Text("Refill \(refill, style: .date)")
			}
		}
		.font(.customFont(fontFamily, style: compact ? .caption2 : .caption))
		.foregroundStyle(.secondary)
		.privacySensitive()
	}
}

struct WidgetEmptyView: View {
	let state: WidgetExperienceProjection.State
	@Environment(\.fontFamily) private var fontFamily
	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Image(systemSymbol: .pillsFill).foregroundStyle(.secondary).accessibilityHidden(true)
			Text(state == .empty ? String(localized: "No medications") : String(localized: "Medication unavailable"))
				.font(.customFont(fontFamily, style: .headline))
			Text(state == .empty ? String(localized: "Add a medication in AsNeeded.") : String(localized: "Open AsNeeded to review."))
				.font(.customFont(fontFamily, style: .caption))
				.foregroundStyle(.secondary)
		}
		.widgetURL(WidgetNavigationRoute.medications.url)
	}
}

struct WidgetRouteLink<Content: View>: View {
	let route: WidgetNavigationRoute
	@ViewBuilder let content: () -> Content
	var body: some View {
		if let url = route.url {
			Link(destination: url, label: content).buttonStyle(.plain)
		} else { content() }
	}
}

struct UsageExperienceView: View {
	let entry: WidgetExperienceEntry
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.widgetFamily) private var family
	@Environment(\.dynamicTypeSize) private var typeSize
	var body: some View {
		if let medication = entry.projection.medications.first(where: { $0.id == (entry.selectedID ?? entry.projection.automaticID) }), let usage = entry.projection.usage {
			VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 8) {
				Text(entry.projection.visibleName(for: medication))
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					.noTruncate()
				Text("7 complete days · ending yesterday")
					.font(.customFont(fontFamily, style: .caption2)).foregroundStyle(.secondary)
				if usage.count == 0 {
					Text("No doses logged").font(.customFont(fontFamily, style: .headline))
				} else if usage.quantitiesComplete {
					HStack(alignment: .firstTextBaseline, spacing: 8) {
						Text("\(String(localized: "Logged")): \(widgetQuantity(usage.total, unit: usage.unit, conversion: usage.doseConversion))")
							.font(.customFont(fontFamily, style: family == .systemSmall ? .headline : .title2, weight: .semibold))
							.fixedSize(horizontal: false, vertical: true)
							.layoutPriority(1)
						if family != .systemSmall, !typeSize.isAccessibilitySize {
							Spacer(minLength: 0)
							loggedDays(for: usage)
								.multilineTextAlignment(.trailing)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
					if !typeSize.isAccessibilitySize { WidgetUsageBars(days: usage.days, unit: usage.unit, conversion: usage.doseConversion, showLabels: family != .systemSmall) }
					if family == .systemLarge, let previous = usage.previousTotal {
						Text("Previous 7 days: \(widgetQuantity(previous, unit: usage.unit, conversion: usage.doseConversion))")
							.font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
					}
				} else {
					Text("\(usage.count) doses logged")
						.font(.customFont(fontFamily, style: .headline))
					if family != .systemSmall, !typeSize.isAccessibilitySize { loggedDays(for: usage) }
					Text("Quantity incomplete")
						.font(.customFont(fontFamily, style: .caption2)).foregroundStyle(.secondary)
					Text("Review History")
						.font(.customFont(fontFamily, style: .caption, weight: .semibold)).foregroundStyle(Color.accentColor)
				}
				Spacer(minLength: 0)
			}
			.privacySensitive()
			.widgetURL(usage.quantitiesComplete ? WidgetNavigationRoute.trends(medication.id, days: 7).url : WidgetNavigationRoute.history(medication.id).url)
		} else { WidgetEmptyView(state: entry.projection.state) }
	}

	private func loggedDays(for usage: WidgetExperienceProjection.Usage) -> some View {
		Text("Days with logs: \(usage.loggedDays) of \(usage.days.count)")
			.font(.customFont(fontFamily, style: .caption2))
			.foregroundStyle(.secondary)
	}
}

struct WidgetUsageBars: View {
	let days: [WidgetExperienceProjection.Day]
	let unit: ANUnitConcept?
	let conversion: ANFriendlyDoseConversion?
	let showLabels: Bool
	@Environment(\.fontFamily) private var fontFamily
	var body: some View {
		GeometryReader { geometry in
			HStack(alignment: .bottom, spacing: 6) {
				ForEach(days) { day in
					let quantity = widgetQuantity(day.quantity, unit: unit, conversion: conversion)
					let loggedQuantity = String(localized: "\(String(localized: "Logged")): \(quantity)")
					VStack(spacing: 4) {
						Spacer(minLength: 0)
						RoundedRectangle(cornerRadius: 3)
							.fill(Color.accentColor)
							.frame(height: day.quantity > 0 ? max(2, (geometry.size.height - (showLabels ? 20 : 0)) * day.quantity / max(1, days.map(\.quantity).max() ?? 1)) : 0)
							.widgetAccentable()
						if showLabels {
							Text(day.date, format: .dateTime.weekday(.narrow))
								.font(.customFont(fontFamily, style: .caption2)).foregroundStyle(.secondary)
						}
					}
						.frame(maxWidth: .infinity)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel("\(day.date.formatted(date: .abbreviated, time: .omitted)): \(loggedQuantity)")
				}
			}
		}
	}
}
