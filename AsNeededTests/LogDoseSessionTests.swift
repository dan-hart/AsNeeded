import ANModelKit
@testable import AsNeeded
import Foundation
import Testing

@MainActor
struct LogDoseSessionTests {
	@Test("Dose preview follows amount, unit, and selected time")
	func dosePreview() {
		let locale = Locale(identifier: "en_US")
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let draft = LogDoseView.Draft(
			medication: ANMedicationConcept(clinicalName: "Example", prescribedUnit: .milligram, prescribedDoseAmount: 1),
			at: now
		)

		#expect(draft.previewText(at: now, calendar: calendar, locale: locale) == "1 mg · now")

		draft.amount = 2
		draft.selectQuickTime(label: "15 min ago", secondsAgo: 900, at: now)
		#expect(draft.previewText(at: now, calendar: calendar, locale: locale) == "2 mg · 15 minutes ago")
		draft.selectDate(now.addingTimeInterval(-7_200))
		#expect(draft.previewText(at: now, calendar: calendar, locale: locale) == "2 mg · 2 hours ago")

		draft.amount = 1
		draft.selectedUnit = .bowl
		let yesterday = now.addingTimeInterval(-86_400)
		let yesterdayAtNoon = calendar.startOfDay(for: yesterday).addingTimeInterval(43_200)
		draft.selectDate(yesterdayAtNoon)
		#expect(draft.previewText(at: now, calendar: calendar, locale: locale) == "1 bowl · yesterday at noon")

		draft.selectDate(now.addingTimeInterval(60))
		#expect(draft.previewText(at: now, calendar: calendar, locale: locale)?.hasPrefix("1 bowl · today at ") == true)
	}

	@Test("Dose preview handles invalid and very small amounts")
	func dosePreviewAmountBounds() {
		let locale = Locale(identifier: "en_US")
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let draft = LogDoseView.Draft(
			medication: ANMedicationConcept(clinicalName: "Example", prescribedUnit: .milligram, prescribedDoseAmount: 0.001),
			at: now
		)

		#expect(draft.previewText(at: now, locale: locale) == "<0.1 mg · now")
		draft.amount = 0
		#expect(draft.previewText(at: now, locale: locale) == nil)
		draft.amount = .infinity
		#expect(draft.previewText(at: now, locale: locale) == nil)
	}

	@Test("The summary shows both amounts in either entry mode")
	func convertedDosePreview() throws {
		let conversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .tablet, prescribedDoseAmount: 1,
			friendlyDoseConversion: conversion)
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let locale = Locale(identifier: "en_US")
		let draft = LogDoseView.Draft(medication: medication, at: now)

		#expect(draft.displayMode == .friendly)
		#expect(draft.previewText(at: now, locale: locale, showsConversion: true) == "1 pill (500 mg) · now")

