# Architecture and source ownership

AsNeeded is a native SwiftUI iOS app, iOS widget extension, and independent watchOS app. The Xcode project also configures the Swift Testing unit-test target. Most source membership uses file-system synchronized groups; an empty explicit Sources list does not mean a target has no code.

The 1.3.0 App Store build uses build number 363 for iPhone, widget, and Watch. The build-number setting does not change target membership, bundle identifiers, or storage locations.

## Boundaries

| Area | Responsibility |
| --- | --- |
| `AsNeeded/Features/` and `AsNeeded/Views/Components/` | SwiftUI screens, reusable components, and UI state owners |
| `AsNeeded/Shared/` | Target-neutral stored and wire identifiers compiled into app, widget, and Watch |
| `AsNeeded/Services/` | Deterministic guidance/projections, notifications, purchase integration, search, and external-effect adapters |
| `AsNeeded/Services/Persistence/` | App Group storage, migration, recovery, import/export, and serialized dose/stock transactions |
| `AsNeededWidget/` | Timeline snapshots, configuration, projections, and medication-specific navigation |
| `WristAsNeeded Watch App/` | Watch presentation, local message DTOs, and WCSession transport |
| `AsNeededTests/` | Domain/service/view-model regressions with injected storage, time, and external clients |
| Remote Swift packages | ANModelKit records, Boutique persistence, RxNorm lookup, logging, symbols, colors, and purchase SDKs; exact resolved revisions are in `Package.resolved` |

ANModelKit contains medication, dose, event, and unit records. Calculations belong in testable services; UI state owners compose them with persistence and presentation. Keep state ownership and the surrounding Observation/ObservableObject pattern consistent when making a narrow change.

History derives dose warnings from committed medication and event snapshots. Persisted limits travel with the medication record in ANModelKit, and the History evaluator can read legacy limits from the same committed state. The History row groups the evaluator’s findings for one dose. The Review Dose sheet presents their explanations, recorded values, and saved limits.

## Daily schedules

The pinned ANModelKit revision stores the plan in `ANMedicationConcept.dailySchedule`. [DailyScheduleDraft](../AsNeeded/Features/Medication/DailyScheduleDraft.swift) parses a narrow English grammar locally or accepts manual input. Raw directions used for parsing stay in the editor. A separately saved label keeps its existing storage policy.

[DailyScheduleReminder](../AsNeeded/Services/DailyScheduleReminder.swift) identifies a local calendar request by medication, plan, slot and time. [NotificationManager](../AsNeeded/Services/NotificationManager.swift) serializes reconciliation with other notification changes. The committed inventory observer also watches plan and archive changes. Foreground checks repair lost requests. A matching manual daily reminder keeps ownership of its time. One-time and weekly reminders remain independent. Archiving pauses schedule reminders. The system repeats each enabled time daily, even if a dose was recorded early.

