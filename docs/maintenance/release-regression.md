# AsNeeded 1.3 regression baseline

Use the `1.2.0` tag at `4b2c3b6488568a350330e6eceb4e322817bd98c4` (build 324) as the source reference for behavior to preserve. The [business rules](../../BUSINESS_RULES.md) describe current behavior and link to implementation and tests. Resolve surprises through the [human Drift review policy](../drift.md#required-human-review).

## Behavior that must survive

| Surface | Regression evidence | Release rehearsal |
| --- | --- | --- |
| Log Dose, quick log, Undo, and stock | [Atomic persistence](../../AsNeededTests/AtomicPersistenceTests.swift), [Undo races](../../AsNeededTests/QuickLogUndoRaceTests.swift), [selection](../../AsNeededTests/FloatingDoseTargetTests.swift) | Log against two different medications, then Undo one. Check the event and its stock correction. |
| Friendly dose units | [Conversion and stock](../../AsNeededTests/FriendlyDoseConversionTests.swift), [History view model](../../AsNeededTests/MedicationHistoryViewModelTests.swift), [Trends view model](../../AsNeededTests/MedicationTrendsViewModelTests.swift) | On one medication log half a 500 mg pill, change strength, then compare Friendly and Measured totals. Repeat the usual flow with a medication lacking a conversion. Restore the data and check the first log still means 250 mg. |
| Saved limits and historical logging | [Guidance boundaries](../../AsNeededTests/MedicationDoseGuidanceServiceTests.swift), [backdated dose checks](../../AsNeededTests/BackdatedDoseLoggingTests.swift) | Check one medication without limits and one with limits. Backdate a dose and confirm its recorded date. |
| History and Trends | [History filters](../../AsNeededTests/HistoryDateFilterTests.swift), [Trends ranges](../../AsNeededTests/TrendsDateRangeTests.swift) | Verify History includes today when in range, Trends uses complete days, and navigation carries the intended scope. |
| Scheduled and next-dose reminders | [Scheduled reminders](../../AsNeededTests/ScheduledReminderReliabilityTests.swift), [notification recording](../../AsNeededTests/NotificationDoseLoggerTests.swift), [availability plans](../../AsNeededTests/MedicationAvailabilityNotificationPlannerTests.swift) | On an authorized test device, verify delivery, private names, action outcomes, and removal of obsolete requests. |
| Widgets, Shortcuts, and Watch | [Widget routing](../../AsNeededTests/WidgetScopedNavigationTests.swift), [Shortcut logging](../../AsNeededTests/LogMedicationIntentTests.swift), [Watch messages](../../AsNeededTests/WatchMessageValidationTests.swift) | Check widget links open review, Shortcuts target the selected medication, and Watch distinguishes queued from saved. |
| Backup, restore, and upgrade | [Import rollback](../../AsNeededTests/DataImportIntegrityTests.swift), [upgrade fixtures](../../AsNeededTests/Fixtures/Upgrades/README.md), and the rehearsal below | Confirm identifiers, stock, fractional doses, notes, refill dates, and settings after an in-place upgrade and two launches. |
| Accessibility, localization, and optional purchases | [Contrast](../../AsNeededTests/ColorContrastTests.swift), [bundled resources](../../AsNeededTests/LocalizationResourceTests.swift), [configuration fallback](../../AsNeededTests/RevenueCatConfigurationTests.swift) | Check large text, VoiceOver, and RTL on a device. Confirm tracking works when purchase configuration is unavailable. |

The initial 1.2-to-1.3 rehearsal exposed a saved-order mismatch between native preference arrays written by backups and the JSON string written by the medication list. The compatibility fix uses the existing key and accepts both representations. [The order regression](../../AsNeededTests/MedicationOrderCompatibilityTests.swift) exercises both encodings.

The known product differences already in the 1.3 beta are year and custom ranges in History and Trends, and normal confirmation for explicit past doses. Recent backdated entries still count at the recorded time when they fall within the applicable window. These differences have explicit tests. The Demo Mode privacy behavior described below is also expected in 1.3. Review any other observed difference against the current business rules.

## New in 1.3 Demo Mode

- **Unit masking.** Turn on Demo Mode in **Settings → Data & Privacy**. In Log Dose, History, Trends, and refill feedback, check that the original unit is replaced by localized unit wording. In English, check “1 unit” and “2 units.” Include a medication with a custom friendly unit and check a VoiceOver value.
- **Warnings and notes.** Compare a close-together warning and an amount warning in History, Log Dose, and feedback. Verify the generic review message and check that note text and reflection scores stay hidden in rows and sheets, including with VoiceOver and when an editor is already open.
- **Session and logging.** In the disposable installation, record a synthetic dose while Demo Mode is on. Decline the exit confirmation and check that the unit stays hidden. Confirm exit and verify that the entry shows the original quantity and unit. Relaunch and check that Demo Mode starts off.

See the [synthetic demo data guide](demo-data/README.md) for a test fixture and [PRIVACY-001](../../BUSINESS_RULES.md#privacy-001) for the feature boundary.

## 1.4 Medication and Trends

These checks replace the 1.3 floating action, row hold and chart checks below for 1.4. Keep testing the Medication and History floating pickers and medication-specific holds.

- On a populated Medication tab, verify the floating Log Dose button opens the chooser without logging. Select a medication and cancel its review form. Scroll down and back up: verify the icon-only and expanded button both open the chooser. With an eligible last-logged medication, hold the floating button past the Quick Log threshold: it must not save, change stock or offer Undo. Repeat on History with an eligible selected medication. Verify the floating buttons offer only the picker action to VoiceOver. On a medication card or picker row, verify the hold still saves that medication exactly once and offers Undo. Verify the button is hidden while editing and when no active medications remain. Confirm History keeps its button and Trends has none.

- Add a name-only medication from either empty tab. Check that Log Dose opens review directly, starts at zero without a saved dose, and cannot save on hold. Cancel, submit a reviewed amount, then undo. Check the affected card after each operation. Verify warnings, stock, edit mode and archived rows.
- Compare zero, one and two records. Verify the today shortcut and the older-records date picker. Compare six entries on three dates with six on four dates. Confirm that changing medication or range recomputes the count and Automatic view. Try mixed units and each manual view. Scrub bars and gaps and verify the History handoff.
- Repeat at accessibility text sizes. Check VoiceOver action names, amount and time grouping, adjustable chart values and Demo Mode masking.

## 1.4 History reflections

- On an enabled dose, check the swipe hint and partially swipe right in a left-to-right layout. Tap Reflect. Repeat with a full swipe and with an entry that already has a reflection; the editor opens without changing the record until Save. Cancel and check the original entry.
- Verify the named VoiceOver action, and confirm that left swipe still offers Edit and Delete. In a right-to-left layout, confirm the reflection action mirrors to the leading edge.
- Turn off Dose reflections in Medication Details. The hint, swipe, and accessibility action should disappear for that medication only, while saved notes and dose editing stay available. Verify Demo Mode still asks before revealing reflection fields.

## 1.3 interaction refinements

- **Floating Log Dose:** Scroll down and back up in Medication, History, and Trends. Check that the icon makes room for content, the label comes back, and tapping the icon still opens the chooser. Hold the icon with an eligible medication and check the ordinary log confirmation.
- **Quick Log:** Check the hold indicator on a medication row, the floating button, and the picker. A completed hold still logs at the existing threshold. Lift before the threshold and confirm that no event is created. After a save, verify the receipt against the event’s recorded medication, amount, and unit. Use Undo and check that its removal confirmation follows the committed event and stock reversal.
- **History:** Jump to a day with entries and to a day without entries. Confirm that the indicator calls out the actual destination. Save an edit that moves an event to another day and verify it is highlighted when visible under the current filters. With daily totals on, edit and delete doses and verify that feedback marks only changed totals that still have a visible row. With no entries in a date range, clear only the date filter from the empty state.
- **Stock:** Save an edit that records a refill and changes stock. Compare the detail feedback with the saved count and unit. Change a unit in the edit form, restore the previous unit, and check that other draft fields keep their values. Cancel and verify the persisted medication is unchanged.
- **Trends:** Scrub across days with and without recorded usage. Verify that the readout above the chart reports the plotted local date and amount, including zero. Check that VoiceOver can adjust the selected day and the History button retains the selected range.
- **Backup:** Start a manual backup and check its progress label and last verified timestamp in the same card. Repeat with a simulated provider failure and verify the old timestamp and backup remain available.

Exercise the interactions with Reduce Motion, VoiceOver, and accessibility text sizes. Feedback comes from the current selection or an existing completed operation. The changes introduce no storage paths, schemas, or preference keys.

## Medication support banner

On a disposable iPhone simulator with synthetic doses on at least two days and three or more launches, leave Hide Support Banners off. Scroll to the end of the Medication list. Check the visible gap before the support card in light and dark appearance. Close with X and confirm scrolling does not bring back the card. Switch to History and back, then repeat by opening a medication detail and returning. In both cases the banner can appear again. Choose Don't Show Again, switch tabs, and relaunch; verify it stays hidden and leaves no gap. The X should never change the saved setting.

## 1.4 Demo Mode appearance and shortcut

- **Start privately.** On the Medication tab, tap the crossed-out eye to turn on Demo Mode; it becomes an open eye. Check that the toolbar action remains accessible when Edit is unavailable. Verify that Edit and Done work independently and holding Edit does not enable Demo Mode.
- **Mask appearance.** Use synthetic medications with distinct symbols and saved colors. Verify generic symbols and demo colors on the list, detail, dose picker and form, History, and Trends. Appearance controls must not reveal saved icons or colors.
- **Keep exit deliberate.** Tap the open eye and cancel the exit confirmation; verify Demo Mode stays on. Confirm exit and verify the original icons and colors return. Relaunch and verify Demo Mode starts off.

## Simulator upgrade rehearsal

From the repo root, with an iPhone 17 compatible iOS simulator runtime installed:

```bash
xcrun simctl list runtimes iOS
./scripts/upgrade-rehearsal/run.sh HEAD com.apple.CoreSimulator.SimRuntime.iOS-26-5
```

The script exports the pinned tag and the requested candidate commit into disposable source trees. It creates a new simulator and copies the test harness into each test target. The 1.2 app imports the existing synthetic fixture through the real production store and exports a baseline. The 1.3 app replaces it on the same simulator, reads that store after each launch, and restores the original backup into a separate test store. The harness compares medication and event records, including IDs, fractional quantities, dates, notes and refill information, plus selected settings and the persisted notification urgency preference. It requires a matching simulator name and an empty 1.2 store before seeding.

Keep the source and result bundles from the printed temporary directory with the release evidence. Report the two source revisions, Xcode and runtime versions, and all three results. The harness leaves the dedicated simulator shut down for inspection. Remove that dedicated simulator when its evidence is no longer needed.

For a physical rehearsal, use a dedicated iPhone with an empty AsNeeded store and an authorized path to the verified 1.2 build. Seed and export synthetic records, install the candidate without uninstalling, and compare exports after two separate launches. Check scheduled reminder delivery and Watch separately. A simulator run and an export fixture do not establish actual iPhone or Watch behavior. Keep device identifiers and private records out of Git.

### Settings import lockout

On November 10, 2026, a settings-inclusive import on build 329 left an undo journal pending and startup could not finish replaying it. The retained iPhone trace is from the first successful launch of local build 330. Both databases passed SQLite checks and the app could open both stores. iOS logged a rejected all-users App Group preference lookup during that successful launch. That warning identifies an invalid lookup scope. The retained trace contains no original build 329 import call or return value.

The pre-fix transaction code unconditionally called `UserDefaults.synchronize()` for every journal preference domain after both applying the import and replaying it. A false result could keep startup blocked even if preferences already matched the journal. The regression injects that return value. Local build 330 skipped the redundant sync and recovered on the iPhone. Build 331 also changed shared journal reads and sync to the App Group's current-user scope. The recovered device then imported records with **Keep Settings** and showed History after another cold launch.

A failed sync for changed preferences now gets one retry during replay while the app holds the write lock and retains the journal. Continued failure keeps the journal for a later launch. The local persistence log records the logical domain and whether the failure happened at preflight, commit, replay, or replay retry. It omits preference keys, values, and record identifiers.

Before promoting a build with changes to import, export, or journal replay, rehearse an in-place upgrade on a physical iPhone with synthetic data. Include a safety profile so the import touches both the app and shared preferences. Verify an unchanged settings import, an import with changed settings, and an import with **Keep Settings**. Export after two cold launches and compare record IDs and settings with the expected result. Exercise the interrupted-import fixture before promotion. Verify that a failed preference write leaves the previous records recoverable and that a prior journal with already-restored preferences can finish replay. For an affected install, preserve the app container and journal through the upgrade. Confirm History before choosing whether to import a backup, since the normal import replaces current records.

## Transaction interruption rehearsal

```bash
./scripts/interruption-rehearsal/run.sh HEAD com.apple.CoreSimulator.SimRuntime.iOS-26-5
```

The harness uses a new simulator and separate synthetic stores for dose, Undo and replacement import. It stops the hosted test process at an existing persistence checkpoint, then relaunches twice to check records, stock, preferences and journal cleanup. After the first reopen, the harness checks that each fixture’s restored haptics preference has reached disk before Xcode can move the simulator data container for the second test. It fails if the on-disk values do not match the baseline within ten seconds. Keep the printed result directory private. The interruption phases are expected to exit unsuccessfully after writing their checkpoint markers. The two reopen phases must pass.

## Locked-device check

Use a dedicated iPhone with synthetic records and, for Watch transport, a paired test Watch. Export a baseline. Reboot the phone, leave it locked before first unlock, and try an already scheduled reminder action and an existing Watch dose action when available. Record whether iOS delivers or defers each action. Unlock and export again. A deferred or rejected action leaves the baseline intact. A committed action appears once with its stock change, including after a second launch. Record OS and build, delivery, save acknowledgement and comparison separately. An injected storage failure or simulator lock does not establish first-unlock behavior on hardware.

## Long history performance

Run the [long-history workload](../../AsNeededTests/LongHistoryWorkloadTests.swift) with `TEST_RAW_OUTPUT=1 TEST_PARALLEL_ENABLED=NO ./scripts/test-parallel.sh LongHistoryWorkloadTests`. It imports 5,844 synthetic doses over 1,461 days, with active and archived medications and notes, then measures store open, History filtering, Trends totals, and JSON export. The test asserts the results and records cold and warm computation times. Use the same Xcode, configuration, and runtime or device for comparisons. For an older iPhone, select the authorized phone as the Xcode test destination and run only `LongHistoryWorkloadTests` from the Test navigator, or supply its explicit `TEST_DESTINATION='platform=iOS,id=…'` to the same command. The workload creates a separate store.

Capture three runs on the reference simulator and three on an older supported physical iPhone before setting a release baseline. Use the median for each operation. Investigate a repeatable median increase above 25% and 20 ms for the same workload. This is a review threshold, since simulator timing varies with host load. Measure cold app launch separately from store open. In Instruments, use the App Launch template with the same build configuration and seeded test device. Terminate the app before each recording, record launch through the first usable medication screen, and keep three traces outside Git.

The November 8, 2026 simulator reference used Xcode 27.2 (27B52), iPhone 17 / iOS 26.5, and the 1.3 maintenance candidate. Median of three Debug runs:

| Operation | Median |
| --- | ---: |
| Open and recover the store | 351.4 ms |
| First History grouping | 14.1 ms |
| Repeated History grouping | 0.006 ms |
| First two-year Trends calculation | 38.4 ms |
| Repeated Trends calculation | 0.301 ms |
| Export to JSON | 355.1 ms |

These are simulator samples of domain operations. The initial App Launch trace on the synthetic upgrade simulator produced no usable lifecycle timing. A cold-launch baseline and physical-device timings are pending.
