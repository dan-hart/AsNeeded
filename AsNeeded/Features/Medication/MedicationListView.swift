// MedicationListView.swift
// SwiftUI view displaying all medications and navigation to add/edit/detail screens.

import ANModelKit
import SFSafeSymbols
import SwiftUI

struct MedicationListView: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	@State private var showSupportPage = false
	@State private var supportBannerVisit = UUID()
	@State private var showDisableDemoConfirmation = false
	@StateObject private var doseLogSession = LogDoseView.Session()
	@StateObject private var navigationManager = NavigationManager.shared
    @Binding var navigationPath: NavigationPath
    @StateObject private var viewModel = MedicationListViewModel()
	@StateObject private var medicationEditSession = MedicationEditViewModel.Session()
	@Environment(\.scenePhase) private var scenePhase
    @Environment(\.fontFamily) private var fontFamily
	@State private var quickLogError = false
	@State private var floatingLogDoseScroll = FloatingLogDoseScrollState()
	@State private var showLogDosePicker = false
	@State private var pendingPickerMedication: ANMedicationConcept?
	@State private var logDoseSearchQuery = ""
    private let hapticsManager = HapticsManager.shared

    private let emptyStateSpacing: CGFloat = 32
    private let emptyStateSubSpacing: CGFloat = 8
    private let iconCornerRadius: CGFloat = 18
    private let listRowTopPadding: CGFloat = 5
    private let listRowLeadingPadding: CGFloat = 12
    private let listRowBottomPadding: CGFloat = 5
    private let listRowTrailingPadding: CGFloat = 12
	private let supportBannerSectionSpacing: CGFloat = 24
	@ScaledMetric private var floatingButtonClearance: CGFloat = 88

    var body: some View {
        mainContent
			.onAppear {
				// Reset on returning to the screen, not on row reuse or body updates.
				supportBannerVisit = UUID()
			}
			.alert("Couldn’t Log Dose", isPresented: $quickLogError) { Button("OK", role: .cancel) {} } message: { Text("We couldn’t save this change. Please try again.") }
			.customNavigationTitle("Medication", displayMode: .large)
			.navigationDestination(isPresented: $showSupportPage) { SupportView() }
			.safeAreaInset(edge: .bottom, spacing: 0) {
				if showsFloatingLogDose {
					Color.clear.frame(height: floatingButtonClearance)
				}
			}
			.overlay(alignment: .bottomTrailing) {
				if showsFloatingLogDose {
					primaryLogDoseButton
				}
			}
			.task(id: navigationManager.shouldShowAddMedication && !viewModel.isLoading) {
				guard navigationManager.shouldShowAddMedication, !viewModel.isLoading else { return }
				navigationManager.clearAddMedicationNavigation()
				viewModel.showAddSheet = true
			}
                .toolbar {
					if viewModel.items.count > 1 {
						ToolbarItem(placement: .topBarLeading) {
							Button(viewModel.editMode == .inactive ? String(localized: "Edit") : String(localized: "Done")) {
								viewModel.toggleEditMode()
							}
							.font(.customFont(fontFamily, style: .body))
							.accessibilityLabel(viewModel.editMode == .inactive ? String(localized: "Edit medication list") : String(localized: "Done editing"))
							.accessibilityHint(viewModel.editMode == .inactive ? String(localized: "Enter edit mode to reorder or delete medications") : String(localized: "Exit edit mode"))
						}
						ToolbarSpacer(.fixed, placement: .topBarLeading)
					}
					ToolbarItem(placement: .topBarLeading) {
						demoModeToolbarButton
					}
					if !viewModel.items.archived.isEmpty && viewModel.editMode == .inactive {
						ToolbarItem(placement: .topBarLeading) {
							Button(action: viewModel.toggleArchivedMedications) {
								Image(systemSymbol: viewModel.showArchivedMedications ? .archiveboxFill : .archivebox)
							}
							.accessibilityLabel(viewModel.showArchivedMedications ? String(localized: "Hide archived medications") : String(localized: "Show archived medications"))
							.accessibilityHint("Toggle visibility of archived medications in the list")
						}
					}
					if !viewModel.items.isEmpty {
						ToolbarItem(placement: .primaryAction) {
							Button {
								hapticsManager.mediumImpact()
								viewModel.showAddSheet = true
							} label: {
								Label("Add Medication", systemSymbol: .plus)
							}
						}
					}
				}
                .tint(.accent)
				.confirmDemoModeDisable(isPresented: $showDisableDemoConfirmation)
                .sheet(item: $viewModel.editMedication, onDismiss: {
					if viewModel.editMedication == nil { medicationEditSession.reset() }
				}) { med in
                    MedicationEditView(
                        medication: med,
						draft: medicationEditSession.draft(for: med, label: viewModel.label(for: med.id)),
                        onSave: { updated, label in
							let saved = await viewModel.update(updated, original: medicationEditSession.draft(for: med).originalMedication, label: label)
							if saved { viewModel.editMedication = nil }
							return saved
                        },
                        onCancel: { viewModel.editMedication = nil }
                    )
                }
                .sheet(isPresented: $viewModel.showAddSheet, onDismiss: {
					if !viewModel.showAddSheet { medicationEditSession.reset() }
				}) {
                    MedicationEditView(
                        medication: nil,
						draft: medicationEditSession.draft(for: nil, medications: viewModel.items),
                        onSave: { newMed, label in
							let saved = await viewModel.add(newMed, label: label)
							if saved { viewModel.showAddSheet = false }
							return saved
                        },
                        onCancel: { viewModel.showAddSheet = false }
                    )
                }
				.sheet(isPresented: $showLogDosePicker, onDismiss: {
					guard !showLogDosePicker else { return }
					logDoseSearchQuery = ""
					guard let selected = pendingPickerMedication else { return }
					pendingPickerMedication = nil
					// Revalidate after dismissal so deleted/archived items cannot open a stale dose form.
					viewModel.logMedication = loggableMedications.first { $0.id == selected.id }
				}) {
					LogDosePickerSheet(medications: loggableMedications, query: $logDoseSearchQuery, onSelect: { medication in
						pendingPickerMedication = medication
						showLogDosePicker = false
					}, onQuickLog: { medication in
						await viewModel.quickLog(medication: medication)
					}, onQuickLogSuccess: { _ in
						AppTips.didQuickLog()
						showLogDosePicker = false
					})
				}
                .sheet(item: $viewModel.logMedication, onDismiss: {
					if viewModel.logMedication == nil { doseLogSession.reset() }
				}) { med in
                    LogDoseView(medication: med, source: "list_sheet", draft: doseLogSession.draft(for: med)) { dose, event, operationID, isBackdated in
                        await viewModel.logDose(
                            med: med,
                            dose: dose,
                            event: event,
                            source: "list_sheet",
                            operationID: operationID, isBackdated: isBackdated
                        )
                    }
                }
                .alert("Delete Medication?", isPresented: Binding(get: { viewModel.pendingDelete != nil }, set: { if !$0 { viewModel.pendingDelete = nil } })) {
                    Button("Delete", role: .destructive) {
                        if let med = viewModel.pendingDelete {
                            hapticsManager.itemDeleted()
                            Task {
                                if await viewModel.delete(med) {
                                    viewModel.pendingDelete = nil
                                }
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) { viewModel.pendingDelete = nil }
                } message: {
                    Text("This deletes the medication, its dose history, and its reminders. This cannot be undone.")
                }
                .sheet(isPresented: $viewModel.showSupportView) {
                    NavigationView {
                        SupportView()
							.toolbar {
								ToolbarItem(placement: .topBarTrailing) {
									Button(role: .close) { viewModel.showSupportView = false }
										.accessibilityLabel("Close support")
								}
							}
                    }
                }
                .overlay(alignment: .top) {
                    // Quick Log Toast
                    if viewModel.showQuickLogToast {
                        QuickLogToastView(
                            medicationName: viewModel.quickLogMedicationName,
                            doseAmount: viewModel.quickLogDoseAmount,
                            doseUnit: viewModel.quickLogDoseUnit,
                            accentColor: viewModel.quickLogAccentColor,
                            isVisible: viewModel.showQuickLogToast,
                            feedback: viewModel.quickLogFeedback,
							isUndoing: viewModel.isUndoingQuickLog,
                            onDismiss: {
                                viewModel.dismissQuickLogToast()
                            },
                            onUndo: { eventID in
                                Task {
                                    if !(await viewModel.undoLastQuickLog(eventID: eventID)) { quickLogError = true }
                                }
                            }
                        )
                    }

                }
				.task(id: "chooser|\(navigationManager.shouldShowLogDoseChooser)|\(viewModel.logMedication?.id.uuidString ?? "")|\(viewModel.editMedication?.id.uuidString ?? "")|\(viewModel.showAddSheet)|\(viewModel.showSupportView)") {
					guard navigationManager.shouldShowLogDoseChooser, viewModel.logMedication == nil,
						viewModel.editMedication == nil, !viewModel.showAddSheet, !viewModel.showSupportView else { return }
					navigationManager.shouldShowLogDoseChooser = false
					openLogDosePicker()
				}
				.task(id: "\(navigationManager.pendingLogMedicationID ?? "")|\(viewModel.logMedication?.id.uuidString ?? "")|\(scenePhase)|\(showLogDosePicker)|\(viewModel.editMedication?.id.uuidString ?? "")|\(viewModel.showAddSheet)|\(viewModel.showSupportView)") {
					guard scenePhase == .active else { return }
					if let id = navigationManager.pendingLogMedicationID, viewModel.logMedication?.id.uuidString == id {
						navigationManager.clearLogDoseNavigation()
						return
					}
					guard let id = navigationManager.pendingLogMedicationID, viewModel.logMedication == nil, !showLogDosePicker, viewModel.editMedication == nil, !viewModel.showAddSheet, !viewModel.showSupportView else { return }
					do {
						let snapshot = try await DataStore.shared.prepareForAccess()
						guard !Task.isCancelled, navigationManager.pendingLogMedicationID == id else { return }
						let medication = LogDosePickerModel.medication(forDeepLink: id, from: snapshot.medications)
						let reminder = navigationManager.pendingScheduleReminder
						navigationManager.clearLogDoseNavigation()
						guard let medication else {
							navigationManager.showWidgetUnavailable = true
							return
						}
						navigationPath = NavigationPath()
						if let reminder {
							guard DailyScheduleOptIns(defaults: .standard).contains(medication),
								let plan = medication.dailySchedule, let slot = reminder.slot(in: medication),
								ScheduledDay(plan: plan, medicationID: medication.id, events: snapshot.events,
									day: .now).records(for: slot).isEmpty else {
								navigationPath.append(medication)
								return
							}
							doseLogSession.prepare(medication: medication, slot: slot)
						}
						viewModel.logMedication = medication
					} catch {
						// Retain the pending identity so a later foreground retry can recover.
					}
				}

    }

    // MARK: - Computed Properties

	private var demoModeToolbarButton: some View {
		Button {
			if demoMode.isEnabled {
				showDisableDemoConfirmation = true
			} else {
				demoMode.enable()
				hapticsManager.mediumImpact()
			}
		} label: {
			// The symbol describes the next action, not the current visibility.
			Image(systemSymbol: demoMode.isEnabled ? .eye : .eyeSlash)
		}
		.accessibilityLabel(
			demoMode.isEnabled ? String(localized: "Demo Mode is on. Turn off Demo Mode") : String(localized: "Demo Mode")
		)
		.accessibilityHint(
			demoMode.isEnabled
				? String(localized: "Asks for confirmation before showing private details")
				: String(localized: "Temporarily hide medication names and notes, show generic units, and simplify dose warnings. Turns off when the app relaunches.")
		)
		.accessibilityIdentifier("medication-demo-mode-toggle")
	}

	private var loggableMedications: [ANMedicationConcept] {
		LogDosePickerModel.medications(from: viewModel.sortedMedications)
	}

	private var showsFloatingLogDose: Bool {
		!viewModel.isLoading && viewModel.editMode == .inactive && !loggableMedications.isEmpty
	}

	private var primaryLogDoseButton: some View {
		FloatingLogDoseButton(scrollState: floatingLogDoseScroll, onChoose: openLogDosePicker)
	}

	private func openLogDosePicker() {
		pendingPickerMedication = nil
		logDoseSearchQuery = ""
		showLogDosePicker = true
	}

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if viewModel.items.isEmpty {
                if viewModel.isLoading {
                    loadingStateView
                } else {
                    emptyStateView
                }
            } else {
                medicationListContent
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
		ScrollView {
			VStack(spacing: emptyStateSpacing) {
				if demoMode.isEnabled { DemoModeBanner() }
				Image("AppIconDisplay")
					.resizable()
					.frame(width: 80, height: 80)
					.clipShape(RoundedRectangle(cornerRadius: iconCornerRadius))
					.accessibilityHidden(true)
				VStack(spacing: emptyStateSubSpacing) {
					Text("No medications yet")
						.font(.customFont(fontFamily, style: .title2, weight: .semibold))
					Text("Only a name is required. You can add dose details later.")
						.font(.customFont(fontFamily, style: .body))
						.foregroundStyle(.secondary)
				}
				Button {
					hapticsManager.mediumImpact()
					viewModel.showAddSheet = true
				} label: {
					Label("Add Medication", systemSymbol: .plusCircleFill)
						.font(.customFont(fontFamily, style: .headline, weight: .semibold))
						.filledButtonForeground(against: .accent)
						.padding()
						.background(Color.accent.dynamicFilledButtonBackground, in: RoundedRectangle(cornerRadius: 16))
				}
				.buttonStyle(.plain)
			}
			.multilineTextAlignment(.center)
			.padding()
			.frame(maxWidth: .infinity)
		}
		.defaultScrollAnchor(.center, for: .alignment)
	}

    @ViewBuilder
    private var medicationListContent: some View {
        VStack(spacing: 0) {
            List {
				if demoMode.isEnabled {
					DemoModeBanner()
						.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
						.listRowBackground(Color.clear)
						.listRowSeparator(.hidden)
				}
                ForEach(viewModel.sortedMedications, id: \.id) { med in
					TimelineView(.everyMinute) { _ in
                        MedicationRowComponent(
                            medication: med,
                            statusSummary: viewModel.statusSummary(for: med),
                            onLogTapped: {
                                viewModel.logMedication = med
                            },
							onOpen: { navigationPath.append(med) },
							onQuickLog: viewModel.quickLogAction(forCard: med) { saved in
								if saved { AppTips.didQuickLog() } else { quickLogError = true }
							},
                            onAppearanceChanged: { newColorHex, newSymbol in
                                Task {
                                    var updatedMed = med
                                    updatedMed.displayColorHex = newColorHex
                                    updatedMed.symbolInfo = ANMedicationConcept.createSymbolInfo(from: newSymbol)
                                    _ = await viewModel.update(updatedMed, original: med)
                                }
                            }
                        )
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if viewModel.editMode == .inactive {
                            navigationPath.append(med)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: viewModel.editMode == .inactive) {
                        if viewModel.editMode == .inactive {
                            Button {
                                hapticsManager.lightImpact()
                                viewModel.editMedication = med
                            } label: {
                                Label("Edit", systemSymbol: .pencil)
                            }
                            .tint(.accent)
                            .accessibilityLabel("Edit \(med.demoDisplayName)")
                            .accessibilityHint("Opens edit form for this medication")

                            Button(role: .destructive) {
                                hapticsManager.mediumImpact()
                                viewModel.pendingDelete = med
                            } label: {
                                Label("Delete", systemSymbol: .trash)
                            }
                            .tint(.red)
                            .accessibilityLabel("Delete \(med.demoDisplayName)")
                            .accessibilityHint("Removes this medication permanently")
                        }
                    }
                    .listRowInsets(EdgeInsets(top: listRowTopPadding, leading: listRowLeadingPadding, bottom: listRowBottomPadding, trailing: listRowTrailingPadding))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onMove(perform: viewModel.moveMedications)
                .onDelete(perform: viewModel.deleteMedications)

				if viewModel.editMode == .inactive {
					SupportSuggestionView(topSpacing: supportBannerSectionSpacing, onSupportTapped: { showSupportPage = true })
						.id(supportBannerVisit)
						.listRowInsets(EdgeInsets())
						.listRowBackground(Color.clear)
						.listRowSeparator(.hidden)
						.environment(\.defaultMinListRowHeight, 0)
				}
            }
            .collapsesFloatingLogDose(floatingLogDoseScroll)
            .listStyle(.plain)
            .environment(\.editMode, $viewModel.editMode)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))

        }
    }

	private var loadingStateView: some View {
		MedicationLoadingRows()
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(Text("Loading"))
	}
}

#Preview {
    NavigationStack {
        MedicationListView(navigationPath: .constant(NavigationPath()))
    }
}