The reminder has foreground review and dismissal actions. A valid tap opens the selected dose for review. Stale or completed slots fall back to the medication. The app never saves a dose from this reminder. Other notification categories retain their existing behavior. See [storage and compatibility](DATA_STORAGE_GUIDELINES.md#optional-daily-schedules).

## Medication label review

[VisionKit capture](../AsNeeded/Features/Medication/MedicationLabelScanner.swift) opens only from Add Medication. Vision reads one still locally. The [review](../AsNeeded/Features/Medication/MedicationLabelReviewView.swift) highlights the source and requires an explicit decision about each suggestion. The English parser can miss text or change a character even on a clear label. For example, in a small-print synthetic trial Vision returned `4.6 HOURS` for `4-6 HOURS` with confidence 1.0. A confidence score never skips review.

Only the checked name and optional reference text reach the medication draft. This path bypasses medication search. Reference text stays separate from ANModelKit dose, event and Watch records. [Storage guidelines](DATA_STORAGE_GUIDELINES.md#reviewed-medication-labels) cover recovery and compatibility.

## Recording and recovery

The app's `DataStore` uses `MedicationPersistenceTransactions` to coordinate medication, event, stock, and preference updates. Await recovery/loading before deriving availability or acting on a snapshot. A failed or canceled operation must not be treated as a committed dose. Shared app/widget access is a cross-process storage boundary, not merely a main-actor concern.

At iOS startup, the app presents a read-only preview of the saved tab while the migration coordinator prepares storage. The preview uses static placeholders. The live tab roots and their data tasks start after the coordinator reports completion. An unsuccessful startup presents the recovery screen and retry action.

The Watch app does not open the phone's Boutique databases. It sends identified requests through WCSession; the iPhone validates and persists them. Queued transport and completed recording are distinct outcomes.

Notification action handling and widget intents are platform-discovered entry points. A lack of direct Swift callers is not grounds for removing their identity. Background Log actions use the recording policy and an idempotent event identity; paths needing review navigate to the medication form instead. Home Screen widgets favor navigation to app review.

Friendly units use optional ANModelKit metadata on the medication and an independent snapshot on the event. The shared conversion service projects quantities for display and translates entry into the existing tracked dose unit. The dose transaction validates an explicitly supplied snapshot against the committed medication before saving a new event. For a friendly-dose request, the Watch sends the conversion snapshot and opts into an event-ID-correlated save status. The phone preserves the legacy saved/failed fields for older Watch clients. If the conversion no longer matches, the phone sends the updated medication instead of recording the stale draft.

## Changes and verification

Read [business rules](../BUSINESS_RULES.md), [storage safety](DATA_STORAGE_GUIDELINES.md), and the relevant [rule module](../ai-rules/rule-loading.md) before changing an ownership or persistence boundary. Prefer small reversible changes with an observed regression or a concrete new requirement. Do not introduce a broad architecture, dependency, storage, or observation migration as routine cleanup.

Build the app scheme after project/shared-source changes; it includes the iOS widget and Watch dependencies. Run relevant tests and check the actual Xcode result bundle. CI, simulator, and physical-device evidence prove different things. See [scripts](../scripts/README.md) and [Drift](drift.md).

## Feature folders

Screen-specific SwiftUI views, UI state, and view models live together under `AsNeeded/Features/<Feature>/`. Medication includes its History/Trends screens and date-range view models; Settings includes backup/data-management view models. Main holds top-level tab wrappers, while Support, Onboarding, and Disclaimers have their own folders. Cross-feature components stay in `Views/Components/`; domain/app values stay in `Models/`; shared effects and persistence stay in `Services/`.

This is source organization, not a module, navigation, dependency-container, or state-ownership migration. App source membership still comes from the synchronized `AsNeeded` root. The source moves preserve file contents. New shared contracts have explicit widget/Watch membership; they do not give Watch a database handle or entitlement.

## Recording flow

```mermaid
flowchart TD
    App["Medication screen"] --> Form["Log Dose form: opening does not save"]
    Body["Notification body tap"] --> Form
    Widget["Widget link or foreground intent"] --> Form
    Form -->|"Explicit Log"| Validate["Validate medication, amount, unit and effective time"]
    Quick["Explicit quick log"] --> Validate
    Action["Authenticated notification Log"] --> Policy{"Saved guidance allows background recording?"}
    Policy -->|"Review needed"| Review["Report not logged; offer app review"]
    Review -->|"User opens review"| Form
    Policy -->|"Yes"| Validate
    Watch["Watch identified request"] --> Transport["WCSession: queued is not saved"]
    Transport --> Phone["iPhone validates payload and retry identity"]
    Phone --> Validate
    Validate -->|"Valid request"| Commit["Serialized persistence transaction: dose and stock"]
    Validate -->|"Invalid request"| Error["Report failure; no success confirmation"]
    Commit -->|"Committed"| Feedback["Refresh snapshots and report actual save"]
    Feedback --> Undo["App Undo targets the committed event"]
    Commit -->|"Failure or interruption"| Recovery["Rollback or retain recovery journal"]
    Recovery --> Error
    Startup["Next storage access"] --> RecoverFirst["Recover journal before reading records"]
    RecoverFirst --> Snapshot["Expose stable snapshot"]
```

The diagram shows ownership and outcomes, not identical UI for every entry point. Notification policy assessment is serialized with recording; it must not rely on an earlier stale snapshot. An app form can explain guidance without preventing basic record-keeping. Background notification feedback does not promise an app toast or Undo action. Watch transport acknowledgement does not prove a dose was saved. See [stable rule IDs](../BUSINESS_RULES.md#rule-traceability) for implementation and regression references.
