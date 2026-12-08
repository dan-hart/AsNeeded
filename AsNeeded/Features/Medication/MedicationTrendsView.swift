import ANModelKit
import Charts
import SFSafeSymbols
import SwiftUI
import TipKit

enum VisualizationType: String, CaseIterable {
	case chart
	case heatmap

	var displayName: String {
		switch self {
		case .chart: return String(localized: "Chart")
		case .heatmap: return String(localized: "Calendar")
		}
	}

	var systemImage: String {
		switch self {
		case .chart: return "chart.xyaxis.line"
		case .heatmap: return "calendar"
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
	@StateObject private var viewModel = MedicationTrendsViewModel()
	@StateObject private var quickLogCoordinator = MedicationListViewModel()
	@StateObject private var doseLogSession = LogDoseView.Session()
	@State private var showLogDosePicker = false
	@State private var pickerQuery = ""
	@State private var pendingPickerMedication: ANMedicationConcept?
	@State private var quickLogError = false
	@State private var floatingLogDoseScroll = FloatingLogDoseScrollState()
	@ScaledMetric private var floatingButtonClearance: CGFloat = 88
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
	private var doseSeries: [MedicationTrendsViewModel.DoseSeries] {
		guard let selectedRange else { return [] }
		return viewModel.doseSeries(in: selectedRange, mode: doseDisplayMode, recordedOnly: demoMode.isEnabled)
	}
	private var visibleDoseSeries: MedicationTrendsViewModel.DoseSeries? {
		let group = demoMode.isEnabled ? selectedRecordedDoseGroup : selectedDoseGroup
		let series = doseSeries
		return series.first { $0.group == group } ?? series.first
	}
	private var canSwitchDoseMode: Bool {
		guard !demoMode.isEnabled, let medication = viewModel.selectedMedication else { return false }
		if !doseSeries.isEmpty { return true }
		guard let mapping = medication.friendlyDoseConversion, medication.quantity != nil else { return false }
		return FriendlyDoseConversionService.supports(medication.prescribedUnit ?? .unit, using: mapping)
	}
	private var selectedTotals: [(day: Date, total: Double)] {
		visibleDoseSeries?.totals ?? selectedRange.map { viewModel.dailyTotals(in: $0) } ?? []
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
	@AppStorage(UserDefaultsKeys.trendsVisualizationType) private var visualizationType: VisualizationType = .chart

	@ScaledMetric private var sectionSpacing: CGFloat = 16
	@ScaledMetric private var controlsSpacing: CGFloat = 12
	@ScaledMetric private var heatmapSpacing: CGFloat = 8
	@ScaledMetric private var metricLabelSpacing: CGFloat = 6
	@ScaledMetric private var metricTitleSpacing: CGFloat = 4
	@ScaledMetric private var heatmapCellSpacing: CGFloat = 2
	@ScaledMetric private var pickerMaxWidth: CGFloat = 160
	private let metricCardPadding: CGFloat = 12
	@ScaledMetric private var metricCardCornerRadius: CGFloat = 10
	@State private var chartSelection: Date?
	@ScaledMetric private var chartHeight: CGFloat = 280
	@ScaledMetric private var chartPaddingH: CGFloat = 4
	@ScaledMetric private var chartContainerPadding: CGFloat = 16
	@ScaledMetric private var chartContainerCornerRadius: CGFloat = 12
	@ScaledMetric private var heatmapCellHeight: CGFloat = 20
	@ScaledMetric private var heatmapCellCornerRadius: CGFloat = 3
	@ScaledMetric private var heatmapCellBorderWidth: CGFloat = 0.5
	@ScaledMetric private var legendSquareCornerRadius: CGFloat = 2
	@ScaledMetric private var legendSquareSize: CGFloat = 12
	@ScaledMetric private var chartLineWidth: CGFloat = 2
	@ScaledMetric private var chartSymbolSize: CGFloat = 30
	@ScaledMetric private var clinicalCardPadding: CGFloat = 18
	@ScaledMetric private var insightBadgePaddingH: CGFloat = 10
	@ScaledMetric private var insightBadgePaddingV: CGFloat = 6

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: sectionSpacing) {
					if demoMode.isEnabled { DemoModeBanner() }
					if let med = viewModel.selectedMedication {
						switch visualizationType {
						case .chart:
							usageChart(for: med)
						case .heatmap:
							calendarHeatmap(for: med)
						}

						controlsSection
						summaryCard(for: med)
						metricsView(for: med)
					} else {
						controlsSection
						Text(widgetScope != nil ? String(localized: "This medication is unavailable. Choose another medication in Edit Widget.") : viewModel.medications.isEmpty ? String(localized: "Add a medication in the Medication tab to see its recorded doses and trends.") : String(localized: "Select a medication in the toolbar to see its trends."))
							.font(.customFont(fontFamily, style: .body))
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity, alignment: .leading)
					}

					if viewModel.selectedMedication != nil,
					   selectedTotals.contains(where: { $0.total > 0 }) {
						SupportSuggestionView(onSupportTapped: { showSupportPage = true })
							.padding(.bottom, chartContainerPadding)
					}
				}
				.padding(.horizontal)
				.padding(.vertical)
			}
			.collapsesFloatingLogDose(floatingLogDoseScroll)
			.safeAreaInset(edge: .bottom, spacing: 0) {
				if !loggableMedications.isEmpty { Color.clear.frame(height: floatingButtonClearance) }
			}
			.overlay(alignment: .bottomTrailing) {
				if !loggableMedications.isEmpty { primaryLogDoseButton }
			}
			.customNavigationTitle("Trends", displayMode: .large)
			.navigationDestination(isPresented: $showSupportPage) { SupportView() }
			.navigationSubtitle(Text(verbatim: "\(viewModel.selectedMedication?.demoDisplayName ?? String(localized: "Select Medication")) · \(rangeTitle)")
				.font(.customFont(fontFamily, style: .subheadline)))
			.toolbar {
				ToolbarItemGroup(placement: .topBarTrailing) {
					medicationMenu
					timeRangeMenu
					if canSwitchDoseMode {
						DoseDisplayModeMenu(selection: $doseDisplayMode)
					}
				}
			}
			.tint(.accent)
			.alert("Couldn’t Log Dose", isPresented: $quickLogError) {
				Button("OK", role: .cancel) {}
			} message: { Text("We couldn’t save this change. Please try again.") }
			.overlay(alignment: .top) {
				if quickLogCoordinator.showQuickLogToast {
					QuickLogToastView(
						medicationName: quickLogCoordinator.quickLogMedicationName,
						doseAmount: quickLogCoordinator.quickLogDoseAmount,
						doseUnit: quickLogCoordinator.quickLogDoseUnit,
						accentColor: quickLogCoordinator.quickLogAccentColor,
						isVisible: quickLogCoordinator.showQuickLogToast,
						feedback: quickLogCoordinator.quickLogFeedback,
						isUndoing: quickLogCoordinator.isUndoingQuickLog,
						onDismiss: { quickLogCoordinator.dismissQuickLogToast() },
						onUndo: { eventID in Task { if !(await quickLogCoordinator.undoLastQuickLog(eventID: eventID)) { quickLogError = true } } })
				}

			}
			.sheet(item: $reviewedDay) { day in
				TrendDayDoseReview(date: day.date, mode: doseDisplayMode, entries: viewModel.events.filter {
					Calendar.current.isDate($0.date, inSameDayAs: day.date)
				})
			}
			.sheet(isPresented: $showCustomRange) {
				MedicationDateRangeSheet(initialRange: selectedRange, earliestEvent: viewModel.events.first?.date) { range in
					customRange = range
				}
			}
			.sheet(isPresented: $quickLogCoordinator.showSupportView) {
				NavigationStack {
					SupportView()
						.toolbar {
							ToolbarItem(placement: .topBarTrailing) {
								Button(role: .close) { quickLogCoordinator.showSupportView = false }
									.accessibilityLabel("Close support")
							}
						}
				}
			}
			.sheet(isPresented: $showLogDosePicker, onDismiss: {
				pickerQuery = ""
				guard let medication = pendingPickerMedication else { return }
				pendingPickerMedication = nil
				quickLogCoordinator.logMedication = loggableMedications.first { $0.id == medication.id }
			}) {
				LogDosePickerSheet(medications: loggableMedications, query: $pickerQuery,
					onSelect: { medication in
						pendingPickerMedication = medication
						showLogDosePicker = false
					}, onQuickLog: { medication in
						await quickLogCoordinator.quickLog(medication: medication)
					}, onQuickLogSuccess: { _ in
						AppTips.didQuickLog()
						showLogDosePicker = false
					})
			}
			.sheet(item: $quickLogCoordinator.logMedication, onDismiss: {
				if quickLogCoordinator.logMedication == nil { doseLogSession.reset() }
			}) { med in
				LogDoseView(medication: med, source: "trends_sheet", draft: doseLogSession.draft(for: med)) { dose, event, operationID, isBackdated in
					await quickLogCoordinator.logDose(med: med, dose: dose, event: event,
						source: "trends_sheet", operationID: operationID, isBackdated: isBackdated)
				}
			}
			.onAppear {
				viewModel.ensureValidSelection()
			}
		}
	}

	private var loggableMedications: [ANMedicationConcept] {
		LogDosePickerModel.medications(from: quickLogCoordinator.sortedMedications)
	}

	private var floatingQuickLogMedication: ANMedicationConcept? {
		LogDosePickerModel.quickLogMedication(selectedID: viewModel.selectedMedication?.id,
			useLastLogged: false, lastLoggedID: nil, from: loggableMedications)
	}

	private var primaryLogDoseButton: some View {
		let medication = floatingQuickLogMedication.flatMap { QuickLogHintPolicy.canQuickLog($0) ? $0 : nil }
		return FloatingLogDoseButton(quickLogMedication: medication, tint: viewModel.selectedMedication?.displayColor ?? .accent, scrollState: floatingLogDoseScroll, onChoose: {
			pendingPickerMedication = nil
			pickerQuery = ""
			showLogDosePicker = true
		}, onQuickLog: medication.map { medication in { await quickLog(medication) } })
	}

	private func quickLog(_ medication: ANMedicationConcept) async -> Bool {
		guard let current = floatingQuickLogMedication, current.id == medication.id,
			QuickLogHintPolicy.canQuickLog(current) else { return false }
		let saved = await quickLogCoordinator.quickLog(medication: current)
		if !saved { quickLogError = true }
		return saved
	}

	private var controlsSection: some View {
		VStack(alignment: .leading, spacing: controlsSpacing) {
			Text("Showing complete days through yesterday. Today’s doses appear after the day is complete.")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)


			if dynamicTypeSize.isAccessibilitySize {
				visualizationPicker
					.pickerStyle(.menu)
			} else {
				visualizationPicker
					.pickerStyle(.segmented)
			}
		}
		.padding(clinicalCardPadding)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: chartContainerCornerRadius, style: .continuous))
	}

	private var medicationMenu: some View {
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
			Label("Filter Medications", systemSymbol: .line3HorizontalDecrease)
		}
		.disabled(viewModel.medications.isEmpty)
		.accessibilityLabel("Trends medication filter")
		.accessibilityValue(viewModel.selectedMedication?.demoDisplayName ?? String(localized: "Not selected"))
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
	private func summaryCard(for med: ANMedicationConcept) -> some View {
		VStack(alignment: .leading, spacing: controlsSpacing) {
			VStack(alignment: .leading, spacing: controlsSpacing) {
				VStack(alignment: .leading, spacing: metricTitleSpacing) {
					Text(med.demoDisplayName)
						.demoNameRedacted()
						.font(.customFont(fontFamily, style: .title3, weight: .semibold))
						.foregroundStyle(.primary)
						.noTruncate()

					Text(viewModel.patternSummary)
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}


				TimelineView(.periodic(from: .now, by: 1)) { context in
					let availability = viewModel.doseAvailability(at: context.date)
					if demoMode.isEnabled {
						if needsReview(availability, at: context.date) {
							insightBadge(text: demoMode.warningTitle, tint: demoMode.warningColor, symbol: demoMode.warningSymbol)
						}
					} else if let nextDate = availability.eligibleDate {
						if nextDate > context.date {
							insightBadge(text: String(localized: "Next saved window \(nextDate.formatted(date: .abbreviated, time: .shortened))"), tint: .orange)
						} else {
							insightBadge(text: String(localized: "Saved limits met"), tint: med.displayColor)
						}
					} else {
						insightBadge(text: availability.message, tint: .secondary)
					}
				}
			}

			if let refillProjection = viewModel.refillProjection {
				HStack(alignment: .top, spacing: controlsSpacing) {
					Image(systemSymbol: refillProjection.urgent ? .exclamationmarkTriangleFill : .shippingboxFill)
						.foregroundStyle(refillProjection.urgent ? .orange : med.displayColor)
						.accessibilityHidden(true)
					Text(refillProjection.statusMessage)
						.font(.customFont(fontFamily, style: .caption))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		}
		.padding(clinicalCardPadding)
		.background(
			LinearGradient(
				colors: [med.displayColor.opacity(0.12), med.displayColor.opacity(0.04)],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			),
			in: RoundedRectangle(cornerRadius: chartContainerCornerRadius, style: .continuous)
		)
		.overlay(
			RoundedRectangle(cornerRadius: chartContainerCornerRadius, style: .continuous)
				.strokeBorder(med.displayColor.opacity(0.12), lineWidth: 1)
		)
		.accessibilityElement(children: .combine)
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
				?? preferredUnit?.localizedCompactAmount(for: average) ?? average.formatted(.number)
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
				metricCard(title: String(localized: "Quantity"), value: qtyText, systemImage: .pill)

				if viewModel.usagePercentage != nil {
					metricCard(title: String(localized: "Usage"), value: usageText, systemImage: .chartPieFill)
						.accessibilityLabel("Medication usage progress: \(usageText)")
				}

				metricCard(title: String(localized: "Until Refill"), value: refillText, systemImage: .calendar)
				metricCard(title: String(localized: "Estimated Supply"), value: etaText, systemImage: .hourglass)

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
							.foregroundStyle(viewModel.selectedMedication?.displayColor ?? .accent)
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

	private func visualizationHeader(_ title: String, medication: ANMedicationConcept) -> some View {
		VStack(alignment: .leading, spacing: metricTitleSpacing) {
			Text(medication.demoDisplayName)
				.demoNameRedacted()
				.font(.customFont(fontFamily, style: .title3, weight: .semibold))
				.noTruncate()
			Text(verbatim: "\(title) · \(selectedRange?.displayName ?? rangeTitle)")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	@ViewBuilder
	private func usageChart(for med: ANMedicationConcept) -> some View {
		let data = selectedTotals
		if data.isEmpty {
			Text("No doses recorded in this range. Choose another range or open History to review your entries.")
				.font(.customFont(fontFamily, style: .body))
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		} else {
			let labelCount = min(data.count, chartAxisLabelCount)
			// Keep both ends of the range visible, with evenly spaced dates between them.
			let axisDates = (0 ..< labelCount).map { index in
				data[index * (data.count - 1) / max(1, labelCount - 1)].day
			}
			let selectedPoint = MedicationTrendsViewModel.chartPoint(at: chartSelection, in: data, calendar: .current)
			VStack(alignment: .leading, spacing: controlsSpacing) {
				visualizationHeader(String(localized: "Daily Usage"), medication: med)
				doseSeriesControl
				chartReadout(for: selectedPoint)

				Chart {
					if let selectedPoint {
						RuleMark(x: .value("Day", selectedPoint.day, unit: .day))
							.foregroundStyle(.secondary)
							.accessibilityHidden(true)
					}
					ForEach(data, id: \.day) { item in
						// Area mark for visual appeal
						AreaMark(
							x: .value("Day", item.day, unit: .day),
							y: .value("Total", item.total)
						)
						.foregroundStyle(.linearGradient(
							colors: [med.displayColor.opacity(0.4), med.displayColor.opacity(0.1), .clear],
							startPoint: .top,
							endPoint: .bottom
						))

						// Line mark for clarity
						LineMark(
							x: .value("Day", item.day, unit: .day),
							y: .value("Total", item.total)
						)
						.interpolationMethod(.linear)
						.foregroundStyle(med.displayColor)
						.lineStyle(StrokeStyle(lineWidth: chartLineWidth))

						// Point marks for data points
						if item.total > 0 {
							PointMark(
								x: .value("Day", item.day, unit: .day),
								y: .value("Total", item.total)
							)
							.foregroundStyle(med.displayColor)
							.symbolSize(chartSymbolSize)
						}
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
				.onChange(of: med.id) { _, _ in chartSelection = nil }
				.onChange(of: selectedRange) { _, _ in chartSelection = nil }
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
									if dynamicTypeSize.isAccessibilitySize && daysWindow > 7 {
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
								.foregroundStyle(.secondary)
								.fixedSize()
							}
						}
					}
				}
				.chartYAxis {
					AxisMarks(position: .leading) { value in
						AxisGridLine()
							.foregroundStyle(.secondary.opacity(0.2))
						if demoMode.isEnabled, let amount = value.as(Double.self) {
							AxisValueLabel {
								Text(RecordedDoseGroup.original(.unit).text(for: amount))
									.font(.customFont(fontFamily, style: .caption))
									.foregroundStyle(.secondary)
							}
						} else {
							AxisValueLabel()
								.foregroundStyle(.secondary)
						}
					}
				}
				.chartBackground { _ in
					Rectangle()
						.fill(.clear)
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
					if visibleDoseSeries != nil, let date = selectedPoint?.day {
						reviewedDay = ReviewedDay(date: date)
					} else if let medicationID = viewModel.selectedMedicationID {
						navigationManager.navigateToHistory(medicationID: medicationID.uuidString, range: selectedRange)
					}
				}
				if visibleDoseSeries != nil, let date = selectedPoint?.day {
					Button {
						reviewedDay = ReviewedDay(date: date)
					} label: {
						Label("View doses for this day", systemSymbol: .listBullet)
							.font(.customFont(fontFamily, style: .body))
							.frame(minHeight: 44)
					}
				}
				Button {
					if let medicationID = viewModel.selectedMedicationID {
						navigationManager.navigateToHistory(date: visibleDoseSeries == nil ? nil : chartSelection,
							medicationID: medicationID.uuidString, range: selectedRange)
					}
				} label: {
					Label("View History", systemSymbol: .clock)
						.font(.customFont(fontFamily, style: .body))
						.frame(minHeight: 44)
				}
				.accessibilityLabel("View history for \(med.demoDisplayName)")
			}
			.padding(chartContainerPadding)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: chartContainerCornerRadius))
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
		guard let point else { return String(localized: "Drag across the chart to see daily usage.") }
		let date = point.day.formatted(date: .abbreviated, time: .omitted)
		let amount = visibleDoseSeries.map { seriesAmount(point.total, in: $0) }
			?? viewModel.preferredUnit.map { demoMode.displayUnit($0).localizedCompactAmount(for: point.total) }
			?? point.total.formatted(.number)
		return String(localized: "\(date) · \(amount)")
	}

	@ViewBuilder
	private func calendarHeatmap(for med: ANMedicationConcept) -> some View {
		let series = visibleDoseSeries
		let data = series.map { viewModel.calendarHeatmapData(for: $0) }
			?? selectedRange.map { viewModel.calendarHeatmapData(in: $0) } ?? []
		if data.isEmpty {
			Text("No doses recorded in this range. Choose another range or open History to review your entries.")
				.font(.customFont(fontFamily, style: .body))
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .leading)
		} else {
			VStack(alignment: .leading, spacing: controlsSpacing) {
				visualizationHeader(String(localized: "Usage Calendar"), medication: med)
				doseSeriesControl

				CalendarHeatmapGrid(
					data: data,
					daysWindow: daysWindow,
					medicationColor: med.displayColor,
					medicationName: med.demoDisplayName,
					amountText: series.map { selected in { seriesAmount($0, in: selected) } },
					onDateTapped: { date in
						if series != nil {
							reviewedDay = ReviewedDay(date: date)
						} else if let medicationID = viewModel.selectedMedicationID {
							navigationManager.navigateToHistory(date: date, medicationID: medicationID.uuidString, range: selectedRange)
						}
					}
				)
			}
			.padding(chartContainerPadding)
			.background(.regularMaterial, in: RoundedRectangle(cornerRadius: chartContainerCornerRadius))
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
		let primary = event.dose.map { dose in
			if !demoMode.isEnabled, let text = FriendlyDoseConversionService.text(for: dose, mode: mode, using: mapping) {
				return text
			}
			return demoMode.displayUnit(dose.unit).localizedCompactAmount(for: dose.amount)
		}
		let equivalent = event.dose.flatMap {
			FriendlyDoseConversionService.text(for: $0, mode: mode == .friendly ? .measured : .friendly, using: mapping)
		}
		return VStack(alignment: .leading, spacing: 4) {
			Text(event.date.formatted(date: .omitted, time: .shortened))
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
			Text(primary ?? String(localized: "No usable amount recorded"))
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
		.accessibilityElement(children: .combine)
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