#Preview("Empty List") {
    NavigationStack {
        MedicationListView(navigationPath: .constant(NavigationPath()))
    }
}

#Preview("Medication Row Samples") {
    List {
        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Lisinopril",
            nickname: "Blood Pressure",
            quantity: 28.5,
            lastRefillDate: Calendar.current.date(byAdding: .day, value: -15, to: Date()),
            nextRefillDate: Calendar.current.date(byAdding: .day, value: 5, to: Date()),
            prescribedUnit: .tablet,
            prescribedDoseAmount: 10.0
        ))

        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Metformin",
            quantity: 90.0,
            lastRefillDate: Calendar.current.date(byAdding: .day, value: -1, to: Date()), // Yesterday
            nextRefillDate: Calendar.current.date(byAdding: .day, value: 30, to: Date()), // In 1 month
            prescribedUnit: .tablet
        ))

        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Very Long Medication Name That Could Wrap",
            quantity: 250.0,
            prescribedUnit: .milligram
        ))

        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Albuterol",
            nickname: "Rescue Inhaler",
            quantity: 150.0,
            lastRefillDate: Calendar.current.date(byAdding: .day, value: -7, to: Date()), // 1 week ago
            nextRefillDate: Calendar.current.date(byAdding: .day, value: -2, to: Date()), // Overdue
            prescribedUnit: .puff
        ))

        MedicationRowComponent(medication: ANMedicationConcept(
            clinicalName: "Vitamin D3",
            quantity: 75.0,
            nextRefillDate: Calendar.current.date(byAdding: .day, value: 1, to: Date()), // Tomorrow
            prescribedUnit: .tablet
        ))
    }
    .listStyle(.insetGrouped)
}
