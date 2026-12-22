import ANModelKit
import Charts
import SFSafeSymbols
import SwiftUI
import TipKit

enum VisualizationType: String, CaseIterable {
	case automatic
	case timeline
	case chart
	case heatmap

	var displayName: String {
		switch self {
		case .automatic: return String(localized: "Automatic")
		case .timeline: return String(localized: "Timeline")
		case .chart: return String(localized: "Chart")
		case .heatmap: return String(localized: "Calendar")
		}
	}
}

struct MedicationTrendsView: View {
	private struct ReviewedDay: Identifiable {
		let date: Date
		var id: Date { date }
	}

	@ObservedObject private var demoMode = DemoModeState.shared
	@State private var showSupportPage = false
	@State private var portfolioScope: UUID?
	@State private var portfolioDisplay: PortfolioTrendsView.Display = .insights
	private var scopedMedication: ANMedicationConcept? {
		viewModel.medications.first { $0.id == portfolioScope }
	}
	@StateObject private var viewModel = MedicationTrendsViewModel()
	@EnvironmentObject private var navigationManager: NavigationManager
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@AppStorage(UserDefaultsKeys.trendsDoseDisplayMode) private var doseDisplayMode: DoseDisplayMode = .friendly
	@State private var selectedDoseGroup: RecordedDoseGroup?
	@State private var selectedRecordedDoseGroup: RecordedDoseGroup?
	@State private var reviewedDay: ReviewedDay?
	@AppStorage(UserDefaultsKeys.trendsDaysWindow) private var savedDaysWindow: Int = 14
	@State private var temporaryDaysWindow: Int?
	private let widgetScope: NavigationManager.WidgetTrendsScope?
	@State private var customRange: TrendsDateRange?
	@State private var showCustomRange = false
	private var selectedPeriod: TrendsPeriod {
		TrendsPeriod(rawValue: temporaryDaysWindow ?? savedDaysWindow) ?? .fourteenDays
	}
	private var selectedRange: TrendsDateRange? {
		customRange.flatMap { $0.resolved(calendar: .current, now: .now) }
			?? selectedPeriod.range(calendar: .current, now: .now)
	}
	private var daysWindow: Int { selectedRange?.dayCount(calendar: .current) ?? 14 }
	private var rangeTitle: String { customRange == nil ? selectedPeriod.displayName : selectedRange?.displayName ?? selectedPeriod.displayName }
	private var activity: MedicationTrendsViewModel.Activity? {
		selectedRange.map { viewModel.activity(in: $0, mode: doseDisplayMode, recordedOnly: demoMode.isEnabled) }
	}
	private var doseSeries: [MedicationTrendsViewModel.DoseSeries] { activity?.series ?? [] }
	private var visibleDoseSeries: MedicationTrendsViewModel.DoseSeries? {
		let group = demoMode.isEnabled ? selectedRecordedDoseGroup : selectedDoseGroup
		let series = doseSeries
		return series.first { $0.group == group } ?? series.first
	}
	private var canSwitchDoseMode: Bool {
		guard !demoMode.isEnabled, (widgetScope != nil || (portfolioDisplay == .chart && scopedMedication != nil)),
			let medication = viewModel.selectedMedication else { return false }
		if activity?.hasConversions == true { return true }
		guard let mapping = medication.friendlyDoseConversion, medication.quantity != nil else { return false }
		return FriendlyDoseConversionService.supports(medication.prescribedUnit ?? .unit, using: mapping)
	}
	private var daysWindowSelection: Binding<Int> {
		Binding(get: { customRange == nil ? selectedPeriod.rawValue : 0 }, set: { value in
			guard TrendsPeriod(rawValue: value) != nil else { return }
			customRange = nil
			if widgetScope != nil { temporaryDaysWindow = value }
			else { savedDaysWindow = value }
		})
	}

	init(widgetScope: NavigationManager.WidgetTrendsScope? = nil) {
		self.widgetScope = widgetScope
		_viewModel = StateObject(wrappedValue: MedicationTrendsViewModel(
			selectedMedicationID: widgetScope?.medicationID, transientSelection: widgetScope != nil))
		_temporaryDaysWindow = State(initialValue: widgetScope?.days)
	}
	@AppStorage(UserDefaultsKeys.trendsVisualizationType) private var visualizationType: VisualizationType = .automatic

	@ScaledMetric private var sectionSpacing: CGFloat = 16
	@ScaledMetric private var controlsSpacing: CGFloat = 12
	@ScaledMetric private var metricLabelSpacing: CGFloat = 6
	@ScaledMetric private var metricTitleSpacing: CGFloat = 4
	private let metricCardPadding: CGFloat = 12
	@ScaledMetric private var metricCardCornerRadius: CGFloat = 10
	@State private var chartSelection: Date?
	private var chartHeight: CGFloat { dynamicTypeSize.isAccessibilitySize ? 230 : 210 }
	@ScaledMetric private var chartPaddingH: CGFloat = 4
	@ScaledMetric private var chartContainerPadding: CGFloat = 16
	@ScaledMetric private var chartContainerCornerRadius: CGFloat = 12
	@ScaledMetric private var insightBadgePaddingH: CGFloat = 10
	@ScaledMetric private var insightBadgePaddingV: CGFloat = 6

