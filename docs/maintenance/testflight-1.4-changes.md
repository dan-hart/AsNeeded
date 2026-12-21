# TestFlight 1.4 change ledger

Baseline: the `1.3.0` release tag. Add or update a bullet in the same change as the behavior it describes. Keep the newest or highest-risk checks first. Remove reverted behavior and rewrite a bullet when later work supersedes it. The ledger is cumulative across the 1.4 cycle, not a list of commits. Use synthetic data in examples.

## Tester checks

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
