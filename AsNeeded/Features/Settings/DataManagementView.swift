// DataManagementView.swift
// UI for data management operations (export, import, clear).

import DHLoggingKit
import SFSafeSymbols
import SwiftUI
import UniformTypeIdentifiers

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        return controller
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

struct DataManagementView: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	@State private var showDisableDemoConfirmation = false
    @StateObject private var viewModel = DataManagementViewModel()
    @State private var showSupportToast = false
    @State private var showSupportView = false
    @State private var redactMedicationNames = false
    @State private var redactNotes = false
    @Environment(\.fontFamily) private var fontFamily
    private let logger = DHLogger(category: "DataManagementView")

	private let sectionSpacing: CGFloat = 20
	private let contentSpacing: CGFloat = 16
	private let actionSpacing: CGFloat = 12
	private let statSpacing: CGFloat = 4
	private let toggleLabelSpacing: CGFloat = 2
	private let cardPadding: CGFloat = 16
	private let cardCornerRadius: CGFloat = 12
	private let borderWidth: CGFloat = 0.5
	private let actionIconSize: CGFloat = 24

    var body: some View {
        ZStack(alignment: .top) {
            VerticalOnlyScrollView {
                VStack(alignment: .leading, spacing: sectionSpacing) {
                    dataOverviewSection

                    Divider()

                    automaticBackupSection

                    Divider()

                    recoverySection

                    Divider()

                    dataActionsSection
                }
                .padding()
            }
            .sheet(isPresented: $viewModel.showingDataShareSheet, onDismiss: {
				if discardHiddenExport(viewModel.exportedDataURL) {
					viewModel.exportedDataURL = nil
					viewModel.shouldClearAfterExport = false
				}
			}) {
                if demoMode.isEnabled {
					demoExportPlaceholder
                } else if let url = viewModel.exportedDataURL {
                    ShareSheet(items: [url])
                        .onDisappear {
                            logger.info("Data share sheet dismissed")
                            // Stop accessing security scoped resource and clean up
                            url.stopAccessingSecurityScopedResource()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                // Clean up file after a small delay to ensure share completion
                                try? FileManager.default.removeItem(at: url)
                            }
                            viewModel.exportedDataURL = nil

							guard !demoMode.isEnabled else {
								viewModel.shouldClearAfterExport = false
								return
							}
                            // Handle post-export flow (e.g., clear data if requested)
                            viewModel.onShareSheetDismissed()

                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    showSupportToast = true
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                                    withAnimation(.easeInOut(duration: 0.3)) {
                                        showSupportToast = false
                                    }
                                }
                            }
                        }
                }
            }
			.confirmDemoModeDisable(isPresented: $showDisableDemoConfirmation)
			.onChange(of: demoMode.isEnabled) { _, enabled in
				if enabled { viewModel.shouldClearAfterExport = false }
			}
            .fileImporter(
                isPresented: $viewModel.showingDocumentPicker,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case let .success(urls):
                    guard let url = urls.first else { return }
                    Task {
                        await viewModel.importData(from: url)
                    }
                case let .failure(error):
                    viewModel.alertMessage = String(localized: "Import selection failed: \(error.localizedDescription)")
                    viewModel.showingAlert = true
                }
            }
            .sheet(isPresented: $viewModel.showingLogShareSheet, onDismiss: {
				if discardHiddenExport(viewModel.exportedLogsURL) { viewModel.exportedLogsURL = nil }
			}) {
                if demoMode.isEnabled {
					demoExportPlaceholder
                } else if let url = viewModel.exportedLogsURL {
                    ShareSheet(items: [url])
                        .onDisappear {
                            logger.info("Log share sheet dismissed")
                            // Stop accessing security scoped resource and clean up
                            url.stopAccessingSecurityScopedResource()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                // Clean up file after a small delay to ensure share completion
                                try? FileManager.default.removeItem(at: url)
                            }
                            viewModel.exportedLogsURL = nil
                            viewModel.alertMessage = String(localized: "Log file prepared. No medication names are included — only technical information.")
                            viewModel.showingAlert = true
                        }
                }
            }
            .sheet(isPresented: $viewModel.showingClinicianReportShareSheet, onDismiss: {
				if discardHiddenExport(viewModel.exportedClinicianReportURL) { viewModel.exportedClinicianReportURL = nil }
			}) {
                if demoMode.isEnabled {
					demoExportPlaceholder
                } else if let url = viewModel.exportedClinicianReportURL {
                    ShareSheet(items: [url])
                        .onDisappear {
                            url.stopAccessingSecurityScopedResource()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                                try? FileManager.default.removeItem(at: url)
                            }
                            viewModel.exportedClinicianReportURL = nil
                        }
                }
            }
            .sheet(isPresented: $viewModel.showingExportConfirmation) {
                NavigationStack {
                    Form {
                        Section {
                            Text("Choose what information to include in the export")
                                .font(.customFont(fontFamily, style: .subheadline))
                                .foregroundStyle(.secondary)
                        }

                        Section("Privacy Options") {
                            Toggle(isOn: $redactMedicationNames) {
                                VStack(alignment: .leading, spacing: toggleLabelSpacing) {
                                    Text("Redact Medication Names")
                                    Text("Replace medication names with [REDACTED]")
                                        .font(.customFont(fontFamily, style: .caption))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Toggle(isOn: $redactNotes) {
                                VStack(alignment: .leading, spacing: toggleLabelSpacing) {
                                    Text("Redact Notes")
                                    Text("Remove all notes from events")
                                        .font(.customFont(fontFamily, style: .caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Section("Backup Content") {
                            Toggle(isOn: $viewModel.includeSettings) {
                                VStack(alignment: .leading, spacing: toggleLabelSpacing) {
                                    Text("Include App Settings")
                                    Text("Include preferences (fonts, haptics, privacy settings)")
                                        .font(.customFont(fontFamily, style: .caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .customNavigationTitle("Export Options")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                viewModel.showingExportConfirmation = false
                                redactMedicationNames = false
                                redactNotes = false
                            } label: {
                                Text("Cancel")
                                    .font(.customFont(fontFamily, style: .body))
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
								guard canPresentExport() else { return }
                                Task {
                                    await viewModel.exportData(
                                        redactMedicationNames: redactMedicationNames,
                                        redactNotes: redactNotes
                                    )
                                    viewModel.showingExportConfirmation = false
                                    redactMedicationNames = false
                                    redactNotes = false
                                }
                            } label: {
                                Text("Export")
                                    .font(.customFont(fontFamily, style: .body))
                            }
                        }
                    }
                    .tint(.accent)
                }
                .dynamicDetent()
            }
            .confirmationDialog(
                "Export Before Clearing?",
                isPresented: $viewModel.showingPreClearExportDialog,
                titleVisibility: .visible
            ) {
                Button("Export & Continue") {
					guard canPresentExport() else { return }
                    viewModel.handlePreClearExportChoice(shouldExport: true)
                }
                Button("Clear Without Export", role: .destructive) {
                    viewModel.handlePreClearExportChoice(shouldExport: false)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Would you like to export your data before permanently deleting it? This ensures you have a backup if needed.")
            }
            .confirmationDialog(
                "Clear All Data",
                isPresented: $viewModel.showingClearUserDataConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear All Data", role: .destructive) {
                    Task {
                        await viewModel.clearUserData()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all medications and events. This cannot be undone.")
            }
            .confirmationDialog(
                "Reset App Preferences",
                isPresented: $viewModel.showingResetSettingsConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset Preferences", role: .destructive) {
                    Task {
                        await viewModel.resetAppSettings()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will restore all app preferences to their original defaults. This cannot be undone.")
            }
            .confirmationDialog(
                "Reset & Clear All Data",
                isPresented: $viewModel.showingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset & Clear All Data", role: .destructive) {
                    Task {
                        await viewModel.clearAllData()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all medications and events, and restore all app settings to their original defaults. This cannot be undone.")
            }
            .confirmationDialog(
                "Export App Logs",
                isPresented: $viewModel.showingLogExportConfirmation,
                titleVisibility: .visible
            ) {
                Button("Last Hour") {
                    Task {
                        await viewModel.exportLogs(timeInterval: 3600)
                    }
                }
                Button("Last 4 Hours") {
                    Task {
                        await viewModel.exportLogs(timeInterval: 14400)
                    }
                }
                Button("Last 24 Hours") {
                    Task {
                        await viewModel.exportLogs(timeInterval: 86400)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Export technical app logs for troubleshooting. No medication names are stored in logs - only technical information like app events, errors, and system data.")
            }
            .confirmationDialog(
                "Import Settings",
                isPresented: $viewModel.showingImportSettingsDialog,
                titleVisibility: .visible
            ) {
                Button("Keep My Settings") {
                    Task {
                        await viewModel.proceedWithImport(applySettings: false)
                    }
                }
                Button("Import Settings") {
                    Task {
                        await viewModel.proceedWithImport(applySettings: true)
                    }
                }
                Button("Cancel", role: .cancel) {
                    viewModel.pendingImportData = nil
                    viewModel.importContainsSettings = false
                }
            } message: {
                Text("This import contains app settings (fonts, haptics, preferences). Would you like to import these settings or keep your current settings?")
            }
            .alert("Data Management", isPresented: $viewModel.showingAlert) {
                Button("OK") {}
            } message: {
                if let message = viewModel.alertMessage {
                    Text(message)
                }
            }
            .alert("Automatic Backups Require Reconfiguration", isPresented: $viewModel.showingAutomaticBackupReconfigAlert) {
                Button("Later", role: .cancel) {}
                Button("Reconfigure Now") {
                    viewModel.navigateToAutomaticBackup()
                }
            } message: {
                Text("Automatic backups were enabled before importing, but need to be reconfigured because backup location settings are device-specific.\n\nWould you like to reconfigure automatic backups now?")
            }
            .navigationDestination(isPresented: $viewModel.shouldNavigateToAutomaticBackup) {
                AutomaticBackupView()
            }

            SupportToastView(
                message: String(localized: "Export file prepared"),
                supportMessage: "Support As Needed",
                isVisible: showSupportToast,
                onDismiss: {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showSupportToast = false
                    }
                },
                onSupportTapped: {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showSupportToast = false
                        showSupportView = true
                    }
                }
            )
        }
        .font(.customFont(fontFamily, style: .body))
        .sheet(isPresented: $showSupportView) {
            NavigationView {
                SupportView()
					.toolbar {
						ToolbarItem(placement: .topBarTrailing) {
							Button(role: .close) { showSupportView = false }
								.accessibilityLabel("Close support")
						}
					}
            }
        }
        .onAppear {
            viewModel.refreshAutomaticBackupStatus()
        }
    }

    private var dataOverviewSection: some View {
        VStack(alignment: .leading, spacing: actionSpacing) {
            Text("Data Overview")
                .font(.customFont(fontFamily, style: .headline))
                .fontWeight(.semibold)

            HStack {
                VStack(alignment: .leading, spacing: statSpacing) {
                    Text("Medications")
                        .font(.customFont(fontFamily, style: .subheadline))
                        .foregroundStyle(.secondary)
                    Text("\(viewModel.medicationCount)")
                        .font(.customFont(fontFamily, style: .title2))
                        .fontWeight(.semibold)
                }

                Spacer()

                VStack(alignment: .center, spacing: statSpacing) {
                    Text("Events")
                        .font(.customFont(fontFamily, style: .subheadline))
                        .foregroundStyle(.secondary)
                    Text("\(viewModel.eventCount)")
                        .font(.customFont(fontFamily, style: .title2))
                        .fontWeight(.semibold)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: statSpacing) {
                    Text("Logs (24h)")
                        .font(.customFont(fontFamily, style: .subheadline))
                        .foregroundStyle(.secondary)
                    Group {
                        if viewModel.isLoadingLogCount {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Text("\(viewModel.logCount)")
                        }
                    }
                    .font(.customFont(fontFamily, style: .title2))
                    .fontWeight(.semibold)
                }
            }
            .padding(cardPadding)
            .background(Color(.systemGray6))
            .cornerRadius(cardCornerRadius)
        }
    }

    private var automaticBackupSection: some View {
        NavigationLink(destination: AutomaticBackupView()) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Automatic Backup")
                        .font(.customFont(fontFamily, style: .body, weight: .medium))
                        .foregroundStyle(.primary)

                    if viewModel.isAutomaticBackupEnabled {
                        if let lastBackup = viewModel.lastAutomaticBackupDate {
                            Text("Active • Last: \(lastBackup, style: .relative) ago")
                                .font(.customFont(fontFamily, style: .caption))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Active")
                                .font(.customFont(fontFamily, style: .caption))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Not Configured")
                            .font(.customFont(fontFamily, style: .caption))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if viewModel.isAutomaticBackupEnabled {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                    }

                    Image(systemSymbol: .chevronRight)
                        .font(.customFont(fontFamily, style: .caption))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(cardPadding)
            .background(Color(.systemGray6))
            .cornerRadius(cardCornerRadius)
        }
    }

    private var recoverySection: some View {
        VStack(alignment: .leading, spacing: actionSpacing) {
            Text("Recovery & Trust")
                .font(.customFont(fontFamily, style: .headline))
                .fontWeight(.semibold)

            VStack(alignment: .leading, spacing: toggleLabelSpacing) {
                Text(viewModel.recoverySummaryText)
                    .font(.customFont(fontFamily, style: .caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task {
                        await viewModel.scanRecoverySources()
                    }
                } label: {
                    HStack(spacing: actionSpacing) {
                        if viewModel.isScanningRecovery {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemSymbol: .magnifyingglassCircleFill)
                                .font(.callout.weight(.medium))
                        }

                        Text(viewModel.isScanningRecovery ? String(localized: "Scanning Recovery Sources...") : String(localized: "Scan Recovery Sources"))
                            .font(.customFont(fontFamily, style: .body))
                            .fontWeight(.medium)
                    }
                    .foregroundStyle(.accent)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isScanningRecovery)
            }
            .padding(cardPadding)
            .background(Color(.systemGray6))
            .cornerRadius(cardCornerRadius)
        }
    }

	private func canPresentExport() -> Bool {
		guard demoMode.isEnabled else { return true }
		showDisableDemoConfirmation = true
		return false
	}

	private func discardHiddenExport(_ url: URL?) -> Bool {
		guard demoMode.isEnabled, let url else { return false }
		url.stopAccessingSecurityScopedResource()
		try? FileManager.default.removeItem(at: url)
		return true
	}

	private var demoExportPlaceholder: some View {
		VStack(spacing: actionSpacing) {
			Text("Export previews are hidden in Demo Mode.")
			DemoModeBanner()
		}
		.font(.customFont(fontFamily, style: .body))
		.padding(cardPadding)
	}

    private var dataActionsSection: some View {
        VStack(alignment: .leading, spacing: contentSpacing) {
            Text("Data Actions")
                .font(.customFont(fontFamily, style: .headline))
                .fontWeight(.semibold)

            VStack(spacing: actionSpacing) {
                dataActionButton(
                    title: String(localized: "Export Data"),
                    subtitle: String(localized: "Save all your data as a JSON file"),
                    systemImage: .squareAndArrowUp,
                    isLoading: viewModel.isExporting,
                    action: {
						guard canPresentExport() else { return }
                        viewModel.requestExport()
                    }
                )

                dataActionButton(
                    title: String(localized: "Import Data"),
                    subtitle: String(localized: "Replace current data with a JSON file"),
                    systemImage: .squareAndArrowDown,
                    isLoading: viewModel.isImporting,
                    action: {
                        viewModel.showingDocumentPicker = true
                    }
                )

                dataActionButton(
                    title: String(localized: "Export Clinician Report"),
                    subtitle: String(localized: "Create a shareable PDF summary of medications and recent logs"),
                    systemImage: .textDocument,
                    isLoading: viewModel.isExportingClinicianReport,
                    action: {
						guard canPresentExport() else { return }
                        Task {
                            await viewModel.exportClinicianReport()
                        }
                    }
                )

                dataActionButton(
                    title: String(localized: "Export App Logs"),
                    subtitle: String(localized: "Export technical logs (no medication names)"),
                    systemImage: .textDocument,
                    isLoading: viewModel.isExportingLogs,
                    action: {
						guard canPresentExport() else { return }
                        viewModel.requestLogExport()
                    }
                )

                dataActionButton(
                    title: String(localized: "Clear All Data"),
                    subtitle: String(localized: "Delete all medications and events"),
                    systemImage: .trash,
                    isLoading: viewModel.isClearingUserData,
                    isDestructive: true,
                    action: {
                        viewModel.confirmClearUserData()
                    }
                )

                dataActionButton(
                    title: String(localized: "Reset App Preferences"),
                    subtitle: String(localized: "Restore all app preferences to defaults"),
                    systemImage: .arrowCounterclockwise,
                    isLoading: viewModel.isResettingSettings,
                    isDestructive: true,
                    action: {
                        viewModel.confirmResetSettings()
                    }
                )
            }
        }
    }

    private func dataActionButton(
        title: String,
        subtitle: String,
        systemImage: SFSymbol,
        isLoading: Bool,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: actionSpacing) {
                Group {
                    if isLoading {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Image(systemSymbol: systemImage)
                            .font(.callout.weight(.medium))
                    }
                }
                .frame(width: actionIconSize, height: actionIconSize)
                .foregroundStyle(isDestructive ? .red : .accent)

                VStack(alignment: .leading, spacing: toggleLabelSpacing) {
                    Text(title)
                        .font(.customFont(fontFamily, style: .body))
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.customFont(fontFamily, style: .caption))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if !isLoading {
                    Image(systemSymbol: .chevronRight)
                        .font(.customFont(fontFamily, style: .caption))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(cardPadding)
            .background(Color(.systemBackground))
            .overlay(
                RoundedRectangle(cornerRadius: cardCornerRadius)
                    .stroke(Color(.systemGray4), lineWidth: borderWidth)
            )
            .cornerRadius(cardCornerRadius)
        }
        .disabled(isLoading || viewModel.isExporting || viewModel.isImporting || viewModel.isClearing || viewModel.isClearingUserData || viewModel.isResettingSettings || viewModel.isExportingLogs || viewModel.isExportingClinicianReport)
        .buttonStyle(.plain)
    }

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter
    }()
}

#if DEBUG
    #Preview {
        DataManagementView()
    }
#endif