	var body: some View {
		NavigationStack {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: sectionSpacing) {
					if demoMode.isEnabled { DemoModeBanner() }
					if widgetScope == nil, !viewModel.medications.isEmpty, let selectedRange {
						portfolioControls
						if portfolioDisplay == .chart, let med = scopedMedication,
							viewModel.selectedMedicationID == med.id, let activity {
							if activity.entryCount == 0 { emptyPeriod(for: med) }
							else { activityContent(activity, for: med) }
						} else {
							let visible = scopedMedication.map { [$0] } ?? viewModel.medications
							let series = viewModel.portfolio(in: selectedRange, scope: scopedMedication?.id)
							PortfolioTrendsView(medications: visible, series: series,
								range: selectedRange, display: portfolioDisplay, demo: demoMode.isEnabled)
							if series.total == 0 {
								portfolioEmptyActions
							}
						}
					} else if let med = viewModel.selectedMedication, let activity {
						medicationMenu
						if activity.entryCount == 0 {
							emptyPeriod(for: med)
						} else {
							activityContent(activity, for: med)
						}
					} else if widgetScope != nil {
						Text("This medication is unavailable. Choose another medication in Edit Widget.")
							.font(.customFont(fontFamily, style: .body))
					} else if viewModel.medications.isEmpty {
						Text("No medications yet")
							.font(.customFont(fontFamily, style: .title2, weight: .semibold))
						Text("Trends shows the dates and amounts you’ve logged for each medication, through yesterday.")
							.font(.customFont(fontFamily, style: .body))
							.foregroundStyle(.secondary)
						Button {
							navigationManager.navigateToAddMedication()
						} label: {
							Label("Add Medication", systemSymbol: .plusCircleFill)
								.font(.customFont(fontFamily, style: .headline, weight: .semibold))
								.filledButtonForeground(against: .accent)
								.padding()
								.background(Color.accent.dynamicFilledButtonBackground, in: RoundedRectangle(cornerRadius: 16))
						}
						.buttonStyle(.plain)
					} else {
						medicationMenu
					}
				}
				.padding()
			}
			.background(widgetScope == nil ? Color(uiColor: .systemGroupedBackground) : Color.clear)
			.customNavigationTitle("Trends", displayMode: .large)
			.navigationDestination(isPresented: $showSupportPage) { SupportView() }
			.onChange(of: viewModel.selectedMedicationID) { _, _ in
				chartSelection = nil
				selectedDoseGroup = nil
				selectedRecordedDoseGroup = nil
			}
			.onChange(of: selectedRange) { _, _ in chartSelection = nil }
			.toolbar {
				if !viewModel.medications.isEmpty {
					ToolbarItemGroup(placement: .topBarTrailing) {
						timeRangeMenu
						if canSwitchDoseMode { DoseDisplayModeMenu(selection: $doseDisplayMode) }
					}
				}
			}
			.tint(.accent)
			.sheet(item: $reviewedDay) { day in
				TrendDayDoseReview(date: day.date, mode: doseDisplayMode, entries: viewModel.events.filter {
					Calendar.current.isDate($0.date, inSameDayAs: day.date)
				})
			}
			.sheet(isPresented: $showCustomRange) {
				MedicationDateRangeSheet(initialRange: selectedRange, earliestEvent: widgetScope != nil ? viewModel.events.first?.date : viewModel.earliestPortfolioLog) { range in
					customRange = range
				}
			}
			.onAppear {
				viewModel.setTabActive(navigationManager.selectedTab == 2)
				viewModel.ensureValidSelection()
			}
			.onDisappear {
				if navigationManager.selectedTab != 2 { viewModel.setTabActive(false) }
			}
			.onChange(of: navigationManager.selectedTab) { _, tab in
				viewModel.setTabActive(tab == 2)
			}
		}
	}

	@ViewBuilder
	private var portfolioEmptyActions: some View {
		if viewModel.hasPortfolioLogToday(scope: scopedMedication?.id) {
			Button("View Today in History") {
				navigationManager.navigateToHistory(date: .now, medicationID: scopedMedication?.id.uuidString)
			}
			.frame(minHeight: 44)
		} else if viewModel.earliestPortfolioLog != nil {
			Button("Choose Dates") { showCustomRange = true }.frame(minHeight: 44)
		}
	}

	private var portfolioControls: some View {
		VStack(alignment: .leading, spacing: 8) {
			let layout = dynamicTypeSize.isAccessibilitySize
				? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
			layout {
				Menu {
					Button("All medications") { portfolioScope = nil }
					ForEach(viewModel.medications) { med in
						Button {
							viewModel.selectedMedicationID = med.id
							portfolioScope = med.id
						} label: { Text(med.demoDisplayName).demoNameRedacted() }
					}
				} label: {
					HStack(spacing: 5) {
						if let med = scopedMedication {
							Text(med.demoDisplayName).demoNameRedacted()
						} else {
							Text("All medications")
						}
						Image(systemSymbol: .chevronDown).font(.caption2.weight(.semibold)).accessibilityHidden(true)
					}
					.font(.customFont(fontFamily, style: .headline, weight: .semibold))
					.padding(.horizontal, 12).padding(.vertical, 6)
					.frame(minHeight: 44)
					.background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
				}
				.tint(.primary)
				.accessibilityLabel("Trends medication filter")
				.accessibilityValue(scopedMedication?.demoDisplayName ?? String(localized: "All medications"))
				if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 6) }
				Text(rangeTitle)
					.font(.customFont(fontFamily, style: .subheadline)).foregroundStyle(.secondary)
			}
			Picker("Visualization", selection: $portfolioDisplay) {
				Text("Insights").tag(PortfolioTrendsView.Display.insights)
				Text("Chart").tag(PortfolioTrendsView.Display.chart)
			}
			.pickerStyle(.segmented)
		}
	}

	@ViewBuilder
	private func emptyPeriod(for med: ANMedicationConcept) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			switch viewModel.emptyState {
			case .noHistory:
				Text("No doses logged yet")
					.font(.customFont(fontFamily, style: .headline))
				Text("Recorded amounts and times appear here after each day ends.")
					.foregroundStyle(.secondary)
				Button("View Medication") {
					navigationManager.navigateToMedicationDetail(medicationID: med.id.uuidString)
				}
				.frame(minHeight: 44)
			case .today:
				Text("No entries in this period")
					.font(.customFont(fontFamily, style: .headline))
				Text("Trends shows complete days through yesterday. Today’s entries are in History.")
					.foregroundStyle(.secondary)
				Button("View Today in History") {
					navigationManager.navigateToHistory(date: .now, medicationID: med.id.uuidString)
				}
				.frame(minHeight: 44)
			case .outsideRange:
				Text("No entries in this period")
					.font(.customFont(fontFamily, style: .headline))
				Text("This medication has entries on other dates.")
					.foregroundStyle(.secondary)
				Button("Choose Dates") { showCustomRange = true }
					.frame(minHeight: 44)
			}
		}
		.font(.customFont(fontFamily, style: .body))
	}

	@ViewBuilder
	private func activityContent(_ activity: MedicationTrendsViewModel.Activity, for med: ANMedicationConcept) -> some View {
		let presentation = activity.presentation(for: visualizationType)
		let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
		layout {
			Text(activity.countText)
				.font(.customFont(fontFamily, style: .headline))
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
			if activity.canPlot {
				Menu {
					visualizationPicker
				} label: {
					Label(presentation.displayName, systemSymbol: .chevronUpChevronDown)
						.font(.customFont(fontFamily, style: .body))
						.frame(minHeight: 44)
				}
				.accessibilityLabel("Trends view")
				.accessibilityValue(visualizationType == .automatic ? String(localized: "Automatic, \(presentation.displayName)") : presentation.displayName)
			}
		}
		switch presentation {
		case .automatic, .timeline:
			ForEach(activity.days, id: \.date) { day in
				TrendsTimelineDay(day: day, color: med.demoDisplayColor, mode: doseDisplayMode, demo: demoMode.isEnabled)
			}
		case .chart:
			usageChart(for: med)
		case .heatmap:
			calendarHeatmap(for: med)
		}
		Button {
			navigationManager.navigateToHistory(date: presentation == .chart ? chartSelection : nil,
				medicationID: med.id.uuidString, range: selectedRange)
		} label: {
			Label("View History", systemSymbol: .clock)
				.font(.customFont(fontFamily, style: .body))
				.frame(minHeight: 44)
		}
		.accessibilityLabel("View history for \(med.demoDisplayName)")

		if activity.supportsDailySummary {
			reviewNotices(for: med)
			metricsView(for: med)
			SupportSuggestionView(onSupportTapped: { showSupportPage = true })
		}
	}

	@ViewBuilder
	private var medicationMenu: some View {
		let name = viewModel.selectedMedication?.demoDisplayName ?? String(localized: "Select Medication")
		VStack(alignment: .leading, spacing: 2) {
			if viewModel.medications.count > 1 {
				Menu {
					Picker("Medication", selection: $viewModel.selectedMedicationID) {
						ForEach(viewModel.medications, id: \.id) { medication in
							Text(medication.demoDisplayName)
								.demoNameRedacted()
								.font(.customFont(fontFamily, style: .body))
								.tag(Optional(medication.id))
						}
					}
				} label: {
					HStack {
						medicationTitle(name)
						Image(systemSymbol: .chevronDownCircleFill)
							.foregroundStyle(viewModel.selectedMedication?.demoDisplayColor ?? .accent)
							.accessibilityHidden(true)
					}
					.frame(minHeight: 44, alignment: .leading)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Trends medication filter")
				.accessibilityValue(name)
			} else {
				medicationTitle(name)
					.accessibilityAddTraits(.isHeader)
			}
			Text(selectedRange?.displayName ?? rangeTitle)
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func medicationTitle(_ name: String) -> some View {
		Text(name)
			.demoNameRedacted()
			.font(.customFont(fontFamily, style: .title2, weight: .bold))
			.foregroundStyle(Color.primary)
			.multilineTextAlignment(.leading)
			.noTruncate()
	}

	private var timeRangeMenu: some View {
		Menu {
			Picker("Time Range", selection: daysWindowSelection) {
				if customRange != nil { Text("Custom Range").tag(0) }
				if selectedPeriod == .sevenDays { Text(selectedPeriod.displayName).tag(7) }
				ForEach(TrendsPeriod.menuPeriods, id: \.rawValue) { period in
					Text(period.displayName)
						.font(.customFont(fontFamily, style: .body))
						.tag(period.rawValue)
				}
			}
			Button("Custom Range") { showCustomRange = true }
		} label: {
			Label(rangeTitle, systemSymbol: .calendar)
		}
		.accessibilityLabel("Trends time range")
		.accessibilityValue(rangeTitle)
		.popoverTip(AppTips.isConfigured ? TrendsRangeTip() : nil)
	}

	private var visualizationPicker: some View {
		Picker("View", selection: $visualizationType) {
			ForEach(VisualizationType.allCases, id: \.self) { type in
				Text(type.displayName)
					.font(.customFont(fontFamily, style: .body))
					.tag(type)
			}
		}
		.font(.customFont(fontFamily, style: .body))
		.tint(.accent)
		.frame(minHeight: 44)
	}

	@ViewBuilder
	private var doseSeriesControl: some View {
		if let selected = visibleDoseSeries {
			let series = doseSeries
			if series.count > 1 {
				Picker("Dose series", selection: Binding(get: { selected.group }, set: { group in
					if demoMode.isEnabled { selectedRecordedDoseGroup = group }
					else { selectedDoseGroup = group }
				})) {
					ForEach(Array(series.enumerated()), id: \.element.group) { index, entry in
						if demoMode.isEnabled {
							Text("Series \(index + 1)").tag(entry.group)
						} else {
							Text(entry.group.title).tag(entry.group)
						}
					}
				}
				.pickerStyle(.menu)
				.tint(.accent)
				let extra = series.reduce(0) { $0 + $1.entryCount } - selected.entryCount
				Text("Entries in other series: \(extra). View all entries in History.")
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
			} else if !demoMode.isEnabled {
				Text(selected.group.title)
					.font(.customFont(fontFamily, style: .subheadline))
					.foregroundStyle(.secondary)
			}
		}
	}

	private func seriesAmount(_ amount: Double, in series: MedicationTrendsViewModel.DoseSeries) -> String {
		let group = demoMode.isEnabled ? RecordedDoseGroup.original(.unit) : series.group
		return group.text(for: amount)
	}

	private func stockText(_ amount: Double, for medication: ANMedicationConcept, fallbackUnit: ANUnitConcept) -> String {
		if !demoMode.isEnabled, let mapping = medication.friendlyDoseConversion {
			let unit = medication.prescribedUnit ?? .unit
			if amount == 0, FriendlyDoseConversionService.supports(unit, using: mapping) {
				return FriendlyDoseConversionService.text(0, mode: doseDisplayMode, using: mapping)
			}
			if let text = FriendlyDoseConversionService.text(for: .init(amount: amount, unit: unit),
				mode: doseDisplayMode, using: mapping) { return text }
		}
		return fallbackUnit.localizedCompactAmount(for: amount)
	}

	@ViewBuilder
	private func reviewNotices(for med: ANMedicationConcept) -> some View {
		TimelineView(.everyMinute) { context in
			let availability = viewModel.doseAvailability(at: context.date)
			if needsReview(availability, at: context.date) {
				VStack(alignment: .leading, spacing: 4) {
					if demoMode.isEnabled {
						insightBadge(text: demoMode.warningTitle, tint: demoMode.warningColor, symbol: demoMode.warningSymbol)
					} else if let nextDate = availability.eligibleDate {
						DoseTimestampButton(date: nextDate, context: .savedWindow)
							.id(nextDate)
					} else {
						insightBadge(text: availability.message, tint: .secondary)
					}
					MedicationCareNote()
				}
			}
		}

		if let projection = viewModel.refillNotice {
			Label(projection.statusMessage, systemSymbol: projection.urgent ? .exclamationmarkTriangleFill : .shippingboxFill)
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(projection.urgent ? .orange : med.demoDisplayColor)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	@ViewBuilder
	private func metricsView(for med: ANMedicationConcept) -> some View {
		let preferredUnit = viewModel.preferredUnit.map { demoMode.displayUnit($0) }
		let qtyText: String = {
			guard let qty = med.quantity, let unit = preferredUnit else { return "—" }
			return stockText(qty, for: med, fallbackUnit: unit)
		}()
		let refillText: String = {
			guard let days = viewModel.daysUntilRefill else { return "—" }
			if days == 0 { return String(localized: "Refill today") }
			return days > 0 ? String(localized: "Refill in \(days) days") : String(localized: "Refill \(-days) days ago")
		}()
		let average = visibleDoseSeries?.average ?? selectedRange.map { viewModel.averagePerDay(in: $0) } ?? 0
		let avgText: String = {
			guard average > 0 else { return "—" }
			let amount = visibleDoseSeries.map { seriesAmount(average, in: $0) }
				?? preferredUnit?.localizedCompactAmount(for: average) ?? average.formattedAmount
			return String(localized: "\(amount)/day", comment: "Daily average rate. The interpolation is a full quantity with a plural-aware unit.")
		}()
		let etaText: String = {
			guard let days = viewModel.estimatedDaysRemaining else { return "—" }
			return String(localized: "About \(days) days left")
		}()

		// Usage progress text (optional - only if initialQuantity is available)
		let usageText: String = viewModel.usageProgressText(displayUnit: preferredUnit) { amount, unit in
			stockText(amount, for: med, fallbackUnit: unit)
		} ?? "—"

		// Refill cycle status (optional)
		let cycleStatusText: String = viewModel.refillCycleStatusText

		VStack(alignment: .leading, spacing: controlsSpacing) {
			Text("Overview")
				.font(.customFont(fontFamily, style: .headline, weight: .semibold))

			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: controlsSpacing), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: controlsSpacing) {
				metricCard(title: String(localized: "Daily Average"), value: avgText, systemImage: .chartLineUptrendXyaxis)
				if med.quantity != nil {
					metricCard(title: String(localized: "Quantity"), value: qtyText, systemImage: .pill)
				}

				if viewModel.usagePercentage != nil {
					metricCard(title: String(localized: "Usage"), value: usageText, systemImage: .chartPieFill)
						.accessibilityLabel("Medication usage progress: \(usageText)")
				}

				if viewModel.daysUntilRefill != nil {
					metricCard(title: String(localized: "Until Refill"), value: refillText, systemImage: .calendar)
				}
				if viewModel.estimatedDaysRemaining != nil {
					metricCard(title: String(localized: "Estimated Supply"), value: etaText, systemImage: .hourglass)
				}

				if viewModel.refillCycleStatus != .unknown {
					metricCard(title: String(localized: "Refill Status"), value: cycleStatusText, systemImage: .arrowTrianglehead2ClockwiseRotate90)
						.accessibilityLabel("Refill cycle status: \(cycleStatusText)")
				}
			}
		}
	}

	private func metricCard(title: String, value: String, systemImage: SFSymbol) -> some View {
		RoundedRectangle(cornerRadius: metricCardCornerRadius, style: .continuous)
			.fill(.regularMaterial)
			.aspectRatio(1, contentMode: .fit)
			.overlay(alignment: .leading) {
				VStack(alignment: .leading, spacing: metricTitleSpacing) {
					HStack(spacing: metricLabelSpacing) {
						Image(systemSymbol: systemImage)
							.font(.customFont(fontFamily, style: .caption))
							.foregroundStyle(viewModel.selectedMedication?.demoDisplayColor ?? .accent)
							.accessibilityHidden(true)
						Text(title)
							.font(.customFont(fontFamily, style: .caption))
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
					Text(value)
						.font(.customFont(fontFamily, style: .headline))
						.noTruncate()
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(metricCardPadding)
			}
			.accessibilityElement(children: .combine)
			.accessibilityLabel("\(title): \(value)")
	}

	private func needsReview(_ availability: MedicationDoseGuidanceService.Availability, at date: Date) -> Bool {
		switch availability {
		case let .eligible(window): return window > date
		case .unavailable: return true
		case .notConfigured, .noDoseHistory: return false
		}
	}

	private func insightBadge(text: String, tint: Color, symbol: SFSymbol? = nil) -> some View {
		HStack(spacing: metricLabelSpacing) {
			if let symbol {
				Image(systemSymbol: symbol).accessibilityHidden(true)
			}
			Text(text)
				.noTruncate()
		}
		.font(.customFont(fontFamily, style: .caption, weight: .medium))
		.foregroundStyle(tint)
		.padding(.horizontal, insightBadgePaddingH)
		.padding(.vertical, insightBadgePaddingV)
		.background(
			RoundedRectangle(cornerRadius: metricCardCornerRadius, style: .continuous)
				.fill(tint.opacity(0.12))
		)
	}

	private var chartAxisLabelCount: Int {
		if dynamicTypeSize.isAccessibilitySize { return 2 }
		return dynamicTypeSize >= .xxLarge ? 3 : 4
	}

	@ViewBuilder
	private func usageChart(for med: ANMedicationConcept) -> some View {
		if let series = visibleDoseSeries, !series.totals.isEmpty {
			let data = series.totals
			let bars = series.chartBars { seriesAmount($0, in: series) }
			let labelCount = min(data.count, chartAxisLabelCount)
			// Keep both ends of the range visible, with evenly spaced dates between them.
			let axisDates = (0 ..< labelCount).map { index in
				data[index * (data.count - 1) / max(1, labelCount - 1)].day
			}
			let selectedPoint = MedicationTrendsViewModel.chartPoint(at: chartSelection, in: data, calendar: .current)
			VStack(alignment: .leading, spacing: controlsSpacing) {
				if doseSeries.count == 1 {
					let unit = demoMode.isEnabled ? ANUnitConcept.unit.localizedDisplayName : series.group.title
					Text("Daily totals · \(unit)")
						.font(.customFont(fontFamily, style: .headline))
						.fixedSize(horizontal: false, vertical: true)
				} else {
					doseSeriesControl
				}

				Chart {
					if let selectedPoint {
						RuleMark(x: .value("Day", selectedPoint.day, unit: .day))
							.foregroundStyle(.secondary)
							.accessibilityHidden(true)
					}
					ForEach(bars, id: \.day) { item in
						BarMark(
							x: .value("Day", item.day, unit: .day),
							y: .value("Total", item.total)
						)
						.foregroundStyle(med.demoDisplayColor)
						.cornerRadius(3)
						.accessibilityLabel(Text(item.day.formatted(date: .abbreviated, time: .omitted)))
						.accessibilityValue(Text(item.amount))
						.accessibilityHidden(item.total == 0)
					}
				}
				.chartXSelection(value: Binding(get: { chartSelection }, set: { position in
					chartSelection = MedicationTrendsViewModel.chartPoint(at: position, in: data, calendar: .current)?.day
				}))
				.chartGesture { proxy in
					DragGesture(minimumDistance: 12)
						.onChanged { drag in
							guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
							proxy.selectXValue(at: drag.location.x)
						}
				}
				.chartXAxis {
					AxisMarks(values: axisDates) { value in
						AxisGridLine()
							.foregroundStyle(.secondary.opacity(0.3))
						AxisValueLabel(
							anchor: value.index == 0 ? .topLeading : value.index == axisDates.count - 1 ? .topTrailing : .top,
							collisionResolution: .greedy(minimumSpacing: 12)
						) {
							if let date = value.as(Date.self) {
								Group {
									if dynamicTypeSize.isAccessibilitySize && daysWindow > 31 {
										VStack(spacing: 0) {
											Text(date, format: .dateTime.month(.abbreviated))
											Text(date, format: .dateTime.day())
											if daysWindow > 365 { Text(date, format: .dateTime.year()) }
										}
									} else {
										Text(date, format: daysWindow > 365 ? .dateTime.month(.abbreviated).year() : daysWindow <= 7 ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day())
									}
								}
								.font(.customFont(fontFamily, style: .caption))
								.foregroundStyle(Color.secondary)
								.fixedSize()
							}
						}
					}
				}
				.chartYAxis {
					AxisMarks(position: .leading) { value in
						AxisGridLine()
							.foregroundStyle(.secondary.opacity(0.2))
						if let amount = value.as(Double.self) {
							AxisValueLabel {
								Text(amount.formattedAmount)
									.font(.customFont(fontFamily, style: .caption))
									.foregroundStyle(Color.secondary)
							}
						}
					}
				}
				.frame(height: chartHeight)
				.padding(.horizontal, chartPaddingH)
				.accessibilityLabel("Daily usage chart for \(med.demoDisplayName)")
				.accessibilityHint("Swipe up or down to browse chart days")
				.accessibilityValue(chartReadoutText(for: selectedPoint))
				.accessibilityAdjustableAction { direction in
					let currentIndex = selectedPoint.flatMap { point in data.firstIndex { $0.day == point.day } }
					let index: Int
					switch direction {
					case .increment: index = min((currentIndex ?? -1) + 1, data.count - 1)
					case .decrement: index = max((currentIndex ?? data.count) - 1, 0)
					@unknown default: return
					}
					chartSelection = data[index].day
				}
				.onTapGesture {
					if let date = selectedPoint?.day {
						reviewedDay = ReviewedDay(date: date)
					} else if let medicationID = viewModel.selectedMedicationID {
						navigationManager.navigateToHistory(medicationID: medicationID.uuidString, range: selectedRange)
					}
				}
				if let date = selectedPoint?.day {
					Button {
						reviewedDay = ReviewedDay(date: date)
					} label: {
						Label("View doses for this day", systemSymbol: .listBullet)
							.font(.customFont(fontFamily, style: .body))
							.frame(minHeight: 44)
					}
				}
				chartReadout(for: selectedPoint)
			}
		}
	}

	private func chartReadout(for point: (day: Date, total: Double)?) -> some View {
		ZStack(alignment: .leading) {
			Text(chartReadoutText(for: nil))
				.hidden()
				.accessibilityHidden(true)
			Text(chartReadoutText(for: point))
		}
		.font(.customFont(fontFamily, style: .subheadline, weight: .medium))
		.foregroundStyle(.secondary)
		.monospacedDigit()
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private func chartReadoutText(for point: (day: Date, total: Double)?) -> String {
		guard let point else {
			return doseSeries.count > 1 ? String(localized: "Days without bars have no entries in this series.")
				: String(localized: "Days without bars have no entries.")
		}
		let date = point.day.formatted(date: .abbreviated, time: .omitted)
		guard point.total > 0 else { return String(localized: "\(date) · No entries in this series") }
		let amount = visibleDoseSeries.map { seriesAmount(point.total, in: $0) }
			?? viewModel.preferredUnit.map { demoMode.displayUnit($0).localizedCompactAmount(for: point.total) }
			?? point.total.formattedAmount
		return String(localized: "\(date) · \(amount)")
	}

	@ViewBuilder
	private func calendarHeatmap(for med: ANMedicationConcept) -> some View {
		if let series = visibleDoseSeries {
			let data = viewModel.calendarHeatmapData(for: series)
			VStack(alignment: .leading, spacing: controlsSpacing) {
				doseSeriesControl

				CalendarHeatmapGrid(
					data: data,
					daysWindow: daysWindow,
					medicationColor: med.demoDisplayColor,
					medicationName: med.demoDisplayName,
					amountText: { seriesAmount($0, in: series) },
					onDateTapped: { reviewedDay = ReviewedDay(date: $0) }
				)
			}
			.padding(chartContainerPadding)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: chartContainerCornerRadius))
		}
	}
}

private extension MedicationTrendsViewModel.Activity {
	var countText: String {
		if entryCount == 1 { return String(localized: "1 entry on 1 day") }
		if days.count == 1 { return String(localized: "\(entryCount) entries on 1 day") }
		return String(localized: "\(entryCount) entries on \(days.count) days")
	}
}

private struct TrendsTimelineDay: View {
	let day: MedicationTrendsViewModel.Activity.Day
	let color: Color
	let mode: DoseDisplayMode
	let demo: Bool
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 10) {
			Image(systemSymbol: .circleFill)
				.font(.customFont(fontFamily, style: .caption2))
				.foregroundStyle(color)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 8) {
				Text(day.date.formatted(date: .abbreviated, time: .omitted))
					.font(.customFont(fontFamily, style: .headline))
					.accessibilityAddTraits(.isHeader)
				ForEach(day.entries, id: \.id) { event in
					let layout = dynamicTypeSize.isAccessibilitySize
						? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
						: AnyLayout(HStackLayout(alignment: .firstTextBaseline))
					layout {
						DoseTimestampButton(date: event.date)
							.frame(maxWidth: .infinity, alignment: .leading)
						Text(event.recordedAmountText(mode: mode, demo: demo))
							.font(.customFont(fontFamily, style: .body, weight: .medium))
							.fixedSize(horizontal: false, vertical: true)
					}
					.accessibilityElement(children: .contain)
				}
			}
		}
	}
}

