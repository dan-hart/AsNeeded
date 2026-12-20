import Accessibility
import ANModelKit
import Combine
import Foundation
import SFSafeSymbols
import SwiftUI
import TipKit

private enum HistoryEntryMutation {
	case edit
	case delete
}

private enum HistoryEditorIntent {
	case edit
	case reflect
}

private struct HistoryEditorPresentation: Identifiable {
	let event: ANEventConcept
	let intent: HistoryEditorIntent

	var id: UUID { event.id }
}

// List can evaluate offscreen sections while collecting row identities.
// Defer formatting and accessibility labels until the content is requested.
private struct HistoryContent<Content: View>: View {
	@ViewBuilder let content: () -> Content

	var body: some View { content() }
}

struct MedicationHistoryView: View {
	private enum Anchor: Hashable {
		case day(Date)
		case entry(UUID)
	}

	private struct ScrollRequest: Equatable {
		let id = UUID()
		let target: Anchor
	}

	private struct Feedback {
		let id = UUID()
		var target: Anchor?
		var message: String?
		var changedSubtotals: Set<MedicationHistoryViewModel.SubtotalID> = []
	}

	@AppStorage(UserDefaultsKeys.historyDoseDisplayMode) private var doseDisplayMode: DoseDisplayMode = .friendly
	@AppStorage(UserDefaultsKeys.disabledMedicationReflectionIDs) private var reflectionPreferences = MedicationReflectionPreferences()
	@AppStorage(UserDefaultsKeys.historyShowsDailyTotals) private var showDailyTotals = UserDefaultsKeys.defaultHistoryShowsDailyTotals
	@ObservedObject private var demoMode = DemoModeState.shared
	@State private var showSupportPage = false
	@StateObject private var doseLogSession = LogDoseView.Session()
	@StateObject private var viewModel = MedicationHistoryViewModel()
	// Reuse the existing atomic dose/Undo coordinator on both tabs.
	@StateObject private var quickLogCoordinator = MedicationListViewModel(observesMedicationList: false)
	@State private var quickLogError = false
	@State private var floatingLogDoseScroll = FloatingLogDoseScrollState()
	@State private var showLogDosePicker = false
	@State private var pickerQuery = ""
	@State private var pendingPickerMedication: ANMedicationConcept?

	@EnvironmentObject private var navigationManager: NavigationManager
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var logMedication: ANMedicationConcept?
	@State private var scrollRequest: ScrollRequest?
	@State private var feedback: Feedback?
	@State private var pendingJumpDate: Date?
	@State private var pendingEditorFeedback: Feedback?
	@AccessibilityFocusState(for: .voiceOver) private var focusedEntry: UUID?
	@State private var showDatePicker = false
	@State private var showCustomRange = false
	@State private var lastHistoryRequestID: UUID?
	@State private var selectedDate = Date()
	@State private var pendingReflection: ANEventConcept?
	@State private var showDemoModeDisableConfirmation = false
	@State private var editorPresentation: HistoryEditorPresentation?
	@State private var reviewingDose: ANEventConcept?
	@State private var reviewEditID: UUID?

	@ScaledMetric private var emptySectionSpacing: CGFloat = 24
	@ScaledMetric private var entrySpacing: CGFloat = 8
	@ScaledMetric private var noteTopSpacing: CGFloat = 4
	@ScaledMetric private var sectionHeaderSpacing: CGFloat = 2
	@ScaledMetric private var medicationColorCircleSize: CGFloat = 26
	@ScaledMetric private var colorCircleShadowRadius: CGFloat = 3
	@ScaledMetric private var colorCircleStrokeWidth: CGFloat = 0.5
	@ScaledMetric private var pickerContainerPaddingV: CGFloat = 12
	@ScaledMetric private var fabPaddingH: CGFloat = 24
	@ScaledMetric private var floatingButtonClearance: CGFloat = 88
	@ScaledMetric private var reflectionBadgePaddingH: CGFloat = 8
	@ScaledMetric private var reflectionBadgePaddingV: CGFloat = 5

	private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

	// MARK: - Private ViewBuilders

