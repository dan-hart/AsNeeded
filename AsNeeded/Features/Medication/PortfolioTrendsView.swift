import ANModelKit
import Charts
import FoundationModels
import SFSafeSymbols
import SwiftUI

@Generable
enum PortfolioTrendHighlight: Hashable, Sendable {
	case increasing, decreasing, steady

	init(_ direction: PortfolioTrends.Direction) {
		switch direction {
		case .more: self = .increasing
		case .less: self = .decreasing
		case .steady: self = .steady
		}
	}
}

/// Nothing about the medications or their logs enters the model, only available kinds of facts.
enum PortfolioHighlightPicker {
	@MainActor
	static func choose(from candidates: Set<PortfolioTrendHighlight>) async -> PortfolioTrendHighlight? {
		guard candidates.count > 1, case .available = SystemLanguageModel.default.availability else { return nil }
		let available = [
			candidates.contains(.increasing) ? "increasing" : nil,
			candidates.contains(.decreasing) ? "decreasing" : nil,
			candidates.contains(.steady) ? "steady" : nil
		].compactMap { $0 }.joined(separator: ", ")
		let session = LanguageModelSession(instructions: "Choose a single available direction to highlight in a recorded activity summary. Prefer a change to steady activity. Never infer a dose, recommendation, or safety finding.")
		guard let result = try? await session.respond(to: "Available choices: \(available).",
			generating: PortfolioTrendHighlight.self), candidates.contains(result.content) else { return nil }
		return result.content
	}
}

struct PortfolioTrendsView: View {
	enum Display: Hashable { case insights, chart }

