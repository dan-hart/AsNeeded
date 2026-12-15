# As Needed 1.3 beta media kit

A version-neutral README banner and social share card, plus screenshots and draft launch copy for As Needed 1.3. These are repo and promotional materials, not App Store Connect submissions.

## Artwork

| Asset | Size | Use |
| --- | --- | --- |
| [README banner](marketing/readme-hero.png) | 1440 × 660 | Project page, release notes or long-form announcements |
| [Social share card](marketing/social-card.png) | 1200 × 630 | Link previews or posts where the image can be uploaded directly |
| [Copy kit](marketing/launch-copy.md) | English | Tagline, product overview, short and long beta announcements, What to Test, and alt text |

## Screenshots

Real iPhone 17 Pro simulator screens running iOS 26.5. The Medication list was captured December 15, 2026, from the local 1.3.0 (359) simulator app. It uses familiar medication names with [fictional quantities and custom colors](marketing/medication-list-fixture.json); there is no dose history or dosing instruction. The Log Dose screenshots come from 1.3.0 acceptance testing, not the signed TestFlight binary. Documentation copies are resized with metadata stripped. Framed artwork is not a raw screenshot or an App Store-sized deliverable.

<a href="marketing/screenshots/medication-list.png"><img src="marketing/screenshots/medication-list.png" width="185" alt="Medication list with Ibuprofen in berry, Cetirizine in teal, and Calcium Carbonate in violet."></a>
<a href="marketing/screenshots/medication-list-dark.png"><img src="marketing/screenshots/medication-list-dark.png" width="185" alt="The same Medication list in dark appearance."></a>

<a href="marketing/screenshots/log-dose-tip.png"><img src="marketing/screenshots/log-dose-tip.png" width="185" alt="Log Dose with the first-use tip and the existing medication’s half-unit step."></a>
<a href="marketing/screenshots/log-dose-quarter-step.png"><img src="marketing/screenshots/log-dose-quarter-step.png" width="185" alt="Log Dose with a 1.75-unit draft and a custom 0.25-unit step."></a>
<a href="marketing/screenshots/log-dose-dark.png"><img src="marketing/screenshots/log-dose-dark.png" width="185" alt="Log Dose and its Dose Step tip in dark appearance."></a>
<a href="marketing/screenshots/log-dose-large-text.png"><img src="marketing/screenshots/log-dose-large-text.png" width="185" alt="Log Dose with larger text and the Dose Step tip."></a>

## Rebuild the artwork

The renderer assembles the two layouts from the included screenshots. It uses Atkinson Hyperlegible, with the app icon background’s exact warm yellow (`#F1D89C`) as the main accent. Both layouts use the [actual iPhone app icon](marketing/as-needed-app-icon.png) from the 1.3.0 (359) simulator bundle. Atkinson Hyperlegible ships with the project; see its [license](../../../AsNeeded/Resources/Fonts/Licenses/AtkinsonHyperlegible-LICENSE.txt). Make its Regular and Bold faces available to librsvg before rendering.

From the repository root, with Python 3 and `rsvg-convert` installed:

```sh
python3 Design/AppStoreConnect/1.3.0/marketing/render-artwork.py
```

Check the banner and social card at full size and at thumbnail size before reusing. Do not substitute real user data or relabel earlier release assets as 1.3 screenshots.

[README](../../../README.md) · [Design index](../../README.md) · [Privacy policy](../../../PRIVACY.md)