	@ViewBuilder
	private func emptyHistoryView(for selected: ANMedicationConcept) -> some View {
		Spacer()
		VStack(spacing: emptySectionSpacing) {
			Text("No history for \(selected.demoDisplayName).")
				.demoNameRedacted()
				.font(.customFont(fontFamily, style: .body))
				.foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, alignment: .center)
				.noTruncate()
			Text("Use Log Dose to record a dose you have taken.")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
		}
		Spacer()
	}

	private func historyDoseDetails(for date: Date, doseText: String?) -> some View {
		let time = date.formatted(date: .omitted, time: .shortened)
		let details = doseText.map { "\(time) – \($0)" } ?? time
		let relative = relativeShortIfToday(date)
		return ViewThatFits(in: .horizontal) {
			HStack(alignment: .firstTextBaseline, spacing: 8) {
				Text(details)
					.font(.customFont(fontFamily, style: .subheadline))
				if let relative {
					Text(relative)
						.font(.customFont(fontFamily, style: .footnote))
						.foregroundStyle(.secondary)
				}
			}
			.fixedSize(horizontal: true, vertical: true)

			VStack(alignment: .leading, spacing: sectionHeaderSpacing) {
				Text(details)
					.font(.customFont(fontFamily, style: .subheadline))
					.noTruncate()
				if let relative {
					Text(relative)
						.font(.customFont(fontFamily, style: .footnote))
						.foregroundStyle(.secondary)
						.noTruncate()
				}
			}
		}
	}

	@ViewBuilder
	private func historyListView(_ groups: [MedicationHistoryViewModel.Day]) -> some View {
		let showButtonDay: Date? = if !showDailyTotals, viewModel.isShowingAllMedications,
			groups.contains(where: { !$0.medicationTotals.isEmpty })
		{
			groups.first?.day
		} else {
			nil
		}

		ScrollViewReader { proxy in
			List {
				ForEach(groups, id: \.day) { group in
					Section(header: HistoryContent {
						sectionHeader(for: group, offersDailyTotals: group.day == showButtonDay)
					}) {
						ForEach(group.entries, id: \.id) { event in
							// Give List a single row without evaluating the first entry of
							// every day. Row backgrounds belong on the outer container.
							let isSavedEntry = feedback?.target == .entry(event.id)
							VStack(alignment: .leading, spacing: 0) {
								HistoryContent { historyRow(for: event, isSavedEntry: isSavedEntry) }
							}
							.listRowBackground(isSavedEntry ? Color.accent.opacity(0.12) : nil)
						}
						if showDailyTotals, viewModel.isShowingAllMedications, !group.medicationTotals.isEmpty {
							HistoryContent { dailyTotalsRow(for: group) }
								.swipeActions(edge: .trailing, allowsFullSwipe: false) {
									Button {
										showDailyTotals = false
									} label: {
										Label("Hide daily totals", systemSymbol: .eyeSlash)
									}
									.tint(.accent)
								}
						}
					}
				}
				SupportSuggestionView(onSupportTapped: { showSupportPage = true })
					.listRowInsets(EdgeInsets())
					.listRowBackground(Color.clear)
					.listRowSeparator(.hidden)
					.environment(\.defaultMinListRowHeight, 0)
			}
			.collapsesFloatingLogDose(floatingLogDoseScroll)
			.listStyle(.insetGrouped)
			.onChange(of: scrollRequest, initial: true) { _, request in
				guard let request else { return }
				// Reuse ForEach IDs. Leave the section header and jump feedback visible
				// above the first entry, clear of the collapsed navigation bar.
				withAnimation(reduceMotion ? nil : .default) {
					switch request.target {
					case let .entry(id): proxy.scrollTo(id, anchor: .center)
					case let .day(day):
						if let first = groups.first(where: { $0.day == day })?.entries.first {
							proxy.scrollTo(first.id, anchor: UnitPoint(x: 0.5, y: dynamicTypeSize.isAccessibilitySize ? 0.4 : 0.2))
						}
					}
				}
				scrollRequest = nil
			}
		}
	}

	private var showDailyTotalsButton: some View {
		Button {
			showDailyTotals = true
		} label: {
			Text("Show daily totals")
				.font(.customFont(fontFamily, style: .footnote, weight: .semibold))
				.frame(minHeight: 44)
				.contentShape(Rectangle())
		}
		.buttonStyle(.borderless)
		.tint(.accent)
	}

	private func historyRow(for event: ANEventConcept, isSavedEntry: Bool) -> some View {
		let medication = event.medication.map { viewModel.currentMedication(for: $0) }
		let reflection = DoseReflectionCodec.reflection(from: event.note)
		let note = reflection?.note
		let reflectionsEnabled = reflectionPreferences.isEnabled(for: medication?.id)
		let reflectionAction = demoMode.isEnabled || reflection == nil
			? String(localized: "Reflect") : String(localized: "Edit reflection")
		let doseText = presentedDose(for: event)
		let highlights = reflectionHighlights(for: reflection)
		let tint = viewModel.isShowingAllMedications ? Color.accent : (medication?.demoDisplayColor ?? .accent)

		return VStack(alignment: .leading, spacing: entrySpacing) {
			HStack(alignment: .center, spacing: 8) {
				Button {
					editorPresentation = HistoryEditorPresentation(event: event, intent: .edit)
				} label: {
					HStack(alignment: .center) {
						if !dynamicTypeSize.isAccessibilitySize, viewModel.isShowingAllMedications, let medication {
							medicationIcon(for: medication)
						}

						VStack(alignment: .leading, spacing: sectionHeaderSpacing) {
							if viewModel.isShowingAllMedications, let medication {
								Text(medication.demoDisplayName)
									.demoNameRedacted()
									.font(.customFont(fontFamily, style: .headline))
									.noTruncate()
							}

							historyDoseDetails(for: event.date, doseText: doseText)
							if isSavedEntry {
								feedbackLabel(String(localized: "Entry saved"))
							}
						}
						.fixedSize(horizontal: false, vertical: true)
						Spacer()
					}
					.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(historyAccessibilityLabel(for: event, medication: medication, doseText: doseText, hasNote: note != nil))
				.accessibilityHint("Edit this dose entry")
				.accessibilityValue(isSavedEntry ? Text("Entry saved") : Text(verbatim: ""))
				.accessibilityFocused($focusedEntry, equals: event.id)
				.background {
					if isSavedEntry {
						Color.clear
							.task(id: feedback?.id) {
								await Task.yield()
								if !Task.isCancelled { focusedEntry = event.id }
							}
					}
				}
			}

			if let warning = viewModel.doseWarnings[event.id] {
				Button {
					reviewingDose = event
				} label: {
					let titles = demoMode.isEnabled ? [] : HistoryDoseWarningView.warningTitles(for: warning)
					if demoMode.isEnabled || !titles.isEmpty {
						HistoryDoseWarningLabel(titles: titles)
					} else {
						Label("Couldn’t check dose amount", systemSymbol: .infoCircle)
							.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
							.foregroundStyle(Color.accent)
							.fixedSize(horizontal: false, vertical: true)
							.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
							.contentShape(Rectangle())
					}
				}
				.buttonStyle(.plain)
				.multilineTextAlignment(.leading)
				.accessibilityHint("Review dose details")
			}

			if !highlights.isEmpty {
				let reflectionLayout = dynamicTypeSize.isAccessibilitySize
					? AnyLayout(VStackLayout(alignment: .leading, spacing: entrySpacing))
					: AnyLayout(HStackLayout(spacing: sectionHeaderSpacing))
				reflectionLayout {
					ForEach(highlights.indices, id: \.self) { index in
						reflectionBadge(highlights[index], tint: tint)
					}
				}
			}

			if demoMode.isEnabled {
				if let placeholder = demoMode.noteText(note) {
					Label(placeholder, systemSymbol: .lock)
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
						.padding(.top, noteTopSpacing)
				} else if reflection?.hasStructuredFields == true {
					Text(demoMode.reflectionHiddenText)
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
				}
			} else if let note {
				NoteDisplayCardComponent(
					noteText: note,
					medicationColor: tint,
					onEdit: reflectionsEnabled ? { requestReflection(for: event) } : nil
				)
				.padding(.top, noteTopSpacing)
			}

			if reflectionsEnabled, let medication {
				HStack(spacing: 0) {
					Button {
						requestReflection(for: event)
					} label: {
						Label(reflectionAction, systemSymbol: .heartTextSquare)
							.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
							.foregroundStyle(Color.accent)
							.fixedSize(horizontal: false, vertical: true)
							.frame(minHeight: 44, alignment: .leading)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)

					Button {
						reflectionPreferences.setEnabled(false, for: medication.id)
					} label: {
						Text("Turn off")
							.font(.customFont(fontFamily, style: .caption, weight: .medium))
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
							.frame(minWidth: 44, minHeight: 44)
							.padding(.horizontal, 12)
							.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityLabel("Turn off reflections for \(medication.demoDisplayName)")
					.accessibilityHint("You can turn them back on in Medication Details.")
				}
			}
		}
		.contentShape(Rectangle())
		.accessibilityElement(children: .contain)
		.accessibilityActions {
			Button("Edit entry") {
				editorPresentation = HistoryEditorPresentation(event: event, intent: .edit)
			}
			if reflectionsEnabled {
				Button(reflectionAction) { requestReflection(for: event) }
			}
		}
		.swipeActions(edge: .trailing) {
			Button {
				editorPresentation = HistoryEditorPresentation(event: event, intent: .edit)
			} label: {
				Label("Edit", systemSymbol: .pencil)
			}
			.tint(.accent)

			Button(role: .destructive) {
				Task {
					let previousGroups = viewModel.groupedHistory
					if await viewModel.deleteEvent(event) {
						presentFeedback(mutationFeedback(for: .delete, eventID: event.id, previousGroups: previousGroups))
					}
				}
			} label: {
				Label("Delete", systemSymbol: .trash)
			}
			.tint(.red)
			.disabled(viewModel.isMutating)
		}
	}

	private func reflectionBadge(_ highlight: String, tint: Color) -> some View {
		Text(highlight)
			.font(.customFont(fontFamily, style: .caption, weight: .medium))
			.noTruncate()
			.foregroundStyle(tint)
			.padding(.horizontal, reflectionBadgePaddingH)
			.padding(.vertical, reflectionBadgePaddingV)
			.background(tint.opacity(0.12), in: Capsule())
	}

	private func medicationIcon(for medication: ANMedicationConcept) -> some View {
		let color = medication.demoDisplayColor
		return Image(systemName: medication.demoDisplaySymbol)
			.font(.customFont(fontFamily, style: .caption, weight: .medium))
			.symbolRenderingMode(.hierarchical)
			.foregroundStyle(color)
			.frame(width: medicationColorCircleSize, height: medicationColorCircleSize)
			.background {
				Circle()
					.fill(color.opacity(0.15))
					.shadow(color: color.opacity(0.4), radius: colorCircleShadowRadius, x: 0, y: 1)
					.overlay(Circle().stroke(.white.opacity(0.3), lineWidth: colorCircleStrokeWidth))
			}
			.accessibilityHidden(true)
	}

	private func makeWarningReview(_ warning: MedicationHistoryDoseWarningService.Warning, for event: ANEventConcept)
		-> HistoryDoseWarningView.Review {
		let medication = event.medication.map { viewModel.currentMedication(for: $0) }
		let rolling = warning.rolling == nil ? [] : viewModel.rollingWarningEntries(for: event)
		var ids = Set(rolling.map(\.id))
		ids.insert(event.id)
		if let previous = warning.spacing?.previous { ids.insert(previous.id) }
		let mappings = viewModel.events.reduce(into: [UUID: ANFriendlyDoseConversion]()) { result, record in
			guard ids.contains(record.id) else { return }
			result[record.id] = RecordedDoseGroup.usableMapping(for: record)
		}
		return .init(warning: warning, dose: .init(event), medicationName: medication?.demoDisplayName,
			rollingEntries: rolling, recordedMappings: mappings, limitMapping: medication?.friendlyDoseConversion)
	}

	private func presentedDose(for event: ANEventConcept) -> String? {
		if !demoMode.isEnabled { return viewModel.presentedDose(for: event, mode: doseDisplayMode) }
		return event.dose.map { ANUnitConcept.unit.localizedCompactAmount(for: $0.amount) }
	}

	private func formattedSubtotal(_ total: MedicationHistoryViewModel.Day.MedicationTotal) -> String {
		if demoMode.isEnabled {
			let amounts = total.recordedAmounts.values.sorted().map { RecordedDoseGroup.original(.unit).text(for: $0) }
			let list = amounts.formatted(.list(type: .and))
			return amounts.count > 1 ? String(localized: "Separate totals: \(list)") : list
		}
		return total.amounts.sorted { $0.key.rawValue < $1.key.rawValue }
			.map { unit, amount in RecordedDoseGroup.original(unit).text(for: amount) }
			.formatted(.list(type: .and))
	}

	private func formattedConversionSubtotal(_ total: MedicationHistoryViewModel.Day.MedicationTotal, mode: DoseDisplayMode) -> String {
		let amounts = mode == .friendly ? total.friendlyAmounts.filter { $0.key.isFriendly } : total.measuredAmounts
		let includesStrength = mode == .friendly && amounts.count > 1
		return amounts.map { group, amount in
			group.historySubtotal(for: amount, includesStrength: includesStrength)
		}
		.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
		.joined(separator: "\n")
	}

	private func dailyTotalsRow(for group: MedicationHistoryViewModel.Day) -> some View {
		let rows = group.medicationTotals.map { total in
			(medication: viewModel.currentMedication(for: total.medication), total: total)
		}.sorted { lhs, rhs in
			switch lhs.medication.demoDisplayName.localizedStandardCompare(rhs.medication.demoDisplayName) {
			case .orderedSame: lhs.medication.id.uuidString < rhs.medication.id.uuidString
			case .orderedAscending: true
			case .orderedDescending: false
			}
		}
		let showsConversions = !demoMode.isEnabled && rows.contains { $0.total.hasConversion }

		return VStack(alignment: .leading, spacing: sectionHeaderSpacing * 3) {
			Text("Daily totals", comment: "Heading for the per-medication dose totals below each day in History.")
				.font(.customFont(fontFamily, style: .caption, weight: .semibold))
				.foregroundStyle(.secondary)
				.accessibilityAddTraits(.isHeader)

			if showsConversions && !dynamicTypeSize.isAccessibilitySize {
				Grid(alignment: .leading, horizontalSpacing: entrySpacing, verticalSpacing: sectionHeaderSpacing * 3) {
					GridRow(alignment: .firstTextBaseline) {
						Color.clear.frame(height: 0)
							.accessibilityHidden(true)
						subtotalHeading(.friendly)
							.gridColumnAlignment(.trailing)
						subtotalHeading(.measured)
							.gridColumnAlignment(.trailing)
					}
					ForEach(rows, id: \.medication.id) { row in
						let changed = isSubtotalChanged(for: row.medication.id, on: group.day)
						GridRow(alignment: .firstTextBaseline) {
							dailyTotalMedication(row.medication, changed: changed)
								.frame(maxWidth: .infinity, alignment: .leading)
							if row.total.hasConversion {
								subtotalValue(formattedConversionSubtotal(row.total, mode: .friendly), mode: .friendly)
								subtotalValue(formattedConversionSubtotal(row.total, mode: .measured), mode: .measured)
							} else {
								Color.clear.frame(width: 0, height: 0)
									.accessibilityHidden(true)
								subtotalValue(formattedSubtotal(row.total))
							}
						}
					}
				}
			} else {
				ForEach(rows, id: \.medication.id) { row in
					let changed = isSubtotalChanged(for: row.medication.id, on: group.day)
					if showsConversions && row.total.hasConversion {
						VStack(alignment: .leading, spacing: sectionHeaderSpacing * 2) {
							dailyTotalMedication(row.medication, changed: changed)
							ForEach(DoseDisplayMode.allCases, id: \.self) { mode in
								subtotalHeading(mode)
									.accessibilityHidden(true)
								subtotalValue(formattedConversionSubtotal(row.total, mode: mode), mode: mode)
							}
						}
					} else {
						dailyTotal(for: row.medication, total: formattedSubtotal(row.total), changed: changed)
					}
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	private func isSubtotalChanged(for medicationID: UUID, on day: Date) -> Bool {
		feedback?.changedSubtotals.contains(.init(day: day, medicationID: medicationID)) == true
	}

	private func subtotalHeading(_ mode: DoseDisplayMode) -> some View {
		Text(mode.title)
			.font(.customFont(fontFamily, style: .caption, weight: .semibold))
			.foregroundStyle(.secondary)
	}

	private func subtotalValue(_ amount: String, mode: DoseDisplayMode? = nil) -> some View {
		Text(amount)
			.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
			.monospacedDigit()
			.multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
			.noTruncate()
			.accessibilityLabel(mode.map { Text("\($0.title) \(amount)") } ?? Text(amount))
	}

	private func dailyTotalMedication(_ medication: ANMedicationConcept, changed: Bool) -> some View {
		HStack(spacing: entrySpacing) {
			Group {
				if changed {
					Image(systemSymbol: .checkmarkCircleFill)
						.foregroundStyle(Color.accent)
				} else {
					Circle().fill(medication.demoDisplayColor).frame(width: 7, height: 7)
				}
			}
			.accessibilityHidden(true)
			Text(medication.demoDisplayName)
				.demoNameRedacted()
				.font(.customFont(fontFamily, style: .subheadline))
				.noTruncate()
		}
		.accessibilityElement(children: .combine)
		.accessibilityValue(changed ? Text("Updated subtotal") : Text(verbatim: ""))
	}

	private func dailyTotal(for medication: ANMedicationConcept, total: String, changed: Bool) -> some View {
		let layout = dynamicTypeSize.isAccessibilitySize
			? AnyLayout(VStackLayout(alignment: .leading, spacing: sectionHeaderSpacing))
			: AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: entrySpacing))

		return layout {
			dailyTotalMedication(medication, changed: changed)
				.frame(maxWidth: .infinity, alignment: .leading)

			Text(total)
				.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
				.monospacedDigit()
				.multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
				.noTruncate()
		}
		.background(changed ? Color.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 4))
		.accessibilityElement(children: .combine)
	}

	// MARK: - Section Header Helpers

	@ViewBuilder
	private func sectionHeader(for group: MedicationHistoryViewModel.Day, offersDailyTotals: Bool) -> some View {
		VStack(alignment: .leading, spacing: sectionHeaderSpacing) {
			if offersDailyTotals { showDailyTotalsButton }

			let headerLayout = dynamicTypeSize.isAccessibilitySize
				? AnyLayout(VStackLayout(alignment: .leading, spacing: sectionHeaderSpacing))
				: AnyLayout(HStackLayout())
			headerLayout {
				Text(formatDateWithDayOfWeek(group.day))
					.font(.customFont(fontFamily, style: .headline))
					.accessibilityAddTraits(.isHeader)
				Spacer()
				if let totalText = selectedMedicationTotal(for: group) {
					Text(totalText)
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
						.noTruncate()
				}
			}
			if feedback?.target == .day(group.day), let message = feedback?.message {
				feedbackLabel(message, icon: .arrowDownCircle)
			}
			if let rel = dayRelativeLabel(for: group.day) {
				Text(rel)
					.font(.customFont(fontFamily, style: .footnote))
					.foregroundStyle(.secondary)
			}
		}
	}

	private func formatDateWithDayOfWeek(_ date: Date) -> String {
		let dayFormatter = DateFormatter()
		dayFormatter.dateFormat = "EEE" // Mon, Tue, Wed, etc.
		let dayOfWeek = dayFormatter.string(from: date)

		let dateString = date.formatted(date: .abbreviated, time: .omitted)
		return String(localized: "\(dayOfWeek), \(dateString)")
	}

	private func selectedMedicationTotal(for group: MedicationHistoryViewModel.Day) -> String? {
		guard let selected = viewModel.selectedMedication else { return nil }
		if let total = group.medicationTotals.first, total.hasConversion || demoMode.isEnabled {
			return formattedSubtotal(total)
		}
		guard let unit = selected.prescribedUnit ?? group.entries.lazy.compactMap({ $0.dose?.unit }).first,
			let amount = group.medicationTotals.first?.amounts[unit] else { return nil }
		return demoMode.displayUnit(unit).localizedCompactAmount(for: amount)
	}

	private func dayRelativeLabel(for date: Date) -> String? {
		let cal = Calendar.current
		let currentTime = Date.now
		if cal.isDate(date, inSameDayAs: currentTime) { return String(localized: "Today") }
		if let yesterday = cal.date(byAdding: .day, value: -1, to: currentTime), cal.isDate(date, inSameDayAs: yesterday) { return String(localized: "Yesterday") }

		// Use our centralized relative formatting for other dates
		let daysDiff = cal.dateComponents([.day], from: date, to: currentTime).day ?? 0
		if daysDiff > 1 && daysDiff <= 7 {
			return date.relativeFormattedAsPast.capitalized
		}
		return nil
	}

	private func relativeShortIfToday(_ date: Date) -> String? {
		let cal = Calendar.current
		let currentTime = Date.now
		let elapsed = currentTime.timeIntervalSince(date)
		guard cal.isDate(date, inSameDayAs: currentTime), elapsed >= 0 else { return nil }
		let diff = Int(elapsed)
		if diff <= 60 { return String(localized: "Logged just now") }
		let mins = diff / 60
		if mins < 60 { return String(localized: "\(mins)m ago") }
		let hrs = mins / 60
		return String(localized: "\(hrs)h ago")
	}

	private func reflectionHighlights(for reflection: DoseReflection?) -> [String] {
		guard !demoMode.isEnabled, let reflection else {
			return []
		}

		var highlights: [String] = []

		if let reason = reflection.reason {
			highlights.append(reason)
		}

		if let effectiveness = reflection.effectiveness {
			highlights.append(String(localized: "Effect \(effectiveness)/5"))
		}

		if let before = reflection.symptomSeverityBefore, let after = reflection.symptomSeverityAfter {
			highlights.append(String(localized: "Before \(before)/5 to \(after)/5"))
		}

		if let sideEffect = reflection.sideEffects.first {
			highlights.append(sideEffect)
		}

		return Array(highlights.prefix(3))
	}

	private func historyAccessibilityLabel(for event: ANEventConcept, medication: ANMedicationConcept?, doseText: String?, hasNote: Bool) -> String {
		let medicationText = medication?.demoDisplayName ?? String(localized: "Medication")
		let amountText = doseText ?? String(localized: "dose amount not recorded")
		let timeText = event.date.formatted(date: .abbreviated, time: .shortened)
		let noteText = hasNote ? String(localized: "Has note") : String(localized: "No note")
		return String(localized: "\(medicationText), \(amountText), logged \(timeText). \(noteText).")
	}

	private func requestReflection(for event: ANEventConcept) {
		guard reflectionPreferences.isEnabled(for: event.medication?.id) else { return }
		if demoMode.isEnabled {
			pendingReflection = event
			showDemoModeDisableConfirmation = true
		} else {
			editorPresentation = HistoryEditorPresentation(event: event, intent: .reflect)
		}
	}

	private func openPendingReflection() {
		guard let event = pendingReflection else { return }
		pendingReflection = nil
		if let current = viewModel.events.first(where: { $0.id == event.id }) {
			requestReflection(for: current)
		}
	}

	@ViewBuilder
	private func selectionPromptView() -> some View {
		Spacer()
		Text("Select a medication to see history.")
			.font(.customFont(fontFamily, style: .body))
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, alignment: .center)
		Spacer()
	}

	// MARK: - Private Methods

	private func applyHistoryNavigation() {
		guard navigationManager.selectedTab == 1 else { return }
		viewModel.setTabActive(true)
		guard lastHistoryRequestID != navigationManager.historyRequestID else { return }
		lastHistoryRequestID = navigationManager.historyRequestID
		let targetDate = navigationManager.historyTargetDate
		let targetRange = navigationManager.historyTargetRange
		if let id = navigationManager.historyTargetMedicationID, let uuid = UUID(uuidString: id) {
			guard DataStore.shared.medications.contains(where: { $0.id == uuid }) else {
				navigationManager.clearHistoryNavigation()
				navigationManager.showWidgetUnavailable = true
				return
			}
			viewModel.selectedMedicationID = uuid.uuidString
		} else { viewModel.ensureValidSelection() }
		let filter = targetRange.map(HistoryDateFilter.custom) ?? .allTime
		if viewModel.dateFilter != filter { viewModel.dateFilter = filter }
		feedback = nil
		scrollRequest = nil
		if let date = targetDate ?? targetRange?.end, let day = viewModel.jumpTarget(for: date).landedDay {
			scrollRequest = ScrollRequest(target: .day(day))
		}
		if targetDate != nil || targetRange != nil || navigationManager.historyTargetMedicationID != nil {
			navigationManager.clearHistoryNavigation()
		}
	}

	private func feedbackLabel(_ message: String, icon: SFSymbol = .checkmarkCircle) -> some View {
		Label {
			Text(verbatim: message)
				.noTruncate()
		} icon: {
			Image(systemSymbol: icon)
				.accessibilityHidden(true)
		}
		.font(.customFont(fontFamily, style: .footnote, weight: .semibold))
		.foregroundStyle(.primary)
	}

	private func presentFeedback(_ newFeedback: Feedback) {
		feedback = newFeedback
		scrollRequest = newFeedback.target.map { ScrollRequest(target: $0) }
	}

	private func completeHistoryJump() {
		guard let date = pendingJumpDate else { return }
		pendingJumpDate = nil
		let jump = viewModel.jumpTarget(for: date)
		let requested = jump.requestedDay.formatted(date: .abbreviated, time: .omitted)
		guard let day = jump.landedDay else {
			presentFeedback(Feedback(message: String(localized: "No entries on \(requested) in this view.")))
			return
		}
		let landed = day.formatted(date: .abbreviated, time: .omitted)
		let message = day == jump.requestedDay
			? String(localized: "Showing \(landed).")
			: String(localized: "No entries on \(requested) in this view. Showing \(landed).")
		presentFeedback(Feedback(target: .day(day), message: message))
	}

	private func mutationFeedback(for mutation: HistoryEntryMutation, eventID: UUID, previousGroups: [MedicationHistoryViewModel.Day]) -> Feedback {
		var result = Feedback()
		if showDailyTotals, viewModel.isShowingAllMedications {
			result.changedSubtotals = viewModel.changedSubtotals(since: previousGroups, for: eventID)
		}
		switch mutation {
		case .edit:
			switch viewModel.savedEntryLocation(id: eventID) {
			case let .visible(id):
				result.target = .entry(id)
			case let .outsideFilters(date):
				let savedDate = date.formatted(date: .abbreviated, time: .omitted)
				result.message = String(localized: "Entry saved for \(savedDate), outside the current filters.")
			case .unavailable:
				result.message = String(localized: "Entry saved. It’s no longer available in History.")
			}
		case .delete:
			break
		}
		return result
	}

	private func presentEditorFeedback() {
		guard let pendingEditorFeedback else { return }
		self.pendingEditorFeedback = nil
		presentFeedback(pendingEditorFeedback)
	}

	private var floatingQuickLogMedication: ANMedicationConcept? {
		let useLastLogged = viewModel.isShowingAllMedications
		return LogDosePickerModel.quickLogMedication(selectedID: viewModel.selectedMedication?.id,
			useLastLogged: useLastLogged,
			lastLoggedID: useLastLogged ? DataStore.shared.lastLoggedMedication?.id : nil,
			from: viewModel.logDosePickerMedications)
	}

	private var primaryLogDoseButton: some View {
		let medication = floatingQuickLogMedication.flatMap { QuickLogHintPolicy.canQuickLog($0) ? $0 : nil }
		return FloatingLogDoseButton(quickLogMedication: medication, scrollState: floatingLogDoseScroll, onChoose: {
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

	private var historyMedicationMenu: some View {
		Menu {
			Picker("Medication", selection: $viewModel.selectedMedicationID) {
				Text("All medications")
					.font(.customFont(fontFamily, style: .body))
					.tag(Optional("all"))
				ForEach(viewModel.medications, id: \.id) { medication in
					Text(medication.demoDisplayName)
						.demoNameRedacted()
						.font(.customFont(fontFamily, style: .body))
						.tag(Optional(medication.id.uuidString))
				}
			}
		} label: {
			Label("Filter Medications", systemSymbol: .line3HorizontalDecrease)
		}
		.popoverTip(AppTips.isConfigured ? HistoryFilterTip() : nil)
		.accessibilityLabel("History medication filter")
		.accessibilityValue(historyScopeTitle)
	}

	private var historyScopeTitle: String {
		viewModel.isShowingAllMedications ? String(localized: "All medications") : (viewModel.selectedMedication?.demoDisplayName ?? String(localized: "All medications"))
	}

	private var historyRangeSelection: Binding<Int> {
		Binding(get: {
			switch viewModel.dateFilter {
			case .allTime: 0
			case let .period(period): period.rawValue
			case .custom: Int.min
			}
		}, set: { value in
			feedback = nil
			if value == 0 { viewModel.clearDateFilter() }
			else if let period = TrendsPeriod(rawValue: value) { viewModel.dateFilter = .period(period) }
		})
	}

	private var historyRangeMenu: some View {
		Menu {
			Picker("Time Range", selection: historyRangeSelection) {
				Text("All Time").tag(0)
				if viewModel.dateFilter == .period(.sevenDays) { Text(TrendsPeriod.sevenDays.displayName).tag(7) }
				ForEach(TrendsPeriod.menuPeriods, id: \.rawValue) { period in
					Text(period.displayName).tag(period.rawValue)
				}
				if case .custom = viewModel.dateFilter { Text("Custom Range").tag(Int.min) }
			}
			Button("Custom Range") { showCustomRange = true }
			Divider()
			Button("Jump to Date") { showDatePicker = true }
				.disabled(!viewModel.events.contains { $0.eventType == .doseTaken })
			Divider()
			Toggle("Show daily totals", isOn: $showDailyTotals)
		} label: {
			Label(viewModel.dateFilterTitle, systemSymbol: .calendar)
		}
		.font(.customFont(fontFamily, style: .body))
		.accessibilityLabel("Time Range")
		.accessibilityValue(viewModel.dateFilterTitle)
	}

	@ViewBuilder
	private var historyHeader: some View {
		let message = feedback.flatMap { $0.target == nil ? $0.message : nil }
		if demoMode.isEnabled || message != nil {
			VStack(alignment: .leading, spacing: entrySpacing) {
				if demoMode.isEnabled {
					DemoModeBanner(onDisableRequest: {
						pendingReflection = nil
						showDemoModeDisableConfirmation = true
					})
				}

				if let message {
					feedbackLabel(message, icon: .infoCircle)
						.padding(.vertical, entrySpacing)
				}
			}
			.padding(.horizontal)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(.regularMaterial, ignoresSafeAreaEdges: [])
		}
	}

	private var filteredHistoryEmptyView: some View {
		VStack(spacing: emptySectionSpacing) {
			Text("No dose history in this date range.")
				.font(.customFont(fontFamily, style: .body))
			Text("Date filter: \(viewModel.dateFilterTitle)")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(.secondary)
			Button {
				feedback = nil
				viewModel.clearDateFilter()
			} label: {
				Text("Clear date filter")
					.font(.customFont(fontFamily, style: .body))
					.frame(minHeight: 44)
			}
			.accessibilityHint("Show all dates for the current medication selection")
		}
		.multilineTextAlignment(.center)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.padding()
	}

	@ViewBuilder
	private var historyContent: some View {
		let groups = viewModel.groupedHistory
		if !groups.isEmpty {
			historyListView(groups)
		} else {
			VStack(alignment: .leading, spacing: 0) {
				if viewModel.dateFilter != .allTime {
					filteredHistoryEmptyView
				} else if viewModel.isShowingAllMedications {
					Spacer()
					VStack(spacing: emptySectionSpacing) {
						Text("No dose history found.")
							.font(.customFont(fontFamily, style: .body))
						Text(viewModel.medications.isEmpty ? String(localized: "Add a medication in the Medication tab to start recording doses.") : String(localized: "Use Log Dose to choose a medication and record a dose you have taken."))
							.font(.customFont(fontFamily, style: .subheadline))
							.multilineTextAlignment(.center)
					}
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity)
					Spacer()
				} else if let selected = viewModel.selectedMedication {
					emptyHistoryView(for: selected)
				} else {
					selectionPromptView()
				}
			}
		}
	}

	// MARK: - Body

	var body: some View {
		ZStack {
			NavigationStack {
				ZStack(alignment: .bottomTrailing) {
					historyContent
					.safeAreaInset(edge: .top, spacing: 0) { historyHeader }
					.safeAreaInset(edge: .bottom, spacing: 0) {
						if !viewModel.logDosePickerMedications.isEmpty {
							Color.clear.frame(height: floatingButtonClearance)
						}
					}

					if !viewModel.logDosePickerMedications.isEmpty {
						primaryLogDoseButton
					}

				}
				.customNavigationTitle("History", displayMode: .large)
			.navigationDestination(isPresented: $showSupportPage) { SupportView() }
				.navigationSubtitle(Text(verbatim: "\(historyScopeTitle) · \(viewModel.dateFilterTitle)").font(.customFont(fontFamily, style: .subheadline)))
				.toolbar {
					ToolbarItemGroup(placement: .topBarTrailing) {
						historyMedicationMenu
						historyRangeMenu
						if !demoMode.isEnabled && viewModel.hasDoseDisplayOptions {
							DoseDisplayModeMenu(selection: $doseDisplayMode)
						}
					}
				}
				.tint(.accent)
				.confirmDemoModeDisable(isPresented: $showDemoModeDisableConfirmation,
					onCancel: { pendingReflection = nil }, onConfirm: openPendingReflection)
				.alert("Couldn’t Log Dose", isPresented: $quickLogError) { Button("OK", role: .cancel) {} } message: { Text("We couldn’t save this change. Please try again.") }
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

				.onAppear { applyHistoryNavigation() }
				.onDisappear {
					if navigationManager.selectedTab != 1 { viewModel.setTabActive(false) }
				}
				.onChange(of: navigationManager.selectedTab) { _, tab in
					if tab == 1 { applyHistoryNavigation() }
					else { viewModel.setTabActive(false) }
				}
				.onChange(of: navigationManager.historyRequestID) { _, _ in applyHistoryNavigation() }
				.onChange(of: viewModel.selectedMedicationID) { _, _ in feedback = nil }
				.onReceive(timer) { _ in viewModel.refreshForClockChange() }
				.task(id: feedback?.id) {
					guard let feedback else { return }
					if let message = feedback.message {
						AccessibilityNotification.Announcement(message).post()
					}
					try? await Task.sleep(for: .seconds(5))
					if !Task.isCancelled, self.feedback?.id == feedback.id { self.feedback = nil }
				}
				.sheet(isPresented: $showCustomRange) {
					MedicationDateRangeSheet(
						initialRange: viewModel.activeDateRange ?? TrendsPeriod.fourteenDays.range(calendar: .current, now: .now, includingToday: true),
						earliestEvent: viewModel.events.filter { $0.eventType == .doseTaken }.map(\.date).min(),
						includingToday: true
					) { range in
						feedback = nil
						viewModel.dateFilter = .custom(range)
					}
				}

				.sheet(isPresented: $showDatePicker, onDismiss: completeHistoryJump) {
					NavigationStack {
						ScrollView {
							DatePicker(
								"Select Date",
								selection: $selectedDate,
								displayedComponents: [.date]
							)
							.datePickerStyle(.graphical)
							.padding(.horizontal)

						}
						.customNavigationTitle("Jump to Date")
						.toolbar {
							ToolbarItem(placement: .cancellationAction) {
								Button {
									showDatePicker = false
								} label: {
									Image(systemSymbol: .xmark)
								}
								.accessibilityLabel("Cancel date selection")
							}

							ToolbarItem(placement: .confirmationAction) {
								Button {
									pendingJumpDate = selectedDate
									showDatePicker = false
								} label: {
									Image(systemSymbol: .checkmark)
								}
								.accessibilityLabel("Jump to selected date")
							}
						}
						.tint(.accent)
					}
					.dynamicDetent()
				}
				.sheet(isPresented: $showLogDosePicker, onDismiss: {
					pickerQuery = ""
					if let medication = pendingPickerMedication {
						pendingPickerMedication = nil
						logMedication = viewModel.logDosePickerMedications.first { $0.id == medication.id }
					}
				}) {
					LogDosePickerSheet(medications: viewModel.logDosePickerMedications, query: $pickerQuery,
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
				.sheet(item: $logMedication, onDismiss: {
					if logMedication == nil { doseLogSession.reset() }
				}) { med in
					LogDoseView(medication: med, source: "history_sheet", draft: doseLogSession.draft(for: med)) { dose, event, operationID, isBackdated in
						let saved = await quickLogCoordinator.logDose(med: med, dose: dose, event: event, source: "history_sheet", operationID: operationID, isBackdated: isBackdated)
						if saved { logMedication = nil }
						return saved
					}
				}
			}
			.onAppear {
				// Ensure we have a valid medication selected
				viewModel.ensureValidSelection()
			}


		}
		.sheet(item: $reviewingDose, onDismiss: {
			if let reviewEditID {
				if let event = viewModel.events.first(where: { $0.id == reviewEditID }) {
					editorPresentation = HistoryEditorPresentation(event: event, intent: .edit)
				}
				self.reviewEditID = nil
			}
		}) { event in
			let review: HistoryDoseWarningView.Review? = if let warning = viewModel.doseWarnings[event.id],
				let current = viewModel.events.first(where: { $0.id == event.id }) {
				makeWarningReview(warning, for: current)
			} else {
				nil
			}
			HistoryDoseWarningView(review: review, mode: doseDisplayMode) { id in
				reviewEditID = id
				reviewingDose = nil
			}
		}
		.sheet(item: $editorPresentation, onDismiss: presentEditorFeedback) { editor in
			HistoryEntryEditor(event: editor.event, mode: doseDisplayMode, intent: editor.intent, viewModel: viewModel, onDismiss: {
				editorPresentation = nil
			}, onMutation: { mutation, previousGroups in
				pendingEditorFeedback = mutationFeedback(for: mutation, eventID: editor.event.id, previousGroups: previousGroups)
				editorPresentation = nil
			})
		}
		.alert("Couldn’t Update History", isPresented: Binding(
			get: { viewModel.mutationError != nil && editorPresentation == nil },
			set: { if !$0 { viewModel.mutationError = nil } }
		)) {
			Button("OK", role: .cancel) { viewModel.mutationError = nil }
		} message: {
			Text(viewModel.mutationError ?? String(localized: "Review History before trying again."))
		}
	}
}


struct DoseDisplayModeMenu: View {
	@Binding var selection: DoseDisplayMode
	@Environment(\.fontFamily) private var fontFamily

	var body: some View {
		Menu {
			Picker("Dose units", selection: $selection) {
				ForEach(DoseDisplayMode.allCases, id: \.self) { mode in
					Text(mode.title).font(.customFont(fontFamily, style: .body)).tag(mode)
				}
			}
		} label: {
			Label("Dose units", systemSymbol: .ruler)
		}
		.accessibilityValue(selection.title)
	}
}

/// Edit state belongs to this presentation and starts from its exact saved event.
/// Separate parent state can otherwise be captured before the first sheet renders.
private struct HistoryEntryEditor: View {
	private struct ConversionEdit {
		let amount: Double?
		let mode: DoseDisplayMode
	}

	@AppStorage(UserDefaultsKeys.disabledMedicationReflectionIDs) private var reflectionPreferences = MedicationReflectionPreferences()
	@ObservedObject private var demoMode = DemoModeState.shared
	let event: ANEventConcept
	let intent: HistoryEditorIntent
	@ObservedObject var viewModel: MedicationHistoryViewModel
	let onDismiss: () -> Void
	let onMutation: (HistoryEntryMutation, [MedicationHistoryViewModel.Day]) -> Void

	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var editingEntryDate: Date
	@State private var editingEntryAmount: String
	@State private var editingEntryUnit: ANUnitConcept
	@State private var inputMode: DoseDisplayMode
	@State private var conversionEdit: ConversionEdit?
	@State private var recordedAmountEdit: String?
	@State private var reflectionDraft: DoseReflection
	@State private var sideEffectsText: String
	@State private var showDiscardEntryChanges = false
	@State private var showDemoModeDisableConfirmation = false

	@ScaledMetric private var rowSpacing: CGFloat = 12
	@ScaledMetric private var entrySpacing: CGFloat = 8
	@ScaledMetric private var sectionHeaderSpacing: CGFloat = 2

	init(event: ANEventConcept, mode: DoseDisplayMode, intent: HistoryEditorIntent, viewModel: MedicationHistoryViewModel, onDismiss: @escaping () -> Void,
		onMutation: @escaping (HistoryEntryMutation, [MedicationHistoryViewModel.Day]) -> Void) {
		self.event = event
		self.intent = intent
		self.viewModel = viewModel
		self.onDismiss = onDismiss
		self.onMutation = onMutation
		_editingEntryDate = State(initialValue: event.date)
		_inputMode = State(initialValue: mode)
		let displayAmount: Double? = if let dose = event.dose, let mapping = RecordedDoseGroup.usableMapping(for: event) {
			FriendlyDoseConversionService.amount(for: dose, mode: mode, using: mapping)
		} else { nil }
		_editingEntryAmount = State(initialValue: displayAmount.map { DoseAmountInput.text(for: $0) } ?? Self.amountText(for: event))
		_editingEntryUnit = State(initialValue: event.dose?.unit ?? .unit)
		let reflection = DoseReflectionCodec.reflection(from: event.note) ?? DoseReflection()
		_reflectionDraft = State(initialValue: reflection)
		_sideEffectsText = State(initialValue: reflection.sideEffects.joined(separator: ", "))
	}

	private static func amountText(for event: ANEventConcept) -> String {
		event.dose.map { DoseAmountInput.text(for: $0.amount) } ?? ""
	}

	private var mapping: ANFriendlyDoseConversion? { RecordedDoseGroup.usableMapping(for: event) }
	private var presentedAmountText: String {
		guard demoMode.isEnabled, mapping != nil else { return editingEntryAmount }
		if let recordedAmountEdit { return recordedAmountEdit }
		return convertedDraft.map { DoseAmountInput.text(for: $0.amount) } ?? ""
	}
	private var enteredAmount: Double? { DoseAmountInput.value(from: presentedAmountText) }
	private var convertedDraft: ANDoseConcept? {
		if let recordedAmountEdit {
			guard var original = event.dose, let amount = DoseAmountInput.value(from: recordedAmountEdit), amount > 0 else {
				return nil
			}
			original.amount = amount
			return original
		}
		guard let conversionEdit else { return event.dose }
		guard var original = event.dose, let amount = conversionEdit.amount, let mapping,
			let updated = FriendlyDoseConversionService.dose(amount, mode: conversionEdit.mode,
				using: mapping, storedUnit: original.unit) else { return nil }
		original.amount = updated.amount
		return original
	}
	private var amountHasChanged: Bool {
		if mapping != nil { return convertedDraft != event.dose }
		return editingEntryAmount != Self.amountText(for: event) &&
			(enteredAmount == nil || enteredAmount != event.dose?.amount)
	}
	private var unitHasChanged: Bool { editingEntryUnit != (event.dose?.unit ?? .unit) }
	private var dateHasChanged: Bool { editingEntryDate != event.date }
	private var originalReflection: DoseReflection {
		DoseReflectionCodec.reflection(from: event.note) ?? DoseReflection()
	}

	private var reflectionsEnabled: Bool {
		reflectionPreferences.isEnabled(for: event.medication?.id)
	}

	private var reflectionChange: DoseReflection? {
		guard reflectionsEnabled, !demoMode.isEnabled else { return nil }
		let original = originalReflection
		var draft = reflectionDraft
		if sideEffectsText != original.sideEffects.joined(separator: ", ") {
			draft.sideEffects = DoseReflection.parseSideEffects(sideEffectsText)
		}
		let sanitized = draft.sanitized()
		return sanitized == original ? nil : sanitized
	}

	private var entryHasChanges: Bool {
		reflectionChange != nil || (intent == .edit && (amountHasChanged || unitHasChanged || dateHasChanged))
	}

	private var canSave: Bool {
		guard entryHasChanges else { return false }
		if intent == .reflect || !(amountHasChanged || unitHasChanged) { return true }
		if mapping != nil { return convertedDraft != nil }
		return (enteredAmount ?? 0) > 0
	}

	private var entryAmountBinding: Binding<String> {
		let capturedDemoMode = demoMode.isEnabled
		let capturedInputMode = inputMode
		return Binding(get: { presentedAmountText }, set: { text in
			guard capturedDemoMode == demoMode.isEnabled, capturedInputMode == inputMode else { return }
			setAmountText(text)
		})
	}
	private var inputModeBinding: Binding<DoseDisplayMode> {
		Binding(get: { inputMode }, set: { mode in
			guard !demoMode.isEnabled, let mapping, let dose = convertedDraft,
				let amount = FriendlyDoseConversionService.amount(for: dose, mode: mode, using: mapping) else { return }
			inputMode = mode
			editingEntryAmount = DoseAmountInput.text(for: amount)
		})
	}
	private var unitTitle: String {
		guard !demoMode.isEnabled, let mapping else { return demoMode.displayUnit(editingEntryUnit).localizedDisplayName }
		if inputMode == .measured { return mapping.measuredUnit.symbol }
		return FriendlyDoseConversionService.friendlyName(for: mapping, amount: enteredAmount ?? 1)
	}
	private var stepText: String {
		guard !demoMode.isEnabled, let mapping else { return demoMode.displayUnit(editingEntryUnit).localizedCompactAmount(for: 0.5) }
		return FriendlyDoseConversionService.text(0.5, mode: inputMode, using: mapping)
	}

	private func setAmountText(_ text: String) {
		editingEntryAmount = text
		guard let mapping, let dose = event.dose else { return }
		if demoMode.isEnabled {
			recordedAmountEdit = text
			conversionEdit = nil
			if let draft = convertedDraft,
				let displayAmount = FriendlyDoseConversionService.amount(for: draft, mode: inputMode, using: mapping) {
				editingEntryAmount = DoseAmountInput.text(for: displayAmount)
			} else {
				editingEntryAmount = ""
			}
		} else {
			recordedAmountEdit = nil
			let amount = DoseAmountInput.value(from: text)
			let original = FriendlyDoseConversionService.amount(for: dose, mode: inputMode, using: mapping)
			conversionEdit = amount == original ? nil : ConversionEdit(amount: amount, mode: inputMode)
		}
	}

	private var mutationErrorPresented: Binding<Bool> {
		Binding(
			get: { viewModel.mutationError != nil },
			set: { if !$0 { viewModel.mutationError = nil } }
		)
	}

	private var editorTitle: LocalizedStringKey {
		if intent == .edit { return "Edit Entry" }
		return originalReflection.isEmpty ? "Reflect" : "Edit reflection"
	}

	private var saveTitle: LocalizedStringKey {
		intent == .reflect ? "Save reflection" : "Save changes"
	}

	private var medication: ANMedicationConcept? {
		event.medication.map { viewModel.currentMedication(for: $0) }
	}

	private var recordedAmount: String? {
		if demoMode.isEnabled {
			return event.dose.map { ANUnitConcept.unit.localizedCompactAmount(for: $0.amount) }
		}
		return viewModel.presentedDose(for: event, mode: inputMode)
	}

	private var recordedSummary: some View {
		Section("Dose Entry Details") {
			if let medication {
				Text(medication.demoDisplayName)
					.demoNameRedacted()
					.font(.customFont(fontFamily, style: .headline))
					.noTruncate()
			}
			LabeledContent("Time", value: event.date.formatted(date: .abbreviated, time: .shortened))
			if let amount = recordedAmount {
				LabeledContent("Dose Amount", value: amount)
			}
		}
	}

	private var reflectionSection: some View {
		Section("How It Went") {
			if demoMode.isEnabled {
				Text(demoMode.reflectionHiddenText)
					.foregroundStyle(.secondary)
				DemoModeBanner(onDisableRequest: { showDemoModeDisableConfirmation = true })
			} else {
				DoseReflectionFields(
					reason: textBinding(\.reason),
					symptomSeverityBefore: ratingBinding(\.symptomSeverityBefore),
					symptomSeverityAfter: ratingBinding(\.symptomSeverityAfter),
					effectiveness: ratingBinding(\.effectiveness),
					sideEffectsText: $sideEffectsText,
					tint: medication?.demoDisplayColor ?? .accent,
					minimumColumnWidth: 145
				)
				TextField("Add a note about this dose", text: textBinding(\.note), axis: .vertical)
					.lineLimit(2 ... 6)
			}
		}
	}

	private func textBinding(_ field: WritableKeyPath<DoseReflection, String?>) -> Binding<String> {
		Binding(get: { reflectionDraft[keyPath: field] ?? "" }, set: { reflectionDraft[keyPath: field] = $0 })
	}

	private func ratingBinding(_ field: WritableKeyPath<DoseReflection, Int?>) -> Binding<Int> {
		Binding(get: { reflectionDraft[keyPath: field] ?? 0 }, set: { reflectionDraft[keyPath: field] = $0 == 0 ? nil : $0 })
	}

	var body: some View {
		NavigationStack {
			Form {
				if let message = viewModel.mutationError {
					Section("Update Incomplete") {
						Text(message).font(.customFont(fontFamily, style: .body))
					}
				}
				if intent == .edit {
					Section(header: Text("Dose Entry Details").font(.customFont(fontFamily, style: .subheadline))) {
						HStack {
							Text("Medication")
							Spacer()
							if let eventMedication = event.medication {
								let medication = viewModel.currentMedication(for: eventMedication)
								Text(medication.demoDisplayName)
									.demoNameRedacted()
									.foregroundStyle(.secondary)
									.noTruncate()
							}
						}

						VStack(alignment: .leading, spacing: rowSpacing) {
							Text("Dose Amount")
								.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))

							if !demoMode.isEnabled, mapping != nil {
								Picker("Dose units", selection: inputModeBinding) {
									ForEach(DoseDisplayMode.allCases, id: \.self) { mode in
										Text(mode.title).font(.customFont(fontFamily, style: .body)).tag(mode)
									}
								}
								.pickerStyle(.segmented)
								.disabled(convertedDraft == nil)
							}

							HStack(spacing: rowSpacing) {
								Button(action: {
									if let amount = enteredAmount, amount > 0.5 {
										setAmountText(DoseAmountInput.text(for: amount - 0.5))
									}
								}) {
									Image(systemSymbol: .minusCircleFill)
										.font(.customFont(fontFamily, style: .title2))
										.foregroundStyle((enteredAmount ?? 0) > 0.5 ? (viewModel.selectedMedication?.demoDisplayColor ?? .accent) : Color.secondary.opacity(0.5))
										.frame(minWidth: 44, minHeight: 44)
								}
								.buttonStyle(.borderless)
								.accessibilityLabel("Decrease dose amount")
								.accessibilityHint("Decrease by \(stepText)")
								.disabled((enteredAmount ?? 0) <= 0.5)

								VStack(spacing: sectionHeaderSpacing) {
									TextField("Dose Amount", text: entryAmountBinding, prompt: Text("Not recorded"))
										.font(.customFont(fontFamily, style: .title2, weight: .semibold))
										.keyboardType(.decimalPad)
										.multilineTextAlignment(.center)

									Text(unitTitle)
										.font(.customFont(fontFamily, style: .caption))
										.foregroundStyle(.secondary)
										.textCase(.uppercase)
										.noTruncate()
								}
								.frame(minWidth: 80)

								Button(action: {
									setAmountText(DoseAmountInput.text(for: max(0, enteredAmount ?? 0) + 0.5))
								}) {
									Image(systemSymbol: .plusCircleFill)
										.font(.customFont(fontFamily, style: .title2))
										.foregroundStyle(viewModel.selectedMedication?.demoDisplayColor ?? .accent)
										.frame(minWidth: 44, minHeight: 44)
								}
								.buttonStyle(.borderless)
								.accessibilityLabel("Increase dose amount")
								.accessibilityHint("Increase by \(stepText)")
							}
							.frame(maxWidth: .infinity)

							if !demoMode.isEnabled, let mapping {
								Text(FriendlyDoseConversionService.equation(mapping))
									.font(.customFont(fontFamily, style: .caption))
									.foregroundStyle(.secondary)
								if let dose = convertedDraft,
									let equivalent = FriendlyDoseConversionService.text(for: dose,
										mode: inputMode == .friendly ? .measured : .friendly, using: mapping) {
									Text("Equivalent dose: \(equivalent)")
										.font(.customFont(fontFamily, style: .subheadline))
										.foregroundStyle(.secondary)
								} else {
									Text("Enter a positive dose amount.")
										.font(.customFont(fontFamily, style: .footnote))
										.foregroundStyle(.secondary)
								}
							} else if !demoMode.isEnabled {
								ScrollView(.horizontal, showsIndicators: false) {
									HStack(spacing: entrySpacing) {
										ForEach(ANUnitConcept.allCases, id: \.self) { unit in
											Button(action: {
												guard !demoMode.isEnabled else { return }
												withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
													editingEntryUnit = unit
												}
											}) {
												Text(unit.localizedDisplayName)
													.font(.customFont(fontFamily, style: .caption, weight: editingEntryUnit == unit ? .semibold : .regular))
													.padding(.horizontal, rowSpacing)
													.padding(.vertical, entrySpacing)
													.frame(minHeight: 44)
													.background(
														Capsule()
															.fill(editingEntryUnit == unit ? Color.accent.dynamicFilledButtonBackground : Color.secondary.opacity(0.1))
													)
													.foregroundStyle(editingEntryUnit == unit ? Color.accent.dynamicFilledButtonForeground : .primary)
											}
											.buttonStyle(.borderless)
											.accessibilityAddTraits(editingEntryUnit == unit ? [.isSelected] : [])
										}
									}
								}
							}
						}

						DatePicker(
							"Time",
							selection: $editingEntryDate,
							displayedComponents: [.date, .hourAndMinute]
						)
					}
				} else {
					recordedSummary
				}

				if reflectionsEnabled {
					reflectionSection
				}

				if intent == .edit {
					Section {
						Button(role: .destructive) {
							Task {
								let previousGroups = viewModel.groupedHistory
								if await viewModel.deleteEvent(event) {
									onMutation(.delete, previousGroups)
								}
							}
						} label: {
							Label("Delete Entry", systemSymbol: .trash)
								.frame(maxWidth: .infinity)
								.foregroundStyle(.red)
						}
						.disabled(viewModel.isMutating)
					}
				}
			}
			.font(.customFont(fontFamily, style: .body))
			.disabled(viewModel.isMutating)
			.customNavigationTitle(editorTitle)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button {
						if entryHasChanges {
							showDiscardEntryChanges = true
						} else {
							onDismiss()
						}
					} label: {
						Image(systemSymbol: .xmark)
					}
					.accessibilityLabel("Close entry editor")
					.disabled(viewModel.isMutating)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button {
						guard entryHasChanges else {
							onDismiss()
							return
						}
						let changesDose = intent == .edit
						let date = changesDose && dateHasChanged ? editingEntryDate : nil
						let amount = changesDose && amountHasChanged
							? (conversionEdit?.amount ?? (mapping == nil ? enteredAmount : convertedDraft?.amount)) : nil
						let unit = changesDose && unitHasChanged ? editingEntryUnit : nil
						let mode = changesDose ? conversionEdit?.mode : nil
						let reflection = reflectionChange
						Task {
							let previousGroups = viewModel.groupedHistory
							let saved = await viewModel.updateEvent(event, newDate: date, newAmount: amount, newUnit: unit, inputMode: mode, newReflection: reflection)
							if saved {
								onMutation(.edit, previousGroups)
							}
						}
					} label: {
						Text(saveTitle)
							.font(.customFont(fontFamily, style: .body, weight: .semibold))
					}
					.disabled(viewModel.isMutating || !canSave)
				}
			}
			.tint(.accent)
			.confirmationDialog("Discard entry changes?", isPresented: $showDiscardEntryChanges, titleVisibility: .visible) {
				Button("Discard Changes", role: .destructive) { onDismiss() }
				Button("Keep Editing", role: .cancel) {}
			}
		}
		.presentationDetents([.large])
		.confirmDemoModeDisable(isPresented: $showDemoModeDisableConfirmation)
		.alert("Couldn’t Update History", isPresented: mutationErrorPresented) {
			Button("OK", role: .cancel) { viewModel.mutationError = nil }
		} message: {
			Text(viewModel.mutationError ?? String(localized: "Review History before trying again."))
		}
		.interactiveDismissDisabled(viewModel.isMutating || entryHasChanges)
	}
}