private struct TrendDayDoseReview: View {
	let date: Date
	let mode: DoseDisplayMode
	let entries: [ANEventConcept]

	@Environment(\.dismiss) private var dismiss
	@Environment(\.fontFamily) private var fontFamily
	@ObservedObject private var demoMode = DemoModeState.shared

	var body: some View {
		NavigationStack {
			Group {
				if entries.isEmpty {
					ContentUnavailableView {
						Label("No doses logged", systemSymbol: .calendar)
							.font(.customFont(fontFamily, style: .headline))
					}
				} else {
					List(entries) { event in
						entryRow(event)
					}
				}
			}
			.customNavigationTitle(verbatim: date.formatted(date: .abbreviated, time: .omitted), displayMode: .inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button { dismiss() } label: { Label("Close", systemSymbol: .xmark) }
						.keyboardShortcut(.cancelAction)
				}
			}
		}
		.tint(.accent)
	}

	private func entryRow(_ event: ANEventConcept) -> some View {
		let mapping = demoMode.isEnabled ? nil : RecordedDoseGroup.usableMapping(for: event)
		let equivalent = event.dose.flatMap {
			FriendlyDoseConversionService.text(for: $0, mode: mode == .friendly ? .measured : .friendly, using: mapping)
		}
		return VStack(alignment: .leading, spacing: 4) {
			DoseTimestampButton(date: event.date)
			Text(event.recordedAmountText(mode: mode, demo: demoMode.isEnabled))
				.font(.customFont(fontFamily, style: .body))
			if let equivalent {
				Text("Equivalent dose: \(equivalent)")
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
			}
			if demoMode.isEnabled, let reflection = DoseReflectionCodec.reflection(from: event.note) {
				Text(demoMode.noteText(reflection.note) ?? demoMode.reflectionHiddenText)
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
			}
		}
		.accessibilityElement(children: .contain)
	}
}

