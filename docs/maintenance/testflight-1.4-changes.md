# TestFlight 1.4 change ledger

Keep the notes cumulative from the `1.3.0` release tag. Group related changes into a few short, themed bullets. Update the approved wording for each build; keep detailed scenarios separately. Keep detailed sample scenarios under Tester checks for internal verification.

## What to Test

- Medication setup: Fixed the black screen after allowing camera access for Scan Label. Review the scanned fields, set daily amounts and times, and review scheduled doses before logging. Reminders are optional.
- Logging and History: Floating Log Dose opens the picker. Hold a medication card or picker row for Quick Log. Clearer limits and warnings, redesigned cards, tap for exact times, and swipe to reflect when enabled.
- Trends and Settings: See what changed and when you log. Switch between Insights and Chart without losing your dates. Widgets show days logged. Demo Mode is one tap away, and Support is at the top of Settings.

## Build 373 What to Test (approved historical copy)

- Medication setup: Scan a sample label and double-check each field. Set daily amounts and times, and review a scheduled dose before logging. Reminders are optional.
- Logging and History: Floating Log Dose opens the picker. Hold a medication card or picker row for Quick Log. Clearer limits and warnings, redesigned cards, tap for exact times, and swipe to reflect when enabled.
- Trends and Settings: See what changed and when you log. Switch between Insights and Chart without losing your dates. Widgets show days logged. Demo Mode is one tap away, and Support is at the top of Settings.

## Build 370 notes record
These three bullets were approved after packaging build 370 from `6f905ed09464d8fc3e6dfc92fd9cb08aa863e224`. This follow-up changes TestFlight copy only; the archive and tested app source are unchanged.

## Build 372 What to Test (approved historical copy)

- Dose logging: Floating Log Dose opens the picker. Hold a medication card’s Log Dose button or a picker row for Quick Log. Simpler limits and clearer warnings, with no flash after saving.
- Medication, History, and Trends: Redesigned medication cards, tap for exact times, and swipe to reflect in History when enabled. Insights shows what changed and when you log. Chart uses the same dates, including custom ranges. Medium and large Trends widgets show how many days you logged.
- App controls: One-tap Demo Mode, dismissible support banners, and Support at the top of Settings. The scheduling preview uses sample data only.

## Tester checks

- Please use sample data. Try a medication called Sample A with a saved dose of 2 tablets and 10 tablets left.
- On Sample A’s card, keep holding Log Dose past half a second without lifting. The confirmation should appear while you’re still holding. Keep holding longer and verify there’s still only one new entry for 2 tablets and 8 left. Tap Undo. You should have 10 left again, even after reopening the app.
- Tap Log Dose on a different card. Check the name and amount, then cancel. Swiping up from the button should just scroll.
- Add Sample B with just a name. Holding Log Dose shouldn’t save anything. Tap it and check that you have to enter an amount.
- In History, tap Log Dose and hold Sample A in the list. Check that it logs once. Try Undo there too.
- Tap a time like “2 minutes ago” or “in 25 minutes” to see the exact date and time. Tap again to switch back. Try this in Medication, Medication Details, Dose Check, Log Dose, History and Trends. Refill and date-entry controls still use calendar dates.
- In Settings → Debug → Scheduled Medication Preview, log and skip sample doses and check the preview History. Close the preview and verify your real medication and History tabs are unchanged.
- If you have a long sample history, switch between 30 Days and All Time. Try 14 Days and 2 Years in Trends. Let me know if scrolling, saving or Undo feels slow.
- Add a few samples. Can you tell the suggested colors and icons apart? Pick your own, reopen the app and check that it stuck in light and dark mode.
- In Trends, choose one medication and try six entries over three past days, then spread them over four. Automatic should switch from a timeline to daily bars. Check that tablets and mL stay separate.
- In a single medication’s Chart view, try Timeline, Chart and Calendar. Compare a sample with no history to one with older entries outside your date range. Open today’s entries in History and try larger text or VoiceOver.
- Save a sample dose within your limits. A warning shouldn’t flash as the form closes. Open it again to check that a timing warning still shows when it should.
- Using a fictional medication, add a recent matching entry and a saved interval and 24-hour limit. In Dose Check, verify the recent entry, the gap, and the logged amount versus the total with the proposed dose.
- Tap the eye on Medication. Demo Mode should hide names, units, colors and icons on all three tabs. Turning it off should ask first.
- Close the support banner and scroll. It should come back only when you revisit the tab. Choose Don’t Show Again and check that it stays hidden after reopening the app.

- Tap the floating Log Dose on Medication and History. Both open the picker. Holding the floating button must never save a dose on its own.
- For reflection-enabled medication, swipe a History row to reflect. Cancel without changes, then try saving explicitly. Controls to disable reflection remain in medication settings.
- From All medications, compare logging frequency and time of day. Switch Insights and Chart with a custom range and confirm it stays selected. With just one log, check the daily chart fallback.
- Check that Support is first in Settings and opens the existing support screen.
- On a medium or large Trends widget, verify the count of distinct logged days and open the explicitly selected medication in Trends. With no logs, check that the widget does not show a zero dose quantity.

## Build 372 record

- Build 372 preserves build 371 behavior plus the approved Support layout, picker-only floating Log Dose, History reflection swipe, all-medication Trends, and logged-day counts in medium and large Trends widgets.
- Build 372 was distributed to all four TestFlight groups. It does not contain the label scanner or real daily schedules. Do not reuse its build number.
- Build 372: screenshots and What to Test copy approved for TestFlight. New Trends and Support strings are translated in German, Spanish (Spain and Latin America), French (France and Canada), Italian, and Brazilian Portuguese. Other supported locales use English fallback for those new strings in this beta. Complete remaining translations before the App Store release.

## Combined candidate checks

- Scan a fictional label on a supported physical device. Confirm that you can omit a field, deny the camera, or cancel without adding a medication. Verify the checked text does not create a dose, limit, or reminder.
- Use a fictional daily schedule with different amounts at two times. Verify each amount and time before applying. Check that total-only directions never guess times or amounts.
- Confirm a scheduled dose with a different actual amount. Check History, stock, duplicate prevention, Undo, two restarts, and backup/restore. Verify an older medication still opens without a plan.
- Turn schedule reminders on and off separately from manual reminders. Check edit, archive, privacy mode, and deletion; tap an alert and verify that it opens review without saving a dose.

## Next beta follow-up

- Scan label waits for the camera to start after first-time permission instead of opening a black preview. If the camera cannot start, try again or enter the label manually.
- On a supported physical device, reset camera access for a disposable install, open Scan label, and tap Allow. Check that the preview appears without leaving the sheet; also check deny, cancel, and relaunch with permission already granted.
