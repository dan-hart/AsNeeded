// MedicationListViewModel.swift
// View model for listing, adding, and deleting medications via DataStore.

import ANModelKit
import DHLoggingKit
import Foundation
import SwiftUI

@MainActor
final class MedicationListViewModel: ObservableObject {
    // MARK: - Properties
    private let dataStore: DataStore
	private let undoPersistence: (UUID) async throws -> Void
	private let now: () -> Date
	private let confirmationSleep: (Duration) async throws -> Void
	private let onQuickLogSaved: () -> Void
	@Published private var undoingEventIDs: Set<UUID> = []
	private var nextConfirmationSequence = 0
	private var latestPresentedSequence = 0
	private var committedChangesTask: Task<Void, Never>?
	private(set) var confirmationDismissTask: Task<Void, Never>?
    private let logger = DHLogger.ui
    private let hapticsManager = HapticsManager.shared
    private let safetyProfileStore = MedicationSafetyProfileStore.shared
    private let guidanceService = MedicationDoseGuidanceService()
    private let feedbackService = QuickLogFeedbackService()
    private let statusSummaryService = MedicationStatusSummaryService()

    @AppStorage(UserDefaultsKeys.medicationOrder) private var medicationOrder: [String] = []

    // MARK: - Published Properties
    @Published var showArchivedMedications: Bool = false
    @Published var editMode: EditMode = .inactive
    @Published var showAddSheet = false
    @Published var editMedication: ANMedicationConcept?
    @Published var logMedication: ANMedicationConcept?
    @Published var pendingDelete: ANMedicationConcept?
    @Published var showSupportToast = false
    @Published var showSupportView = false
    @Published var showQuickLogToast = false
    @Published var quickLogMedicationName = ""
    @Published var quickLogDoseAmount: Double = 0
    @Published var quickLogDoseUnit: ANUnitConcept = .unit
    @Published var quickLogAccentColor: Color = .accent
    @Published var quickLogFeedback: QuickLogFeedbackService.Feedback?
    @Published var isLoading = true

    // MARK: - Computed Properties
    var items: [ANMedicationConcept] { dataStore.medications }

	var isUndoingQuickLog: Bool {
		quickLogFeedback?.undoEventID.map(undoingEventIDs.contains) ?? false
	}

    var displayedMedications: [ANMedicationConcept] {
        showArchivedMedications ? items : items.active
    }