	let medications: [ANMedicationConcept]
	let series: PortfolioTrends
	let range: TrendsDateRange
	let display: Display
	let demo: Bool

	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicType
	@State private var highlight: PortfolioTrendHighlight?
	private var medByID: [UUID: ANMedicationConcept] {
		Dictionary(medications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
	}
	private var comparable: [ANMedicationConcept] { medications.filter { series.comparisons[$0.id] != nil } }
	private var timed: [ANMedicationConcept] { medications.filter { series.timing[$0.id] != nil } }
	private var groups: [[ANMedicationConcept]] {
		let width = dynamicType.isAccessibilitySize ? 1 : 3
		return stride(from: 0, to: timed.count, by: width).map { start in
			Array(timed[start..<min(start + width, timed.count)])
		}
	}
	private struct ModelInput: Hashable {
		let start: Date
		let end: Date
		let ids: [UUID]
		let candidates: Set<PortfolioTrendHighlight>
		let display: Display
		let demo: Bool
	}
	private var modelInput: ModelInput {
		ModelInput(start: range.start, end: range.end, ids: medications.map(\.id),
			candidates: Set(series.comparisons.values.map { PortfolioTrendHighlight($0.direction) }),
			display: display, demo: demo)
	}

	var body: some View {
		let input = modelInput
		VStack(alignment: .leading, spacing: 16) {
			if display == .chart || comparable.isEmpty {
				chart
			}
			if display == .insights {
				if comparable.isEmpty {
					panel("No clear frequency trends yet", subtitle: "There aren’t enough days with logs in both parts of this range to compare frequency.") {
						if series.total > 0 {
							Text("Doses logged: \(series.total)")
								.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
						}
					}
				} else {
					changes
				}
				if !timed.isEmpty { timing }
			}
			Text("Based on what you logged. Unlogged doses aren’t counted.")
				.font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
		}
		.task(id: input) {
			highlight = nil
			guard input.display == .insights, !input.demo else { return }
			let choice = await PortfolioHighlightPicker.choose(from: input.candidates)
			guard !Task.isCancelled else { return }
			highlight = choice
		}
	}

	private func panel<Content: View>(_ title: LocalizedStringKey, subtitle: LocalizedStringKey,
		@ViewBuilder content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(title).font(.customFont(fontFamily, style: .headline, weight: .semibold))
				.accessibilityAddTraits(.isHeader)
			Text(subtitle).font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
			content()
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.glassCard(cornerRadius: 20, padding: 16)
	}

	private var changes: some View {
		let title: LocalizedStringKey = series.skipsMiddleDay
			? "First \(series.halfDays) days vs. last \(series.halfDays). Middle day excluded."
			: "First \(series.halfDays) days vs. last \(series.halfDays) days"
		let maximum = max(1, series.comparisons.values.map { max($0.earlier, $0.later) }.max() ?? 1)
		let firstHighlight = highlight.flatMap { selected in
			comparable.first { med in
				series.comparisons[med.id].map { PortfolioTrendHighlight($0.direction) } == selected
			}?.id
		}
		return panel("What changed", subtitle: title) {
			HStack(spacing: 14) {
				Label("Earlier", systemSymbol: .square)
				Label("Later", systemSymbol: .squareFill)
			}
			.font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
			ForEach(comparable) { med in
				if let pair = series.comparisons[med.id] {
					let direction = directionLabel(pair.direction)
					let rowLayout = dynamicType.isAccessibilitySize
						? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
					VStack(alignment: .leading, spacing: 5) {
						rowLayout {
							Text(med.demoDisplayName)
								.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
								.demoNameRedacted()
							if !dynamicType.isAccessibilitySize { Spacer(minLength: 4) }
							Label(direction.0, systemSymbol: direction.1)
								.font(.customFont(fontFamily, style: .caption))
								.foregroundStyle(firstHighlight == med.id ? Color.primary : Color.secondary)
						}
						bar(pair.earlier, maximum: maximum, color: med.demoDisplayColor, filled: false)
						bar(pair.later, maximum: maximum, color: med.demoDisplayColor, filled: true)
					}
					.accessibilityElement(children: .ignore)
					.accessibilityLabel(Text("\(med.demoDisplayName), \(Text(direction.0)), earlier \(pair.earlier), later \(pair.later) doses logged"))
				}
			}
			if comparable.count < medications.count {
				Text("Only medications with enough logs in both periods are compared.")
					.font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
			}
		}
	}

	private func directionLabel(_ direction: PortfolioTrends.Direction) -> (LocalizedStringKey, SFSymbol) {
		switch direction {
		case .more: ("More often", .arrowUpRight)
		case .less: ("Less often", .arrowDownRight)
		case .steady: ("Steady", .arrowRight)
		}
	}

	private func bar(_ count: Int, maximum: Int, color: Color, filled: Bool) -> some View {
		HStack(spacing: 7) {
			GeometryReader { geo in
				RoundedRectangle(cornerRadius: 4)
					.fill(filled ? color : color.opacity(0.11))
					.overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(filled ? 0 : 0.8)) }
					.frame(width: max(2, geo.size.width * CGFloat(count) / CGFloat(maximum)))
			}
			Text("\(count)").monospacedDigit()
		}
		.font(.customFont(fontFamily, style: .caption)).frame(minHeight: 16)
		.fixedSize(horizontal: false, vertical: true)
	}

	private let periods: [LocalizedStringKey] = ["Overnight", "Morning", "Afternoon", "Evening"]

	private var timing: some View {
		VStack(alignment: .leading, spacing: 16) {
			panel("When you log most", subtitle: "Doses logged by time of day") {
				ForEach(Array(groups.enumerated()), id: \.offset) { index, meds in
					if index > 0 { Divider() }
					Grid(horizontalSpacing: 8, verticalSpacing: 8) {
						GridRow {
							Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]).accessibilityHidden(true)
							ForEach(meds) { med in
								Text(med.demoDisplayName).demoNameRedacted().multilineTextAlignment(.center)
									.font(.customFont(fontFamily, style: .caption2, weight: .semibold))
							}
						}
						ForEach(periods.indices, id: \.self) { band in
							GridRow {
								Text(periods[band]).font(.customFont(fontFamily, style: .caption))
									.frame(maxWidth: .infinity, alignment: .leading)
								ForEach(meds) { med in
									let count = series.timing[med.id]?.counts[band] ?? 0
									Text("\(count)")
										.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
										.monospacedDigit().frame(maxWidth: .infinity, minHeight: 31)
										.background(med.demoDisplayColor.opacity(count == 0 ? 0.06 : 0.12 + min(Double(count) * 0.026, 0.34)),
													in: RoundedRectangle(cornerRadius: 7))
										.accessibilityLabel(Text("\(med.demoDisplayName), \(Text(periods[band])), \(count) logs"))
								}
							}
						}
					}
				}
			}
			if timed.contains(where: { series.timing[$0.id]?.peak != nil }) {
				panel("Your routines", subtitle: "Most common time of day in this range") {
					ForEach(timed) { med in
						if let facts = series.timing[med.id], let peak = facts.peak {
							VStack(alignment: .leading, spacing: 2) {
								Text("\(med.demoDisplayName) · \(Text(periods[peak]))").demoNameRedacted()
									.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
								Text("\(facts.counts[peak]) of \(facts.total) logs")
									.font(.customFont(fontFamily, style: .caption)).foregroundStyle(.secondary)
							}
						}
					}
				}
			}
		}
	}

	private var chart: some View {
		panel(series.bucketDays == 1 ? "Daily logs" : "Logs over time",
			subtitle: series.bucketDays == 1 ? "Doses logged by day" : "Doses logged in \(series.bucketDays)-day groups") {
			if series.chart.isEmpty {
				Text("No doses logged in this range.").font(.customFont(fontFamily, style: .body))
			} else {
				let included = Set(series.chart.map { $0.id.medicationID })
				let legend = medications.filter { included.contains($0.id) }
				let numBars = max(1, range.dayCount(calendar: .current) / series.bucketDays)
				Chart(series.chart) { row in
					if let med = medByID[row.id.medicationID] {
						BarMark(x: .value("Date", row.date), y: .value("Doses logged", row.count),
							width: .fixed(CGFloat(min(26, max(3, 220 / numBars)))), stacking: .standard)
							.foregroundStyle(by: .value("Medication", med.id.uuidString))
							.accessibilityLabel(med.demoDisplayName)
							.accessibilityValue(Text("\(row.count) doses logged"))
					}
				}
				.chartXScale(domain: range.start...series.endExclusive)
				.chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
				.chartForegroundStyleScale(domain: legend.map { $0.id.uuidString }, range: legend.map(\.demoDisplayColor))
				.chartLegend(.hidden)
				.frame(height: dynamicType.isAccessibilitySize ? 240 : 220)
				LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicType.isAccessibilitySize ? 150 : 86), alignment: .leading)], alignment: .leading) {
					ForEach(legend) { med in
						Label {
							Text(med.demoDisplayName).demoNameRedacted()
						} icon: {
							Circle().fill(med.demoDisplayColor).frame(width: 7, height: 7)
						}
						.font(.customFont(fontFamily, style: .caption))
					}
				}
			}
		}
	}
}
