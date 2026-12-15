# As Needed 1.3 beta launch copy

Drafts for review. Nothing here has been published or uploaded to App Store Connect.

## Positioning

**Tagline:** A private log for as-needed medication.

**Short description:** Log doses, look back at your history, and keep track of what’s left. Free and open source, with no account or ads.

**Product overview:** As Needed gives you a place to record the medications you take as needed. Note an amount and time, look back in History, spot patterns in Trends, and keep an eye on supplies. Core tracking works offline. No As Needed account or ads. Optional tips and subscriptions support development without gating tracking features.

## Social post

As Needed 1.3 is in beta. Set a different Dose Step for each medication, scroll and search long medication lists, and see clearer warnings based on the limits you’ve saved. Free, open source, and no account required.

Try it on [TestFlight](https://testflight.apple.com/join/ZgW1r5Fd).

**Image alt text:** As Needed share card with a Medication list showing Ibuprofen in berry, Cetirizine in teal, and Calcium Carbonate in violet.

## Release announcement

As Needed 1.3 gives you more control over how you record a dose. Set how much the + and − buttons change for each medication, right from Log Dose or Edit Medication. Existing medications keep their 0.5 step unless they already have a setting; new medications start with the app’s default of 1 unless you change it.

Long lists in the medication picker now scroll while keeping search available. Dose warnings use plainer language and make it clear that the daily limit uses a rolling 24-hour window. History and Trends are easier to scan without rounding away your stored amounts.

As Needed is free and open source. Tracking works offline, with no account and no ads. [Join the 1.3 beta](https://testflight.apple.com/join/ZgW1r5Fd) or [get the current App Store release](https://apps.apple.com/us/app/as-needed/id6714469235).

## What to Test

1. Upgrade an existing test install. Open Log Dose and check that an existing medication without a custom step keeps 0.5 and that the tip appears once. A new medication should inherit the app default.
2. Set a 0.25 step from Log Dose. Make sure the amount you already entered stays unchanged and the next tap changes it by exactly 0.25. Change the same setting from Edit Medication and save.
3. Try short and long lists in the medication picker. In a long list, start a swipe on a medication row and confirm it scrolls without logging. Search should remain available.
4. On fictional records, try triggering more than one saved warning. Confirm the first warning links to the full list and the rolling 24-hour wording is clear.
5. Try larger text and dark appearance. Note any clipped text or controls you can’t reach.

**Copy guardrails:** Don’t say that the app recommends a dose, checks drug interactions, or guarantees safe use. Saved-limit warnings use only settings and dose history entered in the app. Say core tracking works offline, not that the app never contacts the network. See the [privacy policy](../../../../PRIVACY.md) and [medical disclaimer](../../../../DISCLAIMER.md).
