# AsNeeded design

AsNeeded helps people record as-needed medication, review what they took, and manage reminders and refills. The interface should feel calm, clear, and familiar. Put the medication name, amount, unit, and next action first. Use warm everyday language and direct wording for medication limits, errors, permissions, and data replacement.

Use this guide for visual and interaction decisions. The [rule-loading index](ai-rules/rule-loading.md) points to the relevant implementation and review rules. [Business rules](BUSINESS_RULES.md) define behavior, and [design sources](Design/README.md) index editable artwork and release assets. See [AGENTS.md](AGENTS.md#release-scope) for release scope.

## Colors and typography

- Use the adaptive `.accent` for app actions and navigation tint. Use a medication's chosen color and symbol to help identify it alongside its name. For filled medication actions, use the existing foreground policy and check standard and increased contrast. Convey warnings and status with words or meaningful symbols as well as color. [App accent asset](AsNeeded/Assets.xcassets/AccentColor.colorset/Contents.json) · [Medication palette](AsNeeded/Extensions/MedicationColors.swift) · [Contrast helpers](AsNeeded/Extensions/Color+Contrast.swift)
- Add Medication [suggests an appearance](AsNeeded/Features/Medication/MedicationAppearanceSuggestion.swift) once per draft. Choose randomly from unused symbols and favor palette colors whose hues are far from the nearest existing hue. Count archived medications and automatic symbols too. When a set runs out, reuse its least-used options. Keep user overrides and existing medications unchanged. [Appearance tests](AsNeededTests/MedicationAppearanceSuggestionTests.swift)
- Use semantic text styles with `.customFont()` and `@Environment(\.fontFamily)` in app views. Preserve the system font, Atkinson Hyperlegible, and OpenDyslexic choices. Use `.customNavigationTitle(...)` for app navigation titles and `.noTruncate()` where a critical medication name needs to wrap. Keep localized amounts and units legible at accessibility text sizes. [Font choices](AsNeeded/Constants/FontFamily.swift) · [Font and title helpers](AsNeeded/Extensions/Font+CustomFonts.swift) · [Wrapping helper](AsNeeded/Extensions/View+NoTruncate.swift)
- Use SF Symbols for familiar actions. In iOS views use `Image(systemSymbol:)` from SFSafeSymbols. Follow the native Watch target's symbol conventions. Give icon-only controls descriptive accessibility labels.

## Layout and surfaces

- Build on the native Medication, History, Trends, and Settings tabs. Use familiar SwiftUI navigation, sheets, and semantic toolbar placements. Keep one primary action per sheet. For an important action in a scrolling form, use the established bottom action area and check that the keyboard and safe areas leave it reachable. [Tab layout](AsNeeded/Views/ContentView.swift) · [Medication editor](AsNeeded/Features/Medication/MedicationEditView.swift)
- Group medication and form content on opaque adaptive surfaces. The existing `.glassCard()` helper renders an opaque grouped card. Use system-rendered material for navigation and controls, following the toolbar, sheet, and fallback guidance in [Liquid Glass](docs/LIQUID_GLASS.md). [Card helper](AsNeeded/Views/Components/GlassCardModifier.swift)
- Let cards and rows grow with their content. Keep actions reachable in compact and wide layouts, with large text and long localized strings. Use motion to clarify a state change and honor Reduce Motion.

## Shared components

Look in [shared SwiftUI components](AsNeeded/Views/Components) before introducing a pattern.

| Use case | Existing examples |
| --- | --- |
| Medication identity and actions | [Medication row](AsNeeded/Views/Components/MedicationRowComponent.swift) · [Appearance picker](AsNeeded/Views/Components/MedicationAppearancePickerComponent.swift) |
| Dose entry and confirmation | [Floating Log Dose button](AsNeeded/Views/Components/FloatingLogDoseButton.swift) · [Medication picker](AsNeeded/Views/Components/LogDosePickerSheet.swift) · [Dose form](AsNeeded/Features/Medication/LogDoseView.swift) · [Confirmation and Undo](AsNeeded/Views/Components/QuickLogToastView.swift) |
| Loading and date selection | [Medication loading rows](AsNeeded/Views/Components/MedicationLoadingRows.swift) · [Date range sheet](AsNeeded/Views/Components/MedicationDateRangeSheet.swift) |
| Glanceable surfaces | [Watch dose form](<WristAsNeeded Watch App/DoseLoggerView.swift>) · [Widget views](AsNeededWidget/WidgetExperienceViews.swift) |

## Dose logging and feedback

Keep Log Dose easy to find. Show Add Medication once on an empty list. Give each active card a full-width Log Dose button that opens review, with the last recorded amount and time above it. Use the standard opaque card with a compact identity header. Group the last dose and remaining supply; put Dose Check beside the next-dose subtitle at standard text sizes and stack the content at larger sizes. Show recorded dose timestamps as relative by default. Style recorded and calculated dose times as secondary captions, with no underline or accent tint. Tap for the exact local date and time, and tap again to return. Keep the control accessible with a 44-point minimum target and a hint that describes the next action. Keep the floating picker on Medication and History. On Medication, hide it in edit mode or when there are no active medications. In Trends, default to all-medication Insights and keep Chart a tap away. Both use the same calendar presets and custom range. Compare logging frequency and timing rather than replaying History. Fall back to the chart when a frequency comparison is not supported. In the detailed single-medication views, group entries by date and offer daily bars when the [recorded days and units](BUSINESS_RULES.md#date-001) support a comparison. The floating button only opens the picker. Preserve [Quick Log](BUSINESS_RULES.md#dose-008) on eligible medication cards and picker rows, where the target is visible. Pair the half-second hold with a named accessibility action. Keep the selected medication, quantity, and unit clear in the dose form. Place actionable validation near the affected field and frame optional limits as the person's saved instructions evaluated against recorded history. [Saved guidance rules](BUSINESS_RULES.md#guidance-001)

Distinguish loading, empty, missing setup, denied permission, error, and success when the flow can encounter those states. Use plain language about what happened and what the person can do next. Show confirmation and Undo for the committed event. On Watch, distinguish a queued transfer from a save acknowledged by the phone. Keep widget names and actions within their configured visibility and space, and use widget links to open the appropriate in-app review or form. [Recording and Undo](BUSINESS_RULES.md#dose-003) · [Watch saves](BUSINESS_RULES.md#watch-001) · [Widget behavior](BUSINESS_RULES.md#widget-001)

## Design review

Use [synthetic medication data](docs/maintenance/demo-data/README.md). For the affected flow, inspect rendered screens in light and dark appearance, with large Dynamic Type and long localized names and units. Check VoiceOver labels, reading order, and reachable actions. Check Increase Contrast, Reduce Motion, right-to-left layout, and Watch or widget constraints when relevant. Record the device, runtime, and build for visual claims and identify any checks still pending. [Design and accessibility rules](ai-rules/design-accessibility.md) · [Contributor verification](CONTRIBUTING.md#verify)
