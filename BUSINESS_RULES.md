# Features and business rules

This is the current behavior map for 1.3.0 development, not a list of future ideas. Follow prescription/care instructions: the app records information and evaluates saved settings; it does not establish that a dose is medically safe. Changes to these rules require an explicit human maintainer decision and regression coverage under the [Drift review policy](docs/drift.md#required-human-review).

Drift anchors this document to a selected implementation/test set. A fresh anchor means the referenced content has not changed since review; it does not prove the prose is true. The tests below provide behavioral evidence.

## Dose recording, stock, and Undo

<a id="dose-001"></a>

**DOSE-001 — Valid recording.** Record the explicitly selected medication and its finite positive quantity/unit.

<a id="dose-002"></a>

**DOSE-002 — Atomic commit.** Dose and stock effects must commit together or remain recoverable.

<a id="dose-003"></a>

**DOSE-003 — Exact Undo.** Undo and confirmation ownership belong to the exact committed event.

Record the selected medication, finite positive amount, unit, and effective dose timestamp. A committed dose and its stock change form one recoverable transaction. Canceling or failing a save must not leave half a record. If iOS background time expires after the save begins, retain the undo journal for recovery before the next storage operation. Undo targets the exact committed event and restores its contribution to the current stock tracking period; an old operation or toast timer must not replace or clear a newer confirmation. The floating Log Dose button becomes icon-only when scrolling down and restores its label when scrolling back up. Both forms open the same chooser and offer the same Quick Log action. The hold indicator follows the existing Quick Log threshold. The receipt identifies the recorded medication and dose, and confirms removal only once the Undo succeeds.

Changing a medication’s effective stock unit or turning stock tracking on or off closes the previous tracking period. Earlier doses stay in History, and edits or deletion of those doses leave current stock intact, including after changing the unit back. Restoring a unit before saving changes only the edit draft. Refill feedback describes the saved stock in its recorded unit. Merging doses into a medication whose stock already exists on the device keeps those doses as History. Backups carry the affected event IDs with the records, including when the settings export option is off.

Implementation: [DataStore](AsNeeded/Services/Persistence/DataStore.swift), [transactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [confirmation owner](AsNeeded/Features/Medication/ViewModels/MedicationListViewModel.swift). Tests: [atomic persistence](AsNeededTests/AtomicPersistenceTests.swift), [Undo races](AsNeededTests/QuickLogUndoRaceTests.swift), [confirmations](AsNeededTests/DoseConfirmationTests.swift).

## Friendly dose units

A medication can have one optional conversion, such as one pill equaling 500 mg. The user defines it. The app only scales within explicitly supported measured units or through a confirmed relationship with that medication's tracked unit. Logging uses the existing tracked unit for stock and guidance and saves the applicable conversion with the event. Changes to a conversion apply to new logs. Older records without a snapshot retain their stored amounts and units. In History, Friendly mode can show a compatible measured record in friendly units using the medication’s current conversion. Older count-based records without a saved strength remain in their original units. Recall, review, and display changes leave the stored dose intact. Confirmations for Intents, notification actions, and quick logs can present the recorded conversion without changing the saved quantity or stock.

History, Trends, and Medication Detail remember their own dose display choice. Totals keep incompatible quantities separate. Friendly totals distinguish strengths, and measured totals can combine equivalent amounts within the same dimension. History daily totals show friendly and measured amounts together when conversions are available. In entries and daily totals, friendly amounts use common fractions when possible and otherwise display up to one decimal place. The app uses the original flows when a medication and its records have no friendly unit.

Implementation [conversion service](AsNeeded/Services/FriendlyDoseConversionService.swift) and [persistence](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift). Tests [conversion and legacy behavior](AsNeededTests/FriendlyDoseConversionTests.swift), [History](AsNeededTests/MedicationHistoryViewModelTests.swift), and [Trends](AsNeededTests/MedicationTrendsViewModelTests.swift).

## Now and backdated entries

<a id="dose-004"></a>

**DOSE-004 — Effective time.** Now uses submission time; explicit past entries retain their selected timestamp and ordinary confirmation.

The Log Dose form keeps the medication and a live preview of the draft amount, unit, and time above the sticky Log Dose button. Tapping the button submits the draft. Now resolves to submission time even if the form has been open for a while. Explicit past selections retain their selected timestamp and show ordinary Dose logged feedback with Undo rather than replaying historical limit warnings. Recent backdated doses still contribute to a current interval/rolling window when their actual timestamp falls inside it; old expired entries do not restart the current window.

Implementation: [Log Dose](AsNeeded/Features/Medication/LogDoseView.swift), [feedback](AsNeeded/Services/QuickLogFeedbackService.swift). Tests: [backdating](AsNeededTests/BackdatedDoseLoggingTests.swift), [confirmations](AsNeededTests/DoseConfirmationTests.swift).

<a id="dose-005"></a>

**DOSE-005 — Scroll and search the medication picker without recording a dose.** When Log Dose opens the medication picker, a short list fits its content and an overflowing list opens at full height with vertical scrolling. Keep Search available and do not resize the presentation to the number of matches while typing. Starting a vertical swipe on a medication must scroll the list without selecting it or saving a dose. A tap opens the chosen medication’s dose form, and an intentional hold retains the existing Quick Log behavior when supported.

<a id="dose-006"></a>

**DOSE-006 — Review a dose from its medication card.** With no medications, show Add Medication. Each active card outside edit mode opens Log Dose for that medication in one tap. Holding the card action cannot commit a dose. Show the most recent effective dose amount and relative elapsed time for that medication, or say when there is no history. Recorded dose timestamps in Medication, Medication Details, History, and Trends default to localized relative time. Tapping a timestamp alternates between relative time and the exact local date and time without editing the record or changing another entry. Keep calendar headings, chart axes, warnings, and date-entry controls unchanged. Prefill a saved amount and unit together. Otherwise start at zero and require a positive amount before submission. History keeps its adaptive app-accent floating picker and contextual Quick Log. Medication and Trends omit the duplicate floating action.

<a id="dose-007"></a>

**DOSE-007 — Default and per-medication step for Log Dose.** On iPhone and iPad, the + and − controls change the draft by one unit per tap by default. After successful storage recovery on first launch with this feature, assign a 0.5 override to each existing medication that has no explicit step, once per device. Don’t rewrite medication or dose records or rerun the backfill after a reset. New medications inherit the app fallback. Log Dose shows one dismissible tip the first time the form opens and always offers a Dose Step button; changing it doesn’t modify the amount already entered. Edit Medication stages the step until the medication saves successfully. App Preferences sets the fallback on this device, and Medication Details also links to the per-medication setting. Both offer 0.5, 1, 2, or a finite positive custom amount (such as 0.25). Keep exact precision for this editable configuration value and for manual dose entry. With a finer-than-tenth step, the active Log Dose preview and controls also retain the precise draft instead of rounding away the increment. A friendly conversion uses the same physical step in either presentation. The setting does not change prescribed doses, saved warnings, Quick Log, Watch, or existing records.

## Optional saved guidance

<a id="guidance-001"></a>

**GUIDANCE-001 — Optional recorded guidance.** Missing settings are distinct from eligibility; quantity windows use recorded dose times and the medication unit.

Minimum interval and maximum total quantity over a rolling 24 hours are optional. Quantity limits use the medication's unit, not a count of log events. Evaluate saved settings against recorded dose times and compatible finite quantities; do not treat absent configuration/history or invalid data as medical clearance. A recent dose is counted at its recorded date, not its insertion date. Safety feedback is descriptive and cannot account for unrecorded doses.

Implementation: [guidance](AsNeeded/Services/MedicationDoseGuidanceService.swift). Tests: [guidance boundaries](AsNeededTests/MedicationDoseGuidanceServiceTests.swift), [backdating](AsNeededTests/BackdatedDoseLoggingTests.swift).

<a id="guidance-002"></a>

**GUIDANCE-002 — Review recorded doses in History.** Review current saved limits against committed entries, independent of the calendar-day subtotal display.

History compares adjacent dose records for the same medication and shows both entries when the elapsed time falls below the current saved interval. At a recorded timestamp, the rolling check includes each compatible positive amount from the preceding 24 hours, excluding the instant exactly 24 elapsed hours earlier and including all entries at the current timestamp. A separately saved maximum per dose is optional and applies to one recorded amount, measured in the medication’s prescribed unit. Changing the unit requires a review of the saved quantity limits. The per-dose maximum travels with the medication in backups. Older writers may drop the field when rewriting a record.

History filters affect which rows are visible. Earlier or hidden entries still count toward a visible warning. When quantities are incomplete, a known compatible subtotal above the maximum still warrants review. Otherwise History reports that the amount couldn’t be checked. The warning is advisory and updates after a committed history or limit change. If a History edit conflicts with a more recent write, the review reflects the latest committed entry.

Each flagged dose has one yellow warning card in History. A single warning appears as a title. Multiple warnings appear as a count and a bulleted list. Tapping the card opens Review Dose, where each warning explains how the recorded timing or amount compares with the saved limit. [Demo Mode](#privacy-001) shows a generic review message on this sheet while the warning still uses the recorded units.

Implementation: [History evaluator](AsNeeded/Services/MedicationHistoryDoseWarningService.swift), [History view](AsNeeded/Features/Medication/MedicationHistoryView.swift), [warning card and review sheet](AsNeeded/Features/Medication/HistoryDoseWarningView.swift). Tests: [History warning tests](AsNeededTests/MedicationHistoryDoseWarningServiceTests.swift), [History view model tests](AsNeededTests/MedicationHistoryViewModelTests.swift).

<a id="guidance-003"></a>

**GUIDANCE-003 — Review dose warnings on the Medication tab.** An active medication row shows a review action before logging when the default dose would trigger a warning or caution. The action opens the same reasons evaluated for a default dose logged now using saved guidance and recorded doses. It can show the next saved dose window when available. Committed changes and the passage of time can update or clear the warning. The review is advisory and leaves logging available. [Demo Mode](#privacy-001) keeps a generic review action and hides the reasons and next window.

<a id="guidance-004"></a>

**GUIDANCE-004 — Live advisory warnings in Log Dose.** Show at most one yellow warning below the amount while the draft is being edited. A draft over the saved per-dose maximum takes priority; otherwise show the first applicable saved-guidance warning. At the maximum or below, there is no per-dose exceedance warning. When more than one warning applies, show a count-bearing **View all … warnings** action that jumps to the complete list at the bottom, including the lead warning. With one warning, omit the action. Warnings are advisory and never prevent recording a valid amount actually taken. Once the form starts saving, hide draft guidance and do not announce a new draft warning. A just-committed dose must not be assessed as another pending dose while the form closes. If saving fails, retain the edit and restore its live guidance alongside the existing error handling. History warnings remain independent.

Use the stored amount and prescribed unit regardless of friendly/measured display choice; explain when different units prevent comparison. The per-dose check applies to explicitly backdated entries too, without replaying the now-only timing and 24-hour warnings. Demo Mode must not disclose real warning details. The per-dose message is forward-looking: **Check the dose amount**, then “Logging this amount would exceed your per-dose limit of [amount].” For insufficient time between doses, use “It’s too soon to log another dose based on the time you set between doses.” For the rolling quantity limit, use “Adding this dose would put you over your limit for the past 24 hours.” The rolling window is the preceding 24 elapsed hours from the draft's effective time, not a calendar day.

## Reflections on recorded doses

<a id="history-001"></a>

**HISTORY-001 — Reflect on a recorded dose.** History opens the same editor through Reflect, Edit reflection, or Edit. Reflect starts with a read-only dose summary and optional reason, symptom ratings, effectiveness, side effects, and note. Edit also exposes the recorded amount, unit, and time. Log Dose shares the reflection fields.

The Dose reflections switch in Medication Details is on by default. History only offers Reflect and Edit reflection when the switch is on for that medication. The small **Turn off** button beside that action flips the same device-local switch. Use **Dose reflections** in Medication Details to turn it back on. Turning it off hides the reflection fields in History and Log Dose. Saved reflections stay visible, dose corrections remain available, and Log Dose still accepts an ordinary note.

Saving a reflection updates the existing dose entry. A reflection-only save preserves its identity, medication, recorded amount, unit, time, conversion, stock, History totals, and dose warnings. When the same save also corrects dose details, both changes commit together. Plain-text notes remain editable. A save preserves fields changed elsewhere that the user did not edit, rejects conflicting changes to the same field, and keeps a failed draft open. Demo Mode hides reflection details and requires turning it off to edit them.

## History and Trends dates

<a id="date-001"></a>

**DATE-001 — History versus Trends.** History can include today. Trends ends yesterday.

Count entries and distinct local days for the selected medication and period. Distinguish no medications, no dose history, and records outside the period. When the period is empty and there are entries today, offer a direct jump to today in History. Otherwise offer another date range if older records exist. Never encourage taking medication to populate Trends.

Automatic shows dated entries newest first and switches to daily bars at four distinct recorded days in one compatible series. Empty dates are gaps. Timeline, Chart and Calendar remain selectable for plottable data. Keep incompatible series separate and use the timeline if an amount cannot be plotted.

<a id="date-002"></a>

**DATE-002 — Calendar ranges.** Year/custom ranges follow local calendar boundaries and preserve selection on cancellation and navigation.

History defaults to All Time; period filters include today. Trends uses complete local calendar days ending yesterday. Both support calendar-year and custom ranges, and custom cancellation preserves the current selection. Calendar years are not assumed to equal 365 days. View History preserves the selected medication and exact date range. View Today in History retains the medication and clears the range. Jumping outside a History filter can clear that date filter without clearing the medication. The Jump to Date cue marks the actual visible result. Clearing an empty date range preserves the medication filter. Trends scrubbing reads the same local-day buckets as the chart.

Implementation: [range model](AsNeeded/Features/Medication/ViewModels/TrendsDateRange.swift), [History filter](AsNeeded/Features/Medication/ViewModels/HistoryDateFilter.swift). Tests: [range boundaries](AsNeededTests/TrendsDateRangeTests.swift), [History filters and handoff](AsNeededTests/HistoryDateFilterTests.swift).

<a id="date-003"></a>

**DATE-003 — Optional daily History totals.** All medications can show a total for each medication and recorded unit per local day. The footer omits amounts that are missing, nonpositive, or nonfinite. Totals default to hidden. The calendar menu and the inline and swipe actions update the same preference. The choice survives relaunch and travels with exports that include app settings. An older backup that omits this preference preserves the current choice. Feedback after a committed History edit or deletion marks visible subtotals whose displayed amounts changed.

## Numeric presentation

<a id="display-001"></a>

**DISPLAY-001 — At most one decimal place.** App-generated decimal amounts in read-only views and accessibility output use at most one fractional digit without trailing zeroes, including Trends averages and charts, History, medication quantities, widgets, and watchOS. Format in the current locale. Show positive values below 0.1 as less than 0.1, not as zero, and preserve existing common-fraction displays. Rounded dose review evidence and watch adjustment values indicate approximation. Editable amount fields and the active Log Dose draft with a finer-than-tenth step keep their exact quantities; do not round calculations, dose and limit comparisons, stored data, backups or sync payloads.

## Reminders and notification actions

<a id="reminder-001"></a>

**REMINDER-001 — Reconciliation.** Deleted medications must not regain scheduled requests, and successful logging acknowledges delivered reminders.

<a id="notification-001"></a>

**NOTIFICATION-001 — Explicit action.** Opening a notification does not save; explicit Log is authenticated, policy-checked, idempotent, and reports the actual outcome.

Scheduled reminders and optional next-dose alerts have different purposes. Reconciliation uses current saved medications/settings and must not recreate reminders for deleted medications. Successful logging acknowledges the relevant delivered reminders. Respect the notification-name privacy setting and per-medication urgency choice.

Turning off medication names replaces pending named reminders and next-dose alerts with generic content and removes app-owned named deliveries. Preserve the schedule and urgency when the system accepts the replacement. If a generic replacement is refused, remove the named request.

A notification body tap navigates without saving. Explicit authenticated Log can record the prescribed/default dose when the saved-guidance policy permits it, using an idempotent identity. Otherwise it offers review and does not claim a dose was logged. Success/failure feedback must describe the actual result. Skip dismisses that occurrence without changing stock or dose history.

Implementation: [actions](AsNeeded/Services/MedicationNotificationAction.swift), [background logger](AsNeeded/Services/NotificationDoseLogger.swift), [notification manager](AsNeeded/Services/NotificationManager.swift). Tests: [actions](AsNeededTests/MedicationNotificationActionTests.swift), [background policy and recording](AsNeededTests/NotificationDoseLoggerTests.swift), [reconciliation](AsNeededTests/NotificationManagerTests.swift).

## Import, backup, and upgrade preservation

<a id="data-001"></a>

**DATA-001 — Recoverable import.** Import must preserve a complete recoverable snapshot across failures.

<a id="backup-001"></a>

**BACKUP-001 — Cancelable, serialized backup.** Slow folder work stays off the main actor and cancellation must not strand setup or overlap operations.

Prepare and validate imported content before committing; medication/event/settings changes must remain recoverable if a phase fails. Preserve supported older data and retired-setting decoding without reintroducing retired UI. Automatic backups must avoid overlapping work, keep slow folder operations off the main actor, and leave setup recoverable after cancellation.

Settings-inclusive exports preserve safety profiles stored only in shared preferences. Import and recovery read the app group's current-user preference domain. Recovery can finish when saved preferences already match the journal. If changed preferences cannot be made durable, retain the journal for retry.

Reject conflicting duplicate identities inside one import before changing records or preferences. Temporary storage access failures preserve existing files and permit retry. Startup automatically retries SQLite contention before asking the user to retry. If its background time expires, startup stops retrying and preserves the existing records. A failed automatic backup retains the last validated backup and its success timestamp. The Settings status card shows that verified timestamp and reflects active work while a backup runs.

Implementation: [transactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [backup manager](AsNeeded/Services/AutomaticBackupManager.swift). Tests: [import rollback](AsNeededTests/DataImportIntegrityTests.swift), [backup cancellation/concurrency](AsNeededTests/AutomaticBackupStabilizationTests.swift), [retired settings](AsNeededTests/RetiredQuestionSettingsTests.swift). Durable path/migration constraints live in [storage guidelines](docs/DATA_STORAGE_GUIDELINES.md).

## Widgets and Watch

<a id="widget-001"></a>

**WIDGET-001 — Navigation opens review.** A widget link opens the intended in-app destination and does not save a dose. A Lock Screen dose link opens the selected medication’s form. Invalid or unavailable dose targets cannot fall back to a different medication.

<a id="widget-002"></a>

**WIDGET-002 — Scope and name visibility.** Widget configuration carries the selected medication and name visibility into the projection. An unavailable explicit selection stays unavailable. Usage totals use complete local days and only combine compatible amounts. The widget omits medication-specific supply conversion details when names are hidden.

<a id="watch-001"></a>

**WATCH-001 — Acknowledged saves.** The Watch distinguishes a queued transfer from a confirmed save. Dose and quantity actions show success only after the phone acknowledges persistence. Dose retries from the same form preserve the event identity and timestamp.

A friendly-dose request carries the selected conversion snapshot and correlates the save result to its event ID. A stale conversion does not save a dose; the Watch refreshes the medication so the user can review it again. Older Watch clients can continue to use saved/failed acknowledgements.

An acknowledged Watch event ID stays consumed after its dose is deleted, including across relaunch. A delayed replay leaves history and stock intact.

## Accessibility, localization, privacy, and optional support

<a id="accessibility-001"></a>

**ACCESSIBILITY-001 — Readable medication controls.** Critical medication names can wrap, custom fonts respect Dynamic Type, and filled medication actions use the configured foreground policy for standard and increased contrast. Keep names, amounts, and actions usable with assistive technology. Layout and VoiceOver behavior need device review in addition to the automated checks below.

<a id="locale-001"></a>

**LOCALE-001 — Localized medication presentation.** The app, widget, and Watch ship resources for supported locales. Use localized quantities, units, and decimal input and preserve readability in right-to-left layouts. The [main strings catalog](AsNeeded/Localizable.xcstrings) exceeds the pinned Drift version’s file size limit. The bundled-resource tests check locale bundles and representative strings.

<a id="privacy-001"></a>

**PRIVACY-001 — Session-only Demo Mode.** Demo Mode hides medication names and log notes and replaces medication-specific unit labels with the localized “Unit” label. Displayed amounts use the locale’s quantity forms, such as “1 unit” and “2 units” in English. Dose warnings keep a generic review affordance and use the same wording across reasons. Saved notes and reflection details stay private across screens and accessibility output. Medication symbols, including custom selections and unit-based symbols, become generic pills, and medication colors use a separate demo palette. Appearance editing is unavailable while Demo Mode is active so the picker cannot reveal saved choices. Changing units in the dose and medication editors requires turning off Demo Mode. Saved names, quantities, units, and calculations retain their original values. This display setting applies to the iPhone and iPad app. It starts off on a new launch and requires confirmation to turn off. The Medication toolbar has a separate, accessible Demo Mode button, even when Edit is unavailable. A crossed-out eye offers to hide details by turning Demo Mode on. An open eye offers to show details after the existing exit confirmation. Edit remains a separate tap action and has no Demo Mode gesture.

<a id="support-001"></a>

**SUPPORT-001 — Optional purchases.** Tips and recurring support do not unlock medication tracking. Without purchase configuration, product loading returns no products and purchase or restore attempts explain that support is unavailable. The configuration regression exercises these paths.

<a id="support-002"></a>

**SUPPORT-002 — Medication list support banner.** Closing the optional support banner hides it for that visit. It can return on the next visit to the Medication list, not during ordinary list updates or scrolling. The established-use gate and Hide Support Banners preference still apply. Keep visible separation between the last medication and the banner without leaving empty space when the banner is hidden.

<a id="search-001"></a>

**SEARCH-001 — Current medication query owns results.** Publish results and recent search entries for the current query. Clearing, closing, or superseding a query invalidates its outstanding result. Manual medication entry remains available offline.

Related references: [widget integration](docs/WIDGETS_INTEGRATION.md), [design and accessibility guidance](ai-rules/design-accessibility.md), and [privacy policy](PRIVACY.md).

## Shared contracts and upgrade fixtures

<a id="platform-001"></a>

**PLATFORM-001 — Stable stored and wire identifiers.** App Group, database names, the shared safety-profile preference, and Watch message fields retain their existing values across all compiling targets. [SharedPlatformContracts](AsNeeded/Shared/SharedPlatformContracts.swift) is the common source. Existing routing remains in [WidgetNavigationRoute](AsNeeded/Services/WidgetNavigationRoute.swift). This centralization does not move containers, rename databases, change schema versions, or grant Watch access to phone storage.

<a id="upgrade-001"></a>

**UPGRADE-001 — Frozen supported export shapes.** Versioned [synthetic upgrade fixtures](AsNeededTests/Fixtures/Upgrades/README.md) preserve known supported older shapes. Import/reopen/re-export, repeated-import semantics, and rollback/recovery must retain their records. A fixture's recorded hash is immutable; add a new fixture rather than rewriting history. These are schema-derived synthetic examples. The [tagged release rehearsal](docs/maintenance/release-regression.md#simulator-upgrade-rehearsal) checks the persisted store across the actual simulator app replacement.

The [1.2 regression baseline](docs/maintenance/release-regression.md) records workflows to preserve, intentional beta differences, and release checks that require a device.

## App Store ratings

<a id="review-001"></a>

**REVIEW-001 — Keep rating requests separate from logging and Undo.** A successful ordinary, current-time dose may update local engagement and make its visible confirmation eligible, but never directly shows a prompt. Only normal expiry of that receipt, after its Undo is cleared, can start a quiet two-second dwell. Undo, manual dismissal, a new dose attempt, interaction, navigation, an inactive scene, another presentation, or Demo Mode invalidates that opportunity. Quick Log, backdated doses and background saves do not open review opportunities. Respect the existing opt-out and wait at least 120 days between requests. Apple decides whether to show its native prompt. Explicit Rate & Review opens the App Store review page directly; support and feedback remain separate.

## Rule traceability

IDs are permanent references. Do not renumber or reuse retired IDs. Add a new ID for a new behavior and document intentional changes. Each file linked in the traceability table has a Drift binding. The CI check verifies that every rule is represented and its references are bound. Drift flags file changes for review and the listed tests exercise behavior.

| Rule | Implementation | Regression evidence |
| --- | --- | --- |
| [DOSE-001](#dose-001) | [LogDoseView](AsNeeded/Features/Medication/LogDoseView.swift), [DoseAmountInput](AsNeeded/Features/Medication/DoseAmountInput.swift), [LogDosePickerModel](AsNeeded/Features/Medication/LogDosePickerModel.swift), [FloatingLogDoseButton](AsNeeded/Views/Components/FloatingLogDoseButton.swift), [Floating button scroll behavior](AsNeeded/Views/Components/FloatingLogDoseScroll.swift), [WidgetDoseRecordingPolicy](AsNeeded/Services/WidgetDoseRecordingPolicy.swift), [MedicationPersistenceTransactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [LogMedicationIntent](AsNeeded/Services/Intents/LogMedicationIntent.swift) | [DoseEntryRegression tests](AsNeededTests/DoseEntryRegressionTests.swift), [FloatingDoseTarget tests](AsNeededTests/FloatingDoseTargetTests.swift), [Floating button scroll tests](AsNeededTests/FloatingLogDoseScrollTests.swift), [LogDosePickerModel tests](AsNeededTests/LogDosePickerModelTests.swift), [DataStore tests](AsNeededTests/DataStoreTests.swift), [WatchMessageValidation tests](AsNeededTests/WatchMessageValidationTests.swift), [Dose recording surfaces](AsNeededTests/DoseRecordingSurfaceTests.swift) |
| [DOSE-002](#dose-002) | [DataStore](AsNeeded/Services/Persistence/DataStore.swift), [MedicationPersistenceTransactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift) | [AtomicPersistence tests](AsNeededTests/AtomicPersistenceTests.swift): `failedDoseSaveRestoresBothStores`, `interruptedSaveRecoversAcrossInstances`, `expirationRecoversPartialDoseSave`, [DoseStockStability tests](AsNeededTests/DoseStockStabilityTests.swift), [HistoryStockIntegrity tests](AsNeededTests/HistoryStockIntegrityTests.swift), [Interruption rehearsal](scripts/interruption-rehearsal/TransactionInterruptionRehearsal.swift) |
| [DOSE-003](#dose-003) | [MedicationListViewModel](AsNeeded/Features/Medication/ViewModels/MedicationListViewModel.swift), [QuickLogToastView](AsNeeded/Views/Components/QuickLogToastView.swift), [QuickLogFeedbackService](AsNeeded/Services/QuickLogFeedbackService.swift) | [QuickLogUndoRace tests](AsNeededTests/QuickLogUndoRaceTests.swift): `replacementToastSurvivesUndo`, `repeatUndoDoesNotOverlap`, [DoseConfirmation tests](AsNeededTests/DoseConfirmationTests.swift), [QuickLogFeedbackService tests](AsNeededTests/QuickLogFeedbackServiceTests.swift) |
| [DOSE-004](#dose-004) | [LogDoseView](AsNeeded/Features/Medication/LogDoseView.swift), [DoseLogPreview](AsNeeded/Views/Components/DoseLogPreview.swift), [QuickLogFeedbackService](AsNeeded/Services/QuickLogFeedbackService.swift) | [Log Dose draft and preview tests](AsNeededTests/LogDoseSessionTests.swift), [BackdatedDoseLogging tests](AsNeededTests/BackdatedDoseLoggingTests.swift): `nowRemainsCurrent`, `recentBacklogStillCountsAtActualTime`, [DoseConfirmation tests](AsNeededTests/DoseConfirmationTests.swift) |
| [DOSE-005](#dose-005) | [Picker sheet](AsNeeded/Views/Components/LogDosePickerSheet.swift), [Picker decisions](AsNeeded/Features/Medication/LogDosePickerModel.swift) | [Picker sizing and search](AsNeededTests/LogDosePickerModelTests.swift), [Picker gesture wiring](scripts/tests/drift.test.py) |
| [DOSE-006](#dose-006) | [Floating Log Dose button](AsNeeded/Views/Components/FloatingLogDoseButton.swift), [Medication](AsNeeded/Features/Medication/MedicationListView.swift), [History](AsNeeded/Features/Medication/MedicationHistoryView.swift), [Trends](AsNeeded/Features/Medication/MedicationTrendsView.swift), [Card](AsNeeded/Views/Components/MedicationRowComponent.swift), [Amount](AsNeeded/Features/Medication/Medication.swift), [Latest entry](AsNeeded/Services/MedicationStatusSummaryService.swift), [Draft](AsNeeded/Features/Medication/LogDoseView.swift), [Timestamp toggle](AsNeeded/Views/Components/DoseTimestampButton.swift), [Relative time formatting](AsNeeded/Extensions/DateExtensions/Date+RelativeFormatting.swift), [Medication Details](AsNeeded/Features/Medication/MedicationDetailView.swift) | [Logging surfaces](scripts/tests/drift.test.py), [Dose drafts](AsNeededTests/LogDoseSessionTests.swift), [Latest dose](AsNeededTests/MedicationStatusSummaryServiceTests.swift), [Add navigation](AsNeededTests/NavigationManagerTests.swift), [Dose timestamp formatting](AsNeededTests/DoseTimestampFormattingTests.swift) |
| [DOSE-007](#dose-007) | [Step policy](AsNeeded/Models/DoseStepPreferences.swift), [Upgrade](AsNeeded/Services/MigrationCoordinator.swift), [Edit Medication](AsNeeded/Features/Medication/MedicationEditView.swift), [Log Dose](AsNeeded/Features/Medication/LogDoseView.swift), [Step editor](AsNeeded/Views/Components/DoseStepPreferencesLink.swift), [App Preferences](AsNeeded/Features/Settings/AppPreferencesView.swift), [Medication Details](AsNeeded/Features/Medication/MedicationDetailView.swift) | [Stepper behavior and preferences](AsNeededTests/LogDoseSessionTests.swift), [Button wiring](scripts/tests/drift.test.py) |
| [GUIDANCE-001](#guidance-001) | [MedicationDoseGuidanceService](AsNeeded/Services/MedicationDoseGuidanceService.swift), [MedicationDoseLimitMigration](AsNeeded/Services/MedicationDoseLimitMigration.swift), [GetNextDoseIntent](AsNeeded/Services/Intents/GetNextDoseIntent.swift), [WidgetDoseRecordingPolicy](AsNeeded/Services/WidgetDoseRecordingPolicy.swift) | [MedicationDoseGuidanceService tests](AsNeededTests/MedicationDoseGuidanceServiceTests.swift), [BackdatedDoseLogging tests](AsNeededTests/BackdatedDoseLoggingTests.swift), [MedicationDoseLimitMigration tests](AsNeededTests/MedicationDoseLimitMigrationTests.swift), [GetNextDoseIntent tests](AsNeededTests/GetNextDoseIntentTests.swift), [WidgetDoseRegression tests](AsNeededTests/WidgetDoseRegressionTests.swift), [Calendar surface regressions](AsNeededTests/CalendarSurfaceRegressionTests.swift) |
| [GUIDANCE-002](#guidance-002) | [History warning evaluator](AsNeeded/Services/MedicationHistoryDoseWarningService.swift), [History warning view](AsNeeded/Features/Medication/HistoryDoseWarningView.swift), [MedicationHistoryViewModel](AsNeeded/Features/Medication/ViewModels/MedicationHistoryViewModel.swift), [MedicationEditViewModel](AsNeeded/Features/Medication/ViewModels/MedicationEditViewModel.swift) | [History warning tests](AsNeededTests/MedicationHistoryDoseWarningServiceTests.swift), [History view model tests](AsNeededTests/MedicationHistoryViewModelTests.swift), [Medication editor tests](AsNeededTests/MedicationEditViewModelTests.swift) |
| [GUIDANCE-003](#guidance-003) | [Medication tab](AsNeeded/Features/Medication/MedicationListView.swift), [Medication list model](AsNeeded/Features/Medication/ViewModels/MedicationListViewModel.swift), [Medication row](AsNeeded/Views/Components/MedicationRowComponent.swift), [Dose Check](AsNeeded/Views/Components/DoseReviewButton.swift), [Status summary](AsNeeded/Services/MedicationStatusSummaryService.swift), [Dose guidance](AsNeeded/Services/MedicationDoseGuidanceService.swift) | [Medication status summary tests](AsNeededTests/MedicationStatusSummaryServiceTests.swift) |
| [GUIDANCE-004](#guidance-004) | [Log Dose warning presentation](AsNeeded/Features/Medication/LogDoseView.swift), [guidance evaluator](AsNeeded/Services/MedicationDoseGuidanceService.swift) | [Log Dose session and warning tests](AsNeededTests/LogDoseSessionTests.swift), [saved guidance tests](AsNeededTests/MedicationDoseGuidanceServiceTests.swift) |
| [REVIEW-001](#review-001) | [Rating policy](AsNeeded/Services/AppReviewManager.swift), [Post-dose idle window](AsNeeded/AsNeededApp.swift), [Receipt lifecycle](AsNeeded/Features/Medication/ViewModels/MedicationListViewModel.swift), [Dose recordings](AsNeeded/Services/Persistence/DataStore.swift), [Explicit rating action](AsNeeded/Features/Settings/FeedbackView.swift) | [Rating deferral and opt-out tests](AsNeededTests/AppReviewManagerTests.swift), [Dose confirmation and Undo tests](AsNeededTests/DoseConfirmationTests.swift) |
| [HISTORY-001](#history-001) | [History editor](AsNeeded/Features/Medication/MedicationHistoryView.swift), [Medication Details toggle](AsNeeded/Features/Medication/MedicationDetailView.swift), [Per-medication preferences](AsNeeded/Models/MedicationReflectionPreferences.swift), [Preference key](AsNeeded/Constants/UserDefaultsKeys.swift), [History save](AsNeeded/Features/Medication/ViewModels/MedicationHistoryViewModel.swift), [Log Dose](AsNeeded/Features/Medication/LogDoseView.swift), [Shared reflection fields](AsNeeded/Views/Components/DoseReflectionFields.swift), [Reflection model](AsNeeded/Models/DoseReflection.swift), [Reflection codec](AsNeeded/Services/DoseReflectionCodec.swift) | [History reflection tests](AsNeededTests/MedicationHistoryViewModelTests.swift), [Reflection codec tests](AsNeededTests/DoseReflectionCodecTests.swift) |
| [DATE-001](#date-001) | [HistoryDateFilter](AsNeeded/Features/Medication/ViewModels/HistoryDateFilter.swift), [TrendsDateRange](AsNeeded/Features/Medication/ViewModels/TrendsDateRange.swift), [MedicationHistoryViewModel](AsNeeded/Features/Medication/ViewModels/MedicationHistoryViewModel.swift), [MedicationTrendsViewModel](AsNeeded/Features/Medication/ViewModels/MedicationTrendsViewModel.swift), [Trends](AsNeeded/Features/Medication/MedicationTrendsView.swift) | [HistoryDateFilter tests](AsNeededTests/HistoryDateFilterTests.swift): `historyAndTrendsBounds`, [TrendsDateRange tests](AsNeededTests/TrendsDateRangeTests.swift), [MedicationHistoryViewModel tests](AsNeededTests/MedicationHistoryViewModelTests.swift), [MedicationTrendsViewModel tests](AsNeededTests/MedicationTrendsViewModelTests.swift), [Calendar surface regressions](AsNeededTests/CalendarSurfaceRegressionTests.swift), [Long history](AsNeededTests/LongHistoryWorkloadTests.swift) |
| [DATE-002](#date-002) | [MedicationHistoryView](AsNeeded/Features/Medication/MedicationHistoryView.swift), [MedicationTrendsView](AsNeeded/Features/Medication/MedicationTrendsView.swift), [NavigationManager](AsNeeded/Services/NavigationManager.swift) | [HistoryDateFilter tests](AsNeededTests/HistoryDateFilterTests.swift): `trendsRangeInHistory`, [TrendsDateRange tests](AsNeededTests/TrendsDateRangeTests.swift): `yearPresets`, `customInclusive`, [Calendar surface regressions](AsNeededTests/CalendarSurfaceRegressionTests.swift) |
| [DATE-003](#date-003) | [MedicationHistoryView](AsNeeded/Features/Medication/MedicationHistoryView.swift), [MedicationHistoryViewModel](AsNeeded/Features/Medication/ViewModels/MedicationHistoryViewModel.swift), [AppSettings](AsNeeded/Models/AppSettings.swift), [UserDefaultsKeys](AsNeeded/Constants/UserDefaultsKeys.swift) | [MedicationHistoryViewModel tests](AsNeededTests/MedicationHistoryViewModelTests.swift): `dailyTotalsFollowDisplayedHistory`, [SettingsExportImport tests](AsNeededTests/SettingsExportImportTests.swift), [AtomicPersistence tests](AsNeededTests/AtomicPersistenceTests.swift) |
| [REMINDER-001](#reminder-001) | [NotificationManager](AsNeeded/Services/NotificationManager.swift), [MedicationReminderRequest](AsNeeded/Services/MedicationReminderRequest.swift), [MedicationNotificationUrgencyStore](AsNeeded/Services/MedicationNotificationUrgencyStore.swift), [MedicationAvailabilityNotificationPlanner](AsNeeded/Services/MedicationAvailabilityNotificationPlanner.swift), [WidgetDoseNotificationReconciler](AsNeeded/Services/WidgetDoseNotificationReconciler.swift) | [NotificationManager tests](AsNeededTests/NotificationManagerTests.swift), [ScheduledReminderReliability tests](AsNeededTests/ScheduledReminderReliabilityTests.swift), [MedicationReminderRequest tests](AsNeededTests/MedicationReminderRequestTests.swift), [ReminderPersistenceIntegration tests](AsNeededTests/ReminderPersistenceIntegrationTests.swift), [MedicationAvailabilityNotificationPlanner tests](AsNeededTests/MedicationAvailabilityNotificationPlannerTests.swift), [WidgetNotificationReconciliation tests](AsNeededTests/WidgetNotificationReconciliationTests.swift), [Calendar surface regressions](AsNeededTests/CalendarSurfaceRegressionTests.swift) |
| [NOTIFICATION-001](#notification-001) | [AppDelegate](AsNeeded/Services/AppDelegate.swift), [MedicationNotificationAction](AsNeeded/Services/MedicationNotificationAction.swift), [MedicationNotificationResponseHandler](AsNeeded/Services/MedicationNotificationResponseHandler.swift), [NotificationDoseLogger](AsNeeded/Services/NotificationDoseLogger.swift) | [MedicationNotificationAction tests](AsNeededTests/MedicationNotificationActionTests.swift), [NotificationDoseLogger tests](AsNeededTests/NotificationDoseLoggerTests.swift): `replay`, `requiresReview`, `failedSave`, [Dose recording surfaces](AsNeededTests/DoseRecordingSurfaceTests.swift), [NotificationManager tests](AsNeededTests/NotificationManagerTests.swift) |
| [DATA-001](#data-001) | [DataStore](AsNeeded/Services/Persistence/DataStore.swift), [MedicationPersistenceTransactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [AppSettings](AsNeeded/Models/AppSettings.swift), [Medication order preference](AsNeeded/Extensions/AppStorage+Array.swift), [Storage health checker](AsNeeded/Services/Persistence/StorageHealthChecker.swift), [Migration coordinator](AsNeeded/Services/MigrationCoordinator.swift) | [DataImportIntegrity tests](AsNeededTests/DataImportIntegrityTests.swift), [SettingsExportImport tests](AsNeededTests/SettingsExportImportTests.swift), [AtomicPersistence tests](AsNeededTests/AtomicPersistenceTests.swift), [RetiredQuestionSettings tests](AsNeededTests/RetiredQuestionSettingsTests.swift), [UpgradeFixture tests](AsNeededTests/UpgradeFixtureTests.swift), [Medication order compatibility](AsNeededTests/MedicationOrderCompatibilityTests.swift), [Storage integrity tests](AsNeededTests/DataIntegrityTests.swift), [Interruption rehearsal](scripts/interruption-rehearsal/TransactionInterruptionRehearsal.swift) |
| [BACKUP-001](#backup-001) | [AutomaticBackupManager](AsNeeded/Services/AutomaticBackupManager.swift), [AutomaticBackupViewModel](AsNeeded/Features/Settings/ViewModels/AutomaticBackupViewModel.swift), [AutomaticBackupView](AsNeeded/Features/Settings/AutomaticBackupView.swift) | [AutomaticBackupStabilization tests](AsNeededTests/AutomaticBackupStabilizationTests.swift), [AutomaticBackupManager tests](AsNeededTests/AutomaticBackupManagerTests.swift) |
| [WIDGET-001](#widget-001) | [WidgetNavigationRoute](AsNeeded/Services/WidgetNavigationRoute.swift), [NavigationManager](AsNeeded/Services/NavigationManager.swift), [MedicationView](AsNeeded/Features/Main/MedicationView.swift), [MedicationLockScreenWidget](AsNeededWidget/MedicationLockScreenWidget.swift), [WidgetExperienceViews](AsNeededWidget/WidgetExperienceViews.swift), [LogDoseWidgetIntent](AsNeededWidget/LogDoseWidgetIntent.swift) | [WidgetNavigationRoute tests](AsNeededTests/WidgetNavigationRouteTests.swift), [WidgetScopedNavigation tests](AsNeededTests/WidgetScopedNavigationTests.swift), [LegacyWidgetIntent tests](AsNeededTests/LegacyWidgetIntentTests.swift) |
| [WIDGET-002](#widget-002) | [WidgetExperienceConfiguration](AsNeededWidget/WidgetExperienceConfiguration.swift), [WidgetDataProvider](AsNeededWidget/WidgetDataProvider.swift), [WidgetExperienceViews](AsNeededWidget/WidgetExperienceViews.swift), [MedicationLockScreenWidget](AsNeededWidget/MedicationLockScreenWidget.swift), [WidgetExperienceProjection](AsNeeded/Services/WidgetExperienceProjection.swift) | [WidgetExperienceProjection tests](AsNeededTests/WidgetExperienceProjectionTests.swift), [Calendar surface regressions](AsNeededTests/CalendarSurfaceRegressionTests.swift) |
| [WATCH-001](#watch-001) | [WCSender](<WristAsNeeded Watch App/WCSender.swift>), [DoseLoggerView](<WristAsNeeded Watch App/DoseLoggerView.swift>), [QuantityEditorView](<WristAsNeeded Watch App/QuantityEditorView.swift>), [WCReceiver](AsNeeded/Services/WatchConnectivity/WCReceiver.swift), [Watch receipt key](AsNeeded/Constants/UserDefaultsKeys.swift) | [WatchMessageValidation tests](AsNeededTests/WatchMessageValidationTests.swift), [Dose recording surfaces](AsNeededTests/DoseRecordingSurfaceTests.swift) |
| [ACCESSIBILITY-001](#accessibility-001) | [Font+CustomFonts](AsNeeded/Extensions/Font+CustomFonts.swift), [FontFamily](AsNeeded/Constants/FontFamily.swift), [FontManager](AsNeeded/Services/FontManager.swift), [FontPreferencesView](AsNeeded/Features/Settings/FontPreferencesView.swift), [Color+Contrast](AsNeeded/Extensions/Color+Contrast.swift), [View+NoTruncate](AsNeeded/Extensions/View+NoTruncate.swift), [MedicationRowComponent](AsNeeded/Views/Components/MedicationRowComponent.swift) | [ColorContrast tests](AsNeededTests/ColorContrastTests.swift), [FontFamily tests](AsNeededTests/FontFamilyTests.swift), [FontManager tests](AsNeededTests/FontManagerTests.swift) |
| [LOCALE-001](#locale-001) | [InfoPlist](AsNeeded/InfoPlist.xcstrings), [AppShortcuts](AsNeeded/AppShortcuts.xcstrings), [project](AsNeeded.xcodeproj/project.pbxproj), [DoseAmountInput](AsNeeded/Features/Medication/DoseAmountInput.swift), [ANUnitConcept+Localization](AsNeeded/Extensions/ANUnitConcept+Localization.swift) | [LocalizationResource tests](AsNeededTests/LocalizationResourceTests.swift), [DoseEntryRegression tests](AsNeededTests/DoseEntryRegressionTests.swift), [Fractional quantity round trip](AsNeededTests/LocalizedFractionalQuantityTests.swift) |
| [PRIVACY-001](#privacy-001) | [Medication list shortcut](AsNeeded/Features/Medication/MedicationListView.swift), [DemoModeState](AsNeeded/Services/DemoModeState.swift), [DataPrivacyView](AsNeeded/Features/Settings/DataPrivacyView.swift), [MedicationRowComponent](AsNeeded/Views/Components/MedicationRowComponent.swift), [MedicationHistoryView](AsNeeded/Features/Medication/MedicationHistoryView.swift), [MedicationTrendsView](AsNeeded/Features/Medication/MedicationTrendsView.swift), [LogDoseView](AsNeeded/Features/Medication/LogDoseView.swift), [LogDosePickerSheet](AsNeeded/Views/Components/LogDosePickerSheet.swift), [QuickLogToastView](AsNeeded/Views/Components/QuickLogToastView.swift), [dose quantity formatter](AsNeeded/Extensions/ANUnitConcept+Localization.swift), [History warning view](AsNeeded/Features/Medication/HistoryDoseWarningView.swift), [medication detail](AsNeeded/Features/Medication/MedicationDetailView.swift), [medication editor](AsNeeded/Features/Medication/MedicationEditView.swift), [appearance picker](AsNeeded/Views/Components/MedicationAppearancePickerComponent.swift), [prescribed dose editor](AsNeeded/Views/Components/PrescribedDoseSectionComponent.swift) | [Demo Mode tests](AsNeededTests/DemoModeStateTests.swift), [localized dose forms](AsNeededTests/LocalizationResourceTests.swift), [refill feedback tests](AsNeededTests/MedicationDetailViewModelTests.swift) |
| [SUPPORT-001](#support-001) | [RevenueCatManager](AsNeeded/Services/RevenueCatManager.swift), [SupportView](AsNeeded/Features/Support/SupportView.swift), [AboutView](AsNeeded/Features/Settings/AboutView.swift), [AsNeededApp](AsNeeded/AsNeededApp.swift) | [RevenueCatConfiguration tests](AsNeededTests/RevenueCatConfigurationTests.swift) |
| [SUPPORT-002](#support-002) | [Medication list](AsNeeded/Features/Medication/MedicationListView.swift), [Support banner](AsNeeded/Views/Components/SupportSuggestionView.swift) | [Simulator rehearsal](docs/maintenance/release-regression.md#medication-support-banner), [Established-use gate tests](AsNeededTests/SupportPromptPolicyTests.swift) |
| [SEARCH-001](#search-001) | [Medication search service](AsNeeded/Services/MedicationSearchService.swift), [Medication search field](AsNeeded/Views/Components/EnhancedMedicationSearchField.swift) | [Medication search regressions](AsNeededTests/MedicationSearchEnhancedTests.swift) |
| [PLATFORM-001](#platform-001) | [SharedPlatformContracts](AsNeeded/Shared/SharedPlatformContracts.swift), [MedicationPersistenceTransactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [WCReceiver](AsNeeded/Services/WatchConnectivity/WCReceiver.swift), [WCSender](<WristAsNeeded Watch App/WCSender.swift>), [project](AsNeeded.xcodeproj/project.pbxproj) | [SharedPlatformContract tests](AsNeededTests/SharedPlatformContractTests.swift), [WatchMessageValidation tests](AsNeededTests/WatchMessageValidationTests.swift) |
| [UPGRADE-001](#upgrade-001) | [DataStore](AsNeeded/Services/Persistence/DataStore.swift), [MedicationPersistenceTransactions](AsNeeded/Services/Persistence/MedicationPersistenceTransactions.swift), [upgrade-export-v1-no-settings](AsNeededTests/Fixtures/Upgrades/upgrade-export-v1-no-settings.json), [upgrade-export-v1-sparse-settings](AsNeededTests/Fixtures/Upgrades/upgrade-export-v1-sparse-settings.json), [upgrade-fixture-manifest](AsNeededTests/Fixtures/Upgrades/upgrade-fixture-manifest.json) | [UpgradeFixture tests](AsNeededTests/UpgradeFixtureTests.swift): `importReopenAndReexport`, `repeatedImports` |
| [DISPLAY-001](#display-001) | [Shared number display](AsNeeded/Extensions/DoubleExtensions/Double+Formatting.swift), [Localized units](AsNeeded/Extensions/ANUnitConcept+Localization.swift), [Friendly and measured units](AsNeeded/Services/FriendlyDoseConversionService.swift), [Trends metrics and chart](AsNeeded/Features/Medication/MedicationTrendsView.swift), [History amounts](AsNeeded/Features/Medication/ViewModels/MedicationHistoryViewModel.swift), [History warning evidence](AsNeeded/Features/Medication/HistoryDoseWarningView.swift), [Log Dose preview](AsNeeded/Features/Medication/LogDoseView.swift), [Widget amounts](AsNeededWidget/WidgetExperienceViews.swift), [Watch quantities](<WristAsNeeded Watch App/WatchMedication.swift>), [Watch dose adjuster](<WristAsNeeded Watch App/DoseLoggerView.swift>), [Watch quantity adjuster](<WristAsNeeded Watch App/QuantityEditorView.swift>), [Watch list](<WristAsNeeded Watch App/MedicationListView.swift>), [Watch details](<WristAsNeeded Watch App/MedicationDetailView.swift>), [Storage status text](AsNeeded/Services/Persistence/StorageHealthChecker.swift), [Target membership](AsNeeded.xcodeproj/project.pbxproj) | [Formatter regression tests](AsNeededTests/DoubleFormattingTests.swift), [Friendly averages and fractions](AsNeededTests/FriendlyDoseConversionTests.swift), [Small dose preview regression](AsNeededTests/LogDoseSessionTests.swift), [App-wide Drift source guard](scripts/tests/drift.test.py) |