struct CalendarHeatmapGrid: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	let data: [CalendarDay]
	let daysWindow: Int
	let medicationColor: Color
	let medicationName: String
	var amountText: ((Double) -> String)?
	let onDateTapped: (Date) -> Void
	private let calendar = Calendar.current

	@ScaledMetric private var heatmapSpacing: CGFloat = 8
	@ScaledMetric private var heatmapCellSpacing: CGFloat = 2
	@ScaledMetric private var heatmapCellHeight: CGFloat = 20
	@ScaledMetric private var heatmapCellCornerRadius: CGFloat = 3
	@ScaledMetric private var heatmapCellBorderWidth: CGFloat = 0.5
	@ScaledMetric private var legendSquareCornerRadius: CGFloat = 2
	@ScaledMetric private var legendSquareSize: CGFloat = 12

	// Calculate grid layout
	private var columns: Int { 7 } // Days of week
	private var rows: Int {
		let weeks = ceil(Double(daysWindow) / 7.0)
		return Int(weeks)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: heatmapSpacing) {
			if dynamicTypeSize.isAccessibilitySize {
				LazyVStack(spacing: heatmapSpacing) {
					ForEach(data, id: \.date) { day in
						Button {
							onDateTapped(day.date)
						} label: {
							VStack(alignment: .leading, spacing: heatmapCellSpacing) {
								Text(day.date.formatted(date: .abbreviated, time: .omitted))
									.font(.customFont(fontFamily, style: .body, weight: .medium))
								Text(day.total > 0 ? String(localized: "\(displayAmount(day.total)) logged") : emptyDayText)
									.font(.customFont(fontFamily, style: .subheadline))
									.foregroundStyle(.secondary)
							}
							.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
							.padding(heatmapSpacing)
							.background(.regularMaterial, in: RoundedRectangle(cornerRadius: heatmapCellCornerRadius))
						}
						.buttonStyle(.plain)
						.accessibilityLabel(accessibilityLabel(for: day))
						.accessibilityHint(amountText == nil ? Text("Open history for this date") : Text("View all doses for this date"))
					}
				}
			} else {
				ScrollView(.horizontal) {
					VStack(spacing: heatmapCellSpacing) {
						HStack(spacing: heatmapCellSpacing) {
							ForEach(0 ..< 7, id: \.self) { index in
								Text(calendar.veryShortWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
									.font(.customFont(fontFamily, style: .caption2))
									.foregroundStyle(.secondary)
									.frame(maxWidth: .infinity, minHeight: 44)
							}
						}
						.accessibilityHidden(true)

						LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: heatmapCellSpacing), count: 7), spacing: heatmapCellSpacing) {
							ForEach(paddedData, id: \.date) { day in
								if day.intensity >= 0 {
									Button {
										onDateTapped(day.date)
									} label: {
										Text("\(calendar.component(.day, from: day.date))")
											.font(.customFont(fontFamily, style: .caption))
											.foregroundStyle(.primary)
											.padding(4)
											.background(.regularMaterial, in: Circle())
											.frame(maxWidth: .infinity, minHeight: 44)
											.background(colorForIntensity(day.intensity), in: RoundedRectangle(cornerRadius: heatmapCellCornerRadius))
									}
									.buttonStyle(.plain)
									.accessibilityLabel(accessibilityLabel(for: day))
									.accessibilityHint(amountText == nil ? Text("Open history for this date") : Text("View all doses for this date"))
								} else {
									Color.clear.frame(height: 44)
										.accessibilityHidden(true)
								}
							}
						}
					}
					.frame(minWidth: 7 * 44 + 6 * heatmapCellSpacing)
				}
			}

			// Legend
			HStack {
				Text("Less")
					.font(.customFont(fontFamily, style: .caption))
					.foregroundStyle(.secondary)

				HStack(spacing: heatmapCellSpacing) {
					ForEach(0 ..< 5) { level in
						RoundedRectangle(cornerRadius: legendSquareCornerRadius)
							.fill(colorForIntensity(Double(level) / 4.0))
							.frame(width: legendSquareSize, height: legendSquareSize)
							.overlay(
								RoundedRectangle(cornerRadius: legendSquareCornerRadius)
									.stroke(.secondary.opacity(0.2), lineWidth: heatmapCellBorderWidth)
							)
					}
				}

				Text("More")
					.font(.customFont(fontFamily, style: .caption))
					.foregroundStyle(.secondary)

				Spacer()
			}
		}
		.accessibilityElement(children: .contain)
	}

	// Pad data to fill grid properly
	private var paddedData: [CalendarDay] {
		guard let firstDate = data.first?.date else { return data }

		let firstWeekday = calendar.component(.weekday, from: firstDate)
		let leadingEmptyDays = (firstWeekday - calendar.firstWeekday + 7) % 7

		var paddedData = data

		// Add leading empty days
		if leadingEmptyDays > 0 {
			for i in (1 ... leadingEmptyDays).reversed() {
				if let emptyDate = calendar.date(byAdding: .day, value: -i, to: firstDate) {
					paddedData.insert(CalendarDay(date: emptyDate, total: -1, intensity: -1), at: 0)
				}
			}
		}

		return paddedData
	}

	private func colorForIntensity(_ intensity: Double) -> Color {
		if intensity < 0 {
			// Empty/placeholder days
			return .clear
		} else if intensity == 0 {
			// No usage days
			return medicationColor.opacity(0.1)
		} else {
			// Usage days with intensity scaling
			return medicationColor.opacity(0.2 + (intensity * 0.8))
		}
	}

	private func displayAmount(_ amount: Double) -> String {
		amountText?(amount) ?? amount.formattedAmount
	}

	private var emptyDayText: String {
		amountText == nil ? String(localized: "No doses logged") : String(localized: "No doses in this series")
	}

	private func accessibilityLabel(for day: CalendarDay) -> String {
		let dateText = day.date.formatted(date: .abbreviated, time: .omitted)
		guard day.intensity >= 0 else {
			return String(localized: "Empty calendar cell")
		}

		if day.total > 0 {
			return String(localized: "\(dateText), \(medicationName), \(displayAmount(day.total)) logged")
		}

		if amountText != nil {
			return String(localized: "\(dateText), \(medicationName), no doses in this series")
		}
		return String(localized: "\(dateText), \(medicationName), no doses logged")
	}
}

#if DEBUG
	#Preview {
		MedicationTrendsView()
	}
#endif
