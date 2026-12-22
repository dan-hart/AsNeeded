#if os(iOS)
	import SFSafeSymbols
	import SwiftUI

	/// TestFlight concept only. All examples and interactions live in this view's
	/// state; the preview never reads or writes medications, logs, or notifications.
	struct ScheduledMedicationPreview: View {
		@Environment(\.fontFamily) private var fontFamily
		@State private var page: Page = .medications
		@State private var showingEditor = false
		@State private var sampleReminder = true
		@State private var useSchedule = true
		@State private var sampleOccurrence: SampleOccurrence = .upcoming

		private enum Page: String, CaseIterable, Identifiable {
			case medications, history, trends, settings

			var id: Self { self }

			var label: LocalizedStringKey {
				switch self {
				case .medications: "Medications"
				case .history: "History"
				case .trends: "Trends"
				case .settings: "Settings"
				}
			}
		}

		private enum SampleOccurrence {
			case upcoming, taken, skipped
		}

		var body: some View {
			VerticalOnlyScrollView {
				VStack(alignment: .leading, spacing: 16) {
					Text("Fictional data · Nothing is saved or scheduled")
						.font(.customFont(fontFamily, style: .footnote, weight: .semibold))
						.foregroundStyle(.secondary)

					Picker("Preview screen", selection: $page) {
						ForEach(Page.allCases) { page in
							Text(page.label).tag(page)
						}
					}
					.pickerStyle(.menu)
					.accessibilityIdentifier("scheduledPreviewScreenPicker")

					switch page {
					case .medications: medications
					case .history: history
					case .trends: trends
					case .settings: settings
					}
				}
				.padding(16)
			}
			.customNavigationTitle("Scheduled Medication Preview", displayMode: .inline)
			.sheet(isPresented: $showingEditor) { editor }
		}

		private var medications: some View {
			VStack(alignment: .leading, spacing: 16) {
				if useSchedule {
					panel("Today’s schedule") {
						entry("Sample tablets", detail: "10:00 planned · Logged at 10:18", icon: .checkmarkCircle)
						Divider()
						switch sampleOccurrence {
						case .upcoming:
							entry("Sample tablets", detail: "15:00 planned · 2 tablets", icon: .clock)
							Button("Log a sample dose") { sampleOccurrence = .taken }
								.accessibilityIdentifier("scheduledPreviewLogSample")
							Button("Skip this sample dose") { sampleOccurrence = .skipped }
						case .taken:
							entry("Sample dose logged", detail: "15:00 planned · 16:05 sample log", icon: .checkmarkCircle)
							Button("Undo sample action") { sampleOccurrence = .upcoming }
						case .skipped:
							entry("Sample dose skipped", detail: "15:00 planned · Marked skipped", icon: .forwardCircle)
							Button("Undo sample action") { sampleOccurrence = .upcoming }
						}
					}
				}
				panel("Your medications") {
					entry("Sample tablets", detail: useSchedule ? "Every day at 10:00 and 15:00" : "As needed", icon: .pills)
					Button("Edit sample schedule") { showingEditor = true }
						.accessibilityIdentifier("scheduledPreviewEditSchedule")
					Divider()
					entry("Sample liquid", detail: "As needed · Last logged yesterday", icon: .drop)
				}
			}
		}

		private var history: some View {
			VStack(alignment: .leading, spacing: 16) {
				panel("Today") {
					entry("Sample tablets", detail: "Taken · 10:00 planned · Logged at 10:18", icon: .checkmarkCircle)
					switch sampleOccurrence {
					case .upcoming:
						EmptyView()
					case .taken:
						Divider()
						entry("Sample tablets", detail: "Taken · 15:00 planned · Logged at 16:05", icon: .checkmarkCircle)
					case .skipped:
						Divider()
						entry("Sample tablets", detail: "Skipped · 15:00 planned · Marked skipped", icon: .forwardCircle)
					}
				}
				panel("Yesterday") {
					entry("Sample tablets", detail: "Missed · 15:00 planned · No dose logged", icon: .clock)
					Divider()
					entry("Sample tablets", detail: "Skipped · 10:00 planned · Marked skipped", icon: .forwardCircle)
					Divider()
					entry("Sample liquid", detail: "As needed · Logged at 08:42 · 5 mL", icon: .drop)
				}
			}
		}

		private var trends: some View {
			VStack(alignment: .leading, spacing: 16) {
				panel("Schedule recap") {
					label("Sample tablets · Previous 7 days", style: .subheadline)
						.foregroundStyle(.secondary)
					entry("10 taken", detail: "Includes doses logged after their scheduled time", icon: .checkmarkCircle)
					entry("2 skipped", detail: "Marked skipped", icon: .forwardCircle)
					entry("2 missed", detail: "No dose logged", icon: .clock)
				}
				panel("As-needed activity") {
					entry("Sample liquid", detail: "3 doses logged · Not part of the schedule recap", icon: .drop)
				}
			}
		}

		private var settings: some View {
			VStack(alignment: .leading, spacing: 16) {
				panel("Medication reminders") {
					Toggle(isOn: $sampleReminder) {
						label("Sample reminders")
					}
					.accessibilityIdentifier("scheduledPreviewReminder")
					label("Preview only. This does not create notifications or change your settings.", style: .footnote)
						.foregroundStyle(.secondary)
				}
				panel("Data & Privacy") {
					entry("Private by design", detail: "This preview does not use your records or write to storage.", icon: .lock)
				}
			}
		}

		private var editor: some View {
			NavigationStack {
				Form {
					Section {
						Picker(selection: $useSchedule) {
							Text("Scheduled").tag(true)
							Text("As needed").tag(false)
						} label: {
							label("How it’s taken")
						}
					} header: {
						label("Fictional example", style: .footnote)
					}
					if useSchedule {
						Section {
							entry("10:00", detail: "2 tablets", icon: .clock)
							entry("15:00", detail: "2 tablets", icon: .clock)
						} header: {
							label("Daily times and amounts", style: .footnote)
						} footer: {
							label("Check your medication label. Talk to a licensed clinician before changing your medication plan.", style: .footnote)
						}
						Toggle(isOn: $sampleReminder) {
							label("Sample reminders")
						}
					}
				}
				.customNavigationTitle("Edit sample schedule", displayMode: .inline)
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button("Done") { showingEditor = false }
					}
				}
			}
		}

		private func label(_ title: LocalizedStringKey, style: Font.TextStyle = .body, weight: Font.Weight? = nil) -> some View {
			Text(title)
				.font(.customFont(fontFamily, style: style, weight: weight))
				.noTruncate()
		}

		private func panel<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
			VStack(alignment: .leading, spacing: 12) {
				label(title, style: .title3, weight: .semibold)
					.accessibilityAddTraits(.isHeader)
				content()
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(16)
			.glassCard()
		}

		private func entry(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: SFSymbol) -> some View {
			HStack(alignment: .top, spacing: 12) {
				Image(systemSymbol: icon)
					.foregroundStyle(Color.accent)
					.frame(width: 24)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) {
					label(title, weight: .semibold)
					label(detail, style: .footnote)
						.foregroundStyle(.secondary)
				}
			}
			.accessibilityElement(children: .combine)
		}
	}
#endif
