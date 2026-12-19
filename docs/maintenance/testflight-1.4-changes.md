# TestFlight 1.4 change ledger

Baseline: the `1.3.0` release tag. Add or update a bullet in the same change as the behavior it describes. Keep the newest or highest-risk checks first. Remove reverted behavior and rewrite a bullet when later work supersedes it. The ledger is cumulative across the 1.4 cycle, not a list of commits. Use synthetic data in examples.

## Tester checks

- With sample data, log a dose that stays within its saved limits. The Log Dose screen should close without flashing a warning about the dose you just saved. Reopen Log Dose and check that a genuinely too-soon dose still shows a warning before you tap Log Dose.

- With Hide Support Banners off, tap the X below the medication list. The banner should stay closed while you scroll and come back when you leave the list and return. Check the extra space above it. If you choose Don't Show Again, it should stay hidden after you return or relaunch.
- Turn on Demo Mode with a few medications that have different custom icons and colors. In the list, medication details, dose picker, History, and Trends, check that any medication icons are generic and the brighter demo colors replace the saved colors. Turn Demo Mode off and verify that your original appearance comes back.
- Try holding Edit on the Medication tab. That should turn on Demo Mode without opening the editor. A quick tap should still edit the list. Turning Demo Mode off should still ask you to confirm.