		draft.displayMode = .measured
		#expect(draft.previewText(at: now, locale: locale, showsConversion: true) == "1 pill (500 mg) · now")
		#expect(draft.amount == 1)
		#expect(draft.selectedUnit == .tablet)
		#expect(draft.previewText(at: now, locale: locale, displayUnit: .unit) == "1 unit · now")
	}

	@Test("The dose summary uses a friendly fraction in either entry mode")
	func fractionalDosePreview() throws {
		let conversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .cup, measuredAmount: 30, measuredUnit: .milliliter))
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .milliliter, prescribedDoseAmount: 20,
			friendlyDoseConversion: conversion)
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let locale = Locale(identifier: "en_US")
		let draft = LogDoseView.Draft(medication: medication, at: now)

		#expect(draft.displayMode == .friendly)
		#expect(draft.previewText(at: now, locale: locale, showsConversion: true) == "2/3 cups (20 mL) · now")
		draft.displayMode = .measured
		#expect(draft.previewText(at: now, locale: locale, showsConversion: true) == "2/3 cups (20 mL) · now")
		#expect(draft.amount == 20)
		#expect(draft.previewText(at: now, locale: locale, displayUnit: .unit) == "20 units · now")
	}

	@Test("Log Dose steps by one by default and preserves typed fractions")
	func defaultDoseStepping() {
		let draft = LogDoseView.Draft(
			medication: ANMedicationConcept(clinicalName: "Example", prescribedUnit: .tablet, prescribedDoseAmount: 2)
		)
		#expect(draft.steppedAmount(in: .increase, usesFriendlyUnit: false) == 3)
		#expect(draft.steppedAmount(in: .decrease, usesFriendlyUnit: false) == 1)
		draft.amount = 1.5
		#expect(draft.steppedAmount(in: .increase, usesFriendlyUnit: false) == 2.5)
		#expect(draft.steppedAmount(in: .decrease, usesFriendlyUnit: false) == 0.5)
		draft.amount = 1
		#expect(draft.steppedAmount(in: .decrease, usesFriendlyUnit: false) == nil)
		draft.amount = 99.5
		#expect(draft.steppedAmount(in: .increase, usesFriendlyUnit: false) == nil)
	}

	@Test("Log Dose step settings inherit, override, validate and round-trip")
	func doseStepSettings() {
		let medication = UUID()
		let otherMedication = UUID()
		var preferences = DoseStepPreferences()
		#expect(preferences.step(for: medication) == 1)
		preferences.setFallback(2)
		preferences.setOverride(0.25, for: medication)
		preferences.setFallback(.infinity)
		preferences.setOverride(-0.5, for: medication)
		#expect(preferences.step(for: medication) == 0.25)
		#expect(preferences.step(for: otherMedication) == 2)
		#expect(DoseStepPreferences(rawValue: preferences.rawValue) == preferences)
		#expect(DoseStepPreferences(rawValue: "broken") == nil)
		preferences.setFallback(0.5)
		#expect(preferences.step(for: medication) == 0.25)
		preferences.setOverride(nil, for: medication)
		#expect(preferences.step(for: medication) == 0.5)
		#expect(DoseAmountInput.value(from: "0,25", locale: Locale(identifier: "de_DE")) == 0.25)
		#expect(UserDefaultsKeys.keysToRemove.contains(UserDefaultsKeys.doseStepPreferences))
		#expect(UserDefaultsKeys.keysToNeverExport.contains(UserDefaultsKeys.doseStepPreferences))
	}

	@Test("Upgrade seeds half steps for existing medications once, preserving explicit choices")
	func legacyStepMigration() throws {
		let suite = "asneeded.dose-step-upgrade." + UUID().uuidString
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let existing = UUID()
		let preconfigured = UUID()
		let new = UUID()
		var stored = DoseStepPreferences()
		stored.setOverride(0.25, for: preconfigured)
		defaults.set(stored.rawValue, forKey: UserDefaultsKeys.doseStepPreferences)

		DoseStepPreferences.seedLegacySteps(for: [existing, preconfigured], defaults: defaults)
		let seededRaw = try #require(defaults.string(forKey: UserDefaultsKeys.doseStepPreferences))
		var seeded = try #require(DoseStepPreferences(rawValue: seededRaw))
		#expect(seeded.step(for: existing) == 0.5)
		#expect(seeded.step(for: preconfigured) == 0.25)
		#expect(seeded.step(for: new) == 1)

		seeded.setOverride(nil, for: existing)
		seeded.setFallback(2)
		defaults.set(seeded.rawValue, forKey: UserDefaultsKeys.doseStepPreferences)
		DoseStepPreferences.seedLegacySteps(for: [existing, preconfigured, new], defaults: defaults)
		#expect(defaults.string(forKey: UserDefaultsKeys.doseStepPreferences) == seeded.rawValue)
		#expect(seeded.step(for: existing) == 2)
	}

	@Test("An empty first launch leaves newly added medications on the app default")
	func freshStepMigration() throws {
		let suite = "asneeded.dose-step-fresh." + UUID().uuidString
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		DoseStepPreferences.seedLegacySteps(for: [], defaults: defaults)
		let new = UUID()
		DoseStepPreferences.seedLegacySteps(for: [new], defaults: defaults)
		let rawValue = try #require(defaults.string(forKey: UserDefaultsKeys.doseStepPreferences))
		let preferences = try #require(DoseStepPreferences(rawValue: rawValue))
		#expect(preferences.override(for: new) == nil)
		#expect(preferences.step(for: new) == 1)
		#expect(!UserDefaultsKeys.keysToRemove.contains(UserDefaultsKeys.didSeedLegacyDoseSteps))
		#expect(UserDefaultsKeys.keysToNeverExport.contains(UserDefaultsKeys.hasSeenDoseStepTip))
	}

	@Test("Sub-unit steps remain exact and work in both dose presentations")
	func customDoseStepping() throws {
		let draft = LogDoseView.Draft(
			medication: ANMedicationConcept(clinicalName: "Example", prescribedUnit: .tablet, prescribedDoseAmount: 0.2)
		)
		#expect(draft.steppedAmount(in: .increase, increment: 0.1, usesFriendlyUnit: false) == 0.3)
		#expect(draft.steppedAmount(in: .increase, increment: .nan, usesFriendlyUnit: false) == nil)
		let conversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram))
		let converted = LogDoseView.Draft(medication: ANMedicationConcept(
			clinicalName: "Example", prescribedUnit: .milligram, prescribedDoseAmount: 500,
			friendlyDoseConversion: conversion
		))
		#expect(converted.steppedAmount(in: .increase, increment: 0.25, usesFriendlyUnit: true) == 625)
		converted.displayMode = .measured
		#expect(converted.steppedAmount(in: .decrease, increment: 0.25, usesFriendlyUnit: true) == 375)
	}

	@Test("A fine step keeps its exact active dose preview without changing normal rounding")
	func preciseDraftPreview() throws {
		let locale = Locale(identifier: "en_US")
		let now = Date(timeIntervalSince1970: 1_700_582_400)
		let draft = LogDoseView.Draft(medication: ANMedicationConcept(
			clinicalName: "Example", prescribedUnit: .tablet, prescribedDoseAmount: 1.25
		))
		#expect(DoseStepPreferences.needsExactDraft(0.25))
		#expect(!DoseStepPreferences.needsExactDraft(0.5))
		#expect(draft.previewText(at: now, locale: locale, exactDraft: true) == "1.25 tablets · now")
		#expect(draft.previewText(at: now, locale: locale) == "1.3 tablets · now")
		let conversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .cup, measuredAmount: 1, measuredUnit: .milliliter
		))
		let converted = LogDoseView.Draft(medication: ANMedicationConcept(
			clinicalName: "Example", prescribedUnit: .milliliter, prescribedDoseAmount: 1.25,
			friendlyDoseConversion: conversion
		))
		#expect(converted.previewText(at: now, locale: locale, showsConversion: true, exactDraft: true)
			== "1 1/4 cups (1.25 mL) · now")
	}

	@Test("Converted dose steppers work above the legacy amount ceiling")
	func convertedDoseStepping() throws {
		let conversion = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram))
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .milligram, prescribedDoseAmount: 500,
			friendlyDoseConversion: conversion)
		let draft = LogDoseView.Draft(medication: medication)

		#expect(draft.steppedAmount(in: .increase, increment: 0.5, usesFriendlyUnit: true) == 750)
		draft.displayMode = .measured
		#expect(draft.steppedAmount(in: .decrease, increment: 0.5, usesFriendlyUnit: true) == 250)
		#expect(draft.steppedAmount(in: .increase, increment: 0.5, usesFriendlyUnit: false) == nil)

		draft.amount = 250
		#expect(draft.steppedAmount(in: .decrease, increment: 0.5, usesFriendlyUnit: true) == nil)
		draft.amount = 0
		#expect(draft.steppedAmount(in: .increase, increment: 0.5, usesFriendlyUnit: true) == 250)
	}

	@Test("A rehosted dose form retains inputs and its in-flight save guard")
	func retainedDoseDraft() {
		let medication = ANMedicationConcept(clinicalName: "Example", prescribedUnit: .tablet, prescribedDoseAmount: 0.5)
		let session = LogDoseView.Session()
		let draft = session.draft(for: medication)
		#expect(draft.amount == 0.5)
		#expect(draft.selectedUnit == .tablet)
		draft.amount = 1.5
		draft.reason = "Demo reason"
		draft.note = "Demo note"
		draft.selectedDate = Date(timeIntervalSince1970: 1_700_000_000)
		draft.symptomSeverityBefore = 3
		draft.symptomSeverityAfter = 2
		draft.effectiveness = 4
		draft.sideEffectsText = "Synthetic effect"
		draft.isLogging = true
		let rehosted = session.draft(for: medication)
		#expect(rehosted === draft)
		#expect(rehosted.amount == 1.5)
		#expect(rehosted.reason == "Demo reason")
		#expect(rehosted.note == "Demo note")
		#expect(rehosted.selectedDate == Date(timeIntervalSince1970: 1_700_000_000))
		#expect(rehosted.symptomSeverityBefore == 3)
		#expect(rehosted.symptomSeverityAfter == 2)
		#expect(rehosted.effectiveness == 4)
		#expect(rehosted.sideEffectsText == "Synthetic effect")
		#expect(rehosted.isLogging)
	}

	@Test("Finishing a dose form or choosing another medication starts fresh")
	func freshDoseDraft() {
		let first = ANMedicationConcept(clinicalName: "First example")
		let second = ANMedicationConcept(clinicalName: "Second example")
		let session = LogDoseView.Session()
		let previous = session.draft(for: first)
		previous.reason = "Previous reason"
		session.reset()
		let next = session.draft(for: first)
		#expect(next !== previous)
		#expect(next.reason.isEmpty)
		#expect(!next.isLogging)
		let different = session.draft(for: second)
		#expect(different !== next)
		#expect(different.note.isEmpty)
	}
}
