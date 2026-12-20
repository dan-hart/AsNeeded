# TestFlight 1.4 change ledger

Baseline: the `1.3.0` release tag. Add or update a bullet in the same change as the behavior it describes. Keep the newest or highest-risk checks first. Remove reverted behavior and rewrite a bullet when later work supersedes it. The ledger is cumulative across the 1.4 cycle, not a list of commits. Use synthetic data in examples.

## Tester checks

- Try saving and undoing a sample dose. In simulator tests with 5,844 sample doses, the wait to see Undo dropped by 59% and Undo itself took 73% less time. Check that the last dose and stock update together and return to their exact previous values after Undo, even after reopening the app.
- Scroll through Medication and History, switch between 30 Days and All Time, then try 14 Days and 2 Years in Trends. With a long sample history, opening History took 71% less time in the simulator. Let me know where you still notice a pause.
- Add a few sample medications. Look under Personalize Appearance for a suggested color and symbol. Check that the colors stand apart and the ten suggested symbols don’t repeat until they’re all in use.
- Pick a different color and symbol for one sample, then save and reopen the app. Check that your choices stick and your existing medications look the same in light and dark mode.
- With sample data, add a medication using just a name. Tap Log Dose on its card. Check that you need to enter an amount before saving. Cancel and confirm nothing was logged.
- Try two medications with saved doses. Each card should open the right dose for review. Check the last amount and time after saving and after Undo. The floating Log Dose picker is still in History.
- In Trends, compare six entries on three completed days with six on four. Automatic should switch from a timeline to daily bars on the fourth day. Check that mixed units stay separate and that you can still choose Timeline, Chart or Calendar.
- Compare a medication with no history to one with entries outside the selected dates. Check that today’s entries open in History. Try larger text and VoiceOver on both tabs.
- Save a sample dose within its limits. The form should close without flashing a warning about the dose you just saved. Reopen it and check that an actual timing warning still appears.
- Use the eye button on the Medication tab to turn on Demo Mode. Check that names, units, icons and colors are masked in Medication, History and Trends. Turning it off should ask for confirmation and restore your details.
- With Hide Support Banners off, dismiss the banner under the list. It should stay closed while scrolling and return when you revisit the tab. Don’t Show Again should keep it hidden after relaunch.
