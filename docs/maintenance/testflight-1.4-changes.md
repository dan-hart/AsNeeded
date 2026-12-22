# TestFlight 1.4 change ledger

Keep the notes cumulative from the `1.3.0` release tag. Add one short bullet per new tester-facing change in the same commit. Preserve earlier wording unless a change is superseded or reverted. Keep detailed sample scenarios under Tester checks for internal verification.

## What to Test

Thanks for testing AsNeeded 1.4.0! Here's what's new since 1.3.0.

- Quick Log is back! With a sample medication, tap Log Dose to review it or hold for half a second to log your saved dose. Try Undo and check your remaining supply.
- Medication cards now show your last dose. When you add a medication, the app suggests a color and icon to help you tell your medications apart.
- Relative timestamps now show how long ago you logged a dose. Tap to see the exact date and time.
- Trends adapts to your history. Automatic starts with a timeline and switches to daily bars once you have entries on four different days.
- Demo Mode is easier to access. Tap the eye on the Medication tab to hide personal details.
- Performance improvements make logging doses and switching date ranges in History and Trends faster. Dose warnings should also stop flashing as you save.
- Support banners can now be dismissed for this visit or permanently.
- Support is now at the top of Settings with a short note about keeping As Needed free and open source.
- In Add Medication, try Scan label with a sample label. Double-check the name, strength and directions. Fix mistakes or leave out the strength or directions if you’re unsure.

I'd love to hear how Quick Log feels and whether anything still seems slow or confusing. Send feedback through TestFlight and please leave out personal details.

Thanks!
Dan

## Tester checks

- On a supported iPhone, use a fictional printed label with “Sample XR 0.5 mg” and “Take one every 4–6 hours” on separate lines. Try denying camera access first. You should still be able to type a name. Then allow camera access and try again.
- Check every letter, number, unit and line against the print. Try Enlarge, Edit and Retake. Change the name on the final review and check the other fields again. Leave out a field, cancel and verify nothing was added.
- Choose Use checked details. Check that the dose, supply, reminders and limits are still yours to enter. Save and reopen the app. Check Medication Details, edit a label field and try Demo Mode. Leave names, photos and real prescription details out of feedback.
- Please use sample data. Try a medication called Sample A with a saved dose of 2 tablets and 10 tablets left.
- On Sample A’s card, hold Log Dose for half a second. You should see one new entry for 2 tablets and 8 left. Tap Undo. You should have 10 left again, even after reopening the app.
- Tap Log Dose on a different card. Check the name and amount, then cancel. Swiping up from the button should just scroll.
- Add Sample B with just a name. Holding Log Dose shouldn’t save anything. Tap it and check that you have to enter an amount.
- In History, tap Log Dose and hold Sample A in the list. Check that it logs once. Try Undo there too.
- Tap a time like “2 minutes ago” to see the exact date and time. Tap again to switch back. Try this in Medication, Medication Details, History and Trends.
- If you have a long sample history, switch between 30 Days and All Time. Try 14 Days and 2 Years in Trends. Let me know if scrolling, saving or Undo feels slow.
- Add a few samples. Can you tell the suggested colors and icons apart? Pick your own, reopen the app and check that it stuck in light and dark mode.
- In Trends, try six entries over three past days, then spread them over four. Automatic should switch from a timeline to daily bars. Check that tablets and mL stay separate.
- Try Timeline, Chart and Calendar. Compare a sample with no history to one with older entries outside your date range. Open today’s entries in History and try larger text or VoiceOver.
- Save a sample dose within your limits. A warning shouldn’t flash as the form closes. Open it again to check that a timing warning still shows when it should.
- Tap the eye on Medication. Demo Mode should hide names, units, colors and icons on all three tabs. Turning it off should ask first.
- Close the support banner and scroll. It should come back only when you revisit the tab. Choose Don’t Show Again and check that it stays hidden after reopening the app.