    var sortedMedications: [ANMedicationConcept] {
        let items = displayedMedications
        if medicationOrder.isEmpty {
            return items
        }

        var itemsById = Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, $0) })

        var sorted: [ANMedicationConcept] = []
        sorted.reserveCapacity(items.count)

        for id in medicationOrder {
            if let med = itemsById.removeValue(forKey: id) {
                sorted.append(med)
            }
        }

        for item in items {
            if itemsById[item.id.uuidString] != nil {
                sorted.append(item)
            }
        }

        return sorted
    }

    // MARK: - Initialization
    init(dataStore: DataStore = .shared, defaults: UserDefaults = .standard, observesMedicationList: Bool = true, now: @escaping () -> Date = Date.init, undoPersistence: ((UUID) async throws -> Void)? = nil, confirmationSleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }, onQuickLogSaved: @escaping () -> Void = { HapticsManager.shared.notificationSuccess() }) {
        self.dataStore = dataStore
		self.now = now
		self.onQuickLogSaved = onQuickLogSaved
		// Convert only the legacy property-list array before AppStorage reads it.
		if let legacyOrder = defaults.stringArray(forKey: UserDefaultsKeys.medicationOrder) {
			defaults.setMedicationOrder(legacyOrder)
		}
		_medicationOrder = AppStorage(wrappedValue: [], UserDefaultsKeys.medicationOrder, store: defaults)
		self.confirmationSleep = confirmationSleep
		self.undoPersistence = undoPersistence ?? { eventID in try await dataStore.deleteEvents(ids: [eventID]) }

		// History and Trends already observe the store. Their dose coordinators
		// only present confirmation and Undo, independent of the medication list.
		guard observesMedicationList else {
			isLoading = false
			return
		}

        if medicationOrder.isEmpty && !items.isEmpty {
            medicationOrder = items.map { $0.id.uuidString }
        }

		let snapshots = dataStore.committedSnapshots()
		committedChangesTask = Task { [weak self] in
			var displayed: DataStore.CommittedState?
			for await _ in snapshots {
				guard !Task.isCancelled, let self else { return }
				// Notification reconciliation publishes recovered reads too. Only redraw
				// the list (and its dose sheet) when the displayed inputs change.
				guard let current = self.dataStore.latestCommittedState else { continue }
				if let displayed, displayed.legacySafetyProfileData == current.legacySafetyProfileData,
					displayed.snapshot.medications == current.snapshot.medications,
					displayed.snapshot.events == current.snapshot.events { continue }
				displayed = current
				self.objectWillChange.send()
			}
		}

        Task { [weak self] in
            await self?.finishInitialLoad()
        }
    }

	deinit {
		committedChangesTask?.cancel()
		confirmationDismissTask?.cancel()
	}

    private func finishInitialLoad() async {
        do {
            try await dataStore.prepareForAccess()
        } catch {
            logger.logPrivacySafeError("Failed to load medications store", error: error)
        }

        isLoading = false

        if medicationOrder.isEmpty && !items.isEmpty {
            medicationOrder = items.map { $0.id.uuidString }
        }
    }

    // MARK: - Data Operations
    func label(for id: UUID) -> MedicationLabelDetails? { dataStore.medicationLabel(for: id) }

	func add(_ med: ANMedicationConcept, label: MedicationLabelDetails? = nil) async -> Bool {
        do {
            try await dataStore.addMedication(med, label: label)
            appendToMedicationOrderIfNeeded(med)
            return true
        } catch {
            logger.logPrivacySafeError("Failed to add medication", error: error)
            return false
        }
    }

    func update(_ med: ANMedicationConcept, original: ANMedicationConcept? = nil, label: MedicationLabelDetails? = nil) async -> Bool {
        do {
            try await dataStore.updateMedication(med, original: original, label: label)
            return true
        } catch {
            logger.logPrivacySafeError("Failed to update medication", error: error)
            return false
        }
    }

    func delete(_ med: ANMedicationConcept) async -> Bool {
        do {
            try await dataStore.deleteMedication(med)
            var order = medicationOrder
            order.removeAll { $0 == med.id.uuidString }
            medicationOrder = order
            return true
        } catch {
            logger.logPrivacySafeError("Failed to delete medication", error: error)
            return false
        }
    }

    func addEvent(_ event: ANEventConcept, shouldRecordForReview: Bool = true) async -> Bool {
        do {
            try await dataStore.addEvent(event, shouldRecordForReview: shouldRecordForReview)
            return true
        } catch {
            logger.logPrivacySafeError("Failed to add event", error: error)
            return false
        }
    }

    func moveMedications(from source: IndexSet, to destination: Int) {
        var items = sortedMedications
        items.move(fromOffsets: source, toOffset: destination)
        medicationOrder = items.map { $0.id.uuidString }
    }

    func deleteMedications(at offsets: IndexSet) {
        for index in offsets {
            // Using the renamed subscript(safe: index)
            guard let med = sortedMedications[doesExistAt: index] else { continue }
            Task { _ = await delete(med) }
        }
    }

    func toggleEditMode() {
        withAnimation {
            editMode = editMode == .inactive ? .active : .inactive
            hapticsManager.selectionChanged()
        }
    }
    
    func toggleArchivedMedications() {
        withAnimation {
            showArchivedMedications.toggle()
            hapticsManager.selectionChanged()
        }
    }

    func logDose(
        med: ANMedicationConcept,
        dose: ANDoseConcept,
        event: ANEventConcept,
        source: String = "list_sheet",
        operationID: UUID = UUID(),
		isBackdated: Bool = false
    ) async -> Bool {
		guard let med = dataStore.medications.first(where: { $0.id == med.id }) else {
			logger.warning("Skipped dose log for a medication that is no longer available")
			return false
		}
        let confirmationSequence = allocateConfirmationSequence()
        let eventCountBefore = dataStore.events.count

		if event.scheduledSlotID != nil, event.medication?.dailySchedule != med.dailySchedule {
			return false
		}
        var eventToSave = event
        if eventToSave.medication?.id != med.id {
            logger.warning("Correcting mismatched list dose log medication: source=\(source), operationID=\(operationID.uuidString), eventHadDifferentMedication=true")
        }
        eventToSave.medication = med
		eventToSave.dose = dose

        logger.logDoseOperation(
            "Starting",
            source: source,
            operationID: operationID,
            eventCountBefore: eventCountBefore,
            details: quantityDetails(quantityWasPresent: med.quantity != nil)
        )

		let saved: Bool
		do { try await dataStore.recordDose(eventToSave); saved = true }
		catch { logger.logPrivacySafeError("Dose save failed", error: error); saved = false }
		let (updateSuccess, eventSuccess) = (saved, saved)

        if updateSuccess && eventSuccess {
            logMedication = nil
            logger.logDoseOperation(
                "Succeeded",
                source: source,
                operationID: operationID,
                eventCountBefore: eventCountBefore,
                eventCountAfter: dataStore.events.count
            )
			presentDoseConfirmation(med: med, dose: dose, event: eventToSave, isBackdated: isBackdated, sequence: confirmationSequence)
            return true
        }

        logger.error("Failed list dose log: source=\(source), operationID=\(operationID.uuidString), updateSuccess=\(updateSuccess), eventSuccess=\(eventSuccess)")
        return false
    }

	/// Bind the hold to the displayed card. Recheck presentation state at dispatch,
	/// and let quickLog reject defaults that changed while the finger was down.
	func quickLogAction(
		forCard medication: ANMedicationConcept,
		onResult: @escaping (Bool) -> Void
	) -> (() async -> Bool)? {
		guard QuickLogHintPolicy.canQuickLogFromCard(medication) else { return nil }
		return { [weak self] in
			guard let self, self.editMode == .inactive, self.logMedication == nil else { return false }
			let saved = await self.quickLog(medication: medication)
			onResult(saved)
			return saved
		}
	}

    func quickLog(medication displayedMedication: ANMedicationConcept) async -> Bool {
		guard let medication = dataStore.medications.first(where: { $0.id == displayedMedication.id && !$0.isArchived }),
			displayedMedication.prescribedDoseAmount == medication.prescribedDoseAmount,
			displayedMedication.prescribedUnit == medication.prescribedUnit,
			displayedMedication.friendlyDoseConversion == medication.friendlyDoseConversion,
			QuickLogHintPolicy.canQuickLog(medication) else {
			logger.warning("Skipped quick log for a medication that is no longer available")
			return false
		}
        let confirmationSequence = allocateConfirmationSequence()
        let operationID = UUID()
        let loggedAt = now()
        let dose = ANDoseConcept(
            amount: medication.prescribedDoseAmount ?? 1,
            unit: medication.prescribedUnit ?? .unit
        )
        let assessment = guidanceService.assessment(
            for: medication,
            proposedDose: dose,
            at: loggedAt,
            events: dataStore.events,
            profile: safetyProfileStore.profile(for: medication.id)
        )

        let eventCountBefore = dataStore.events.count

        let mapping = FriendlyDoseConversionService.compatibleMapping(medication.friendlyDoseConversion, for: dose)
        let event = ANEventConcept(
            eventType: .doseTaken,
            medication: medication,
            dose: dose,
            date: loggedAt,
            note: nil,
            friendlyDoseConversion: mapping
        )

        logger.logDoseOperation(
            "Starting",
            source: "list_quick_log",
            operationID: operationID,
            eventCountBefore: eventCountBefore,
            details: quantityDetails(quantityWasPresent: medication.quantity != nil)
        )

		let saved: Bool
		do { try await dataStore.recordDose(event, shouldRecordForReview: false); saved = true }
		catch { logger.logPrivacySafeError("Quick dose save failed", error: error); saved = false }
		let (updateSuccess, eventSuccess) = (saved, saved)

        if updateSuccess, eventSuccess {
			onQuickLogSaved()
            let feedback = feedbackService.feedback(
                medication: medication,
                dose: dose,
                loggedEvent: dataStore.events.first(where: { $0.id == event.id }) ?? event,
                assessment: assessment,
				nextDoseDate: guidanceService.nextEligibleDate(
					for: medication,
					at: loggedAt,
					events: dataStore.events,
					profile: safetyProfileStore.profile(for: medication.id)
				),
                at: loggedAt
            )
            showQuickLogToast(med: medication, dose: dose, feedback: feedback, sequence: confirmationSequence)
            logger.logDoseOperation(
                "Succeeded",
                source: "list_quick_log",
                operationID: operationID,
                eventCountBefore: eventCountBefore,
                eventCountAfter: dataStore.events.count
            )
        } else {
            logger.error("Failed quick dose log: source=list_quick_log, operationID=\(operationID.uuidString), updateSuccess=\(updateSuccess), eventSuccess=\(eventSuccess)")
        }
        
        return updateSuccess && eventSuccess
    }

    func undoLastQuickLog(eventID: UUID? = nil) async -> Bool {
        guard let undoEventID = eventID ?? quickLogFeedback?.undoEventID,
              let event = dataStore.events.first(where: { $0.id == undoEventID }),
			  !undoingEventIDs.contains(undoEventID)
        else {
            return false
        }

		if dataStore.allowsReviewTracking { AppReviewManager.shared.noteDoseActivity() }
		undoingEventIDs.insert(undoEventID)
		defer { undoingEventIDs.remove(undoEventID) }
		if quickLogFeedback?.undoEventID == undoEventID {
			confirmationDismissTask?.cancel()
			confirmationDismissTask = nil
		}
        do {
			try await undoPersistence(event.id)
			// The visible toast may have been replaced or dismissed while the write awaited.
			if quickLogFeedback?.undoEventID == undoEventID {
				// The dose may have been edited since the original receipt was shown.
				quickLogFeedback = feedbackService.removalFeedback(medicationName: quickLogMedicationName)
				scheduleQuickLogToastDismissal(sequence: latestPresentedSequence)
			}
            return true
        } catch {
            logger.logPrivacySafeError("Failed to undo quick log", error: error)
			if quickLogFeedback?.undoEventID == undoEventID {
				scheduleQuickLogToastDismissal(sequence: latestPresentedSequence)
			}
            return false
        }
    }

    func dismissQuickLogToast() {
		if dataStore.allowsReviewTracking, let id = quickLogFeedback?.undoEventID {
			AppReviewManager.shared.noteDoseReceiptInterrupted(id)
		}
		clearQuickLogToast()
	}

	private func clearQuickLogToast() {
		confirmationDismissTask?.cancel()
		confirmationDismissTask = nil
        quickLogFeedback = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            showQuickLogToast = false
        }
    }

	/// Confirm an already-persisted regular dose without saving it a second time.
	func presentDoseConfirmation(med: ANMedicationConcept, dose: ANDoseConcept, event: ANEventConcept, isBackdated: Bool = false, sequence: Int? = nil) {
		let now = self.now()
		let assessment = guidanceService.assessment(
			for: med, proposedDose: dose, at: event.date,
			events: dataStore.events.filter { $0.id != event.id },
			profile: safetyProfileStore.profile(for: med.id)
		)
		let feedback = feedbackService.feedback(
			medication: med, dose: dose, loggedEvent: dataStore.events.first(where: { $0.id == event.id }) ?? event, assessment: assessment,
			nextDoseDate: guidanceService.nextEligibleDate(for: med, at: now, events: dataStore.events, profile: safetyProfileStore.profile(for: med.id)),
			at: now, isBackdated: isBackdated
		)
		showQuickLogToast(med: med, dose: dose, feedback: feedback,
			sequence: sequence ?? allocateConfirmationSequence(), canConsiderRating: !isBackdated)
	}

	func statusSummary(for medication: ANMedicationConcept) -> MedicationStatusSummaryService.CardSummary {
		statusSummaryService.cardSummary(
			for: medication,
			events: dataStore.events,
			profile: safetyProfileStore.profile(for: medication.id)
		)
	}

	private func allocateConfirmationSequence() -> Int {
		nextConfirmationSequence += 1
		return nextConfirmationSequence
	}

    private func showQuickLogToast(
        med: ANMedicationConcept,
        dose: ANDoseConcept,
        feedback: QuickLogFeedbackService.Feedback? = nil,
		sequence: Int,
		canConsiderRating: Bool = false
    ) {
		guard sequence > latestPresentedSequence else { return }
		latestPresentedSequence = sequence
        quickLogMedicationName = med.displayName
        quickLogDoseAmount = dose.amount
        quickLogDoseUnit = dose.unit
        quickLogAccentColor = med.displayColor
        quickLogFeedback = feedback
		if dataStore.allowsReviewTracking, canConsiderRating, let id = feedback?.undoEventID {
			AppReviewManager.shared.noteDoseReceiptPresented(id)
		}

        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            showQuickLogToast = true
        }

		scheduleQuickLogToastDismissal(sequence: sequence)
    }

	private func scheduleQuickLogToastDismissal(sequence: Int) {
		confirmationDismissTask?.cancel()
		let sleep = confirmationSleep
		confirmationDismissTask = Task { [weak self] in
			do { try await sleep(.seconds(4)) }
			catch { return }
			guard !Task.isCancelled, let self,
				self.latestPresentedSequence == sequence else { return }
			let receiptID = self.quickLogFeedback?.undoEventID
			self.clearQuickLogToast()
			if self.dataStore.allowsReviewTracking, let receiptID {
				AppReviewManager.shared.noteDoseReceiptExpired(receiptID)
			}
		}
	}


    private func quantityDetails(quantityWasPresent: Bool) -> String {
        "quantityUpdated=\(quantityWasPresent)"
    }

    private func appendToMedicationOrderIfNeeded(_ medication: ANMedicationConcept) {
        let id = medication.id.uuidString
        var order = medicationOrder
        if !order.contains(id) {
            order.append(id)
            medicationOrder = order
        }
    }
}
