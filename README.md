# As Needed

**A private log for as-needed medication.** Record what you took, see when you took it, and keep track of what’s left. Free and open source for iPhone, iPad, and Apple Watch.

![As Needed artwork showing the Medication list in light and dark appearance, with differently colored rows for Ibuprofen, Cetirizine, and Calcium Carbonate.](Design/AppStoreConnect/1.3.0/marketing/readme-hero.png)

[**Get As Needed on the App Store**](https://apps.apple.com/us/app/as-needed/id6714469235) · [**Try the 1.3 beta on TestFlight**](https://testflight.apple.com/join/ZgW1r5Fd) · [Media kit](Design/AppStoreConnect/1.3.0/README.md)

[![iOS and iPadOS 26+](https://img.shields.io/badge/iOS%20%2F%20iPadOS-26%2B-473CB3)](#build-from-source)
[![watchOS 26+](https://img.shields.io/badge/watchOS-26%2B-473CB3)](#build-from-source)
[![GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-1B624B)](LICENSE.txt)
[![Build and tests](https://github.com/dan-hart/AsNeeded/actions/workflows/build.yml/badge.svg?branch=task%2F1.3.0)](https://github.com/dan-hart/AsNeeded/actions/workflows/build.yml)
[![Documentation freshness](https://github.com/dan-hart/AsNeeded/actions/workflows/drift.yml/badge.svg?branch=task%2F1.3.0)](https://github.com/dan-hart/AsNeeded/actions/workflows/drift.yml)
[![Security scan](https://github.com/dan-hart/AsNeeded/actions/workflows/security-scan.yml/badge.svg?branch=task%2F1.3.0)](https://github.com/dan-hart/AsNeeded/actions/workflows/security-scan.yml)

## What you can do

- **Log in the moment.** Record an amount and time, add a past dose, or undo a mistaken log.
- **Look back without guessing.** Review what you recorded in History and see patterns in Trends. Add an optional reflection to a dose.
- **Keep tabs on supplies.** Track quantities and set reminders. Use widgets or log from a paired Apple Watch.
- **Keep your records private.** Core tracking works offline, with no As Needed account or ads. Optional tips and subscriptions support development without unlocking tracking features. [Privacy policy](PRIVACY.md)

## A closer look at the 1.3 beta

| Change | What it means |
| --- | --- |
| **Dose Step for each medication** | Set how much + and − change the amount on iPhone or iPad. Choose 0.5, 1, 2, or enter a value like 0.25. Existing medications keep the familiar 0.5 step unless already configured; new medications use the app default, initially 1. Change it from Log Dose or Edit Medication. |
| **A picker that fits the list** | Short medication lists open in a compact sheet. Long lists open at full height and scroll, with search still available. |
| **Clearer dose warnings** | Log Dose can flag a saved per-dose maximum, a minimum interval, or a rolling 24-hour limit. See one warning up front and jump to the full list if more apply. |
| **Easier-to-read amounts** | History and Trends use readable numbers and common fractions where available. Display formatting does not change the precision of your stored doses. |
| **Demo Mode** | Hide medication names, notes, and reflections in the iPhone and iPad app when showing someone the interface. It doesn’t change your saved data or hide it in exports, notifications, widgets, or the Watch app. |

[See 1.3 beta screenshots, including dark appearance and larger text](Design/AppStoreConnect/1.3.0/README.md#screenshots)

Tracking and reminders reflect the information you enter. Warnings compare recorded doses against your own saved limits; they aren’t medical advice or a recommendation to take a dose. Follow your prescription and care team’s instructions. [Medical disclaimer](DISCLAIMER.md)

Records live in local app storage. Optional features such as medication lookup and support purchases use network services; if you choose a cloud-backed folder for backups, its provider may upload those files. [Privacy](PRIVACY.md) · [Security](SECURITY.md)

## Build from source

Use a supported Xcode installation and an iOS 26 or newer simulator runtime.

```bash
git clone https://github.com/dan-hart/AsNeeded.git
cd AsNeeded
git switch --track origin/task/1.3.0
./scripts/install-hooks.sh
python3 scripts/doctor.py
./scripts/dev-build.sh
```

Or open `AsNeeded.xcodeproj`, choose the **AsNeeded** scheme and a simulator, and run from Xcode. See the [contributor guide](CONTRIBUTING.md) for setup, tests, and device signing.

[Repository map](docs/README.md) · [Business rules and regression coverage](BUSINESS_RULES.md) · [Architecture](docs/architecture.md) · [Design assets](Design/README.md)

As Needed is licensed under [GPL-3.0](LICENSE.txt).
