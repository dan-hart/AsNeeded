import ANModelKit
import Foundation
import Testing
@testable import AsNeeded

struct FriendlyDoseConversionTests {
	@Test("Friendly and measured decimal display rounds repeating averages")
	func repeatingAveragePresentation() throws {
		let mapping = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .cup, measuredAmount: 12, measuredUnit: .milliliter))
		let locale = Locale(identifier: "en_US")
		let average = 5.0 / 3.0
		#expect(FriendlyDoseConversionService.text(average, mode: .friendly, using: mapping, locale: locale) == "1.7 cups")
		#expect(FriendlyDoseConversionService.text(average, mode: .measured, using: mapping, locale: locale) == "1.7 mL")
		#expect(FriendlyDoseConversionService.compactFriendlyText(0.25, using: mapping, locale: locale) == "1/4 cups")
	}

	@Test func equivalentFriendlyAndMeasuredInputsUseExistingStockUnit() throws {
		let mapping = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let friendly = FriendlyDoseConversionService.dose(0.5, mode: .friendly, using: mapping, storedUnit: .tablet)
		let measured = FriendlyDoseConversionService.dose(250, mode: .measured, using: mapping, storedUnit: .tablet)
		#expect(friendly?.amount == 0.5)
		#expect(friendly?.amount == measured?.amount)
		#expect(friendly?.unit == measured?.unit)
	}

	@Test func projectsMeasuredAmountsWithinOneDimension() throws {
		let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: .cup, measuredAmount: 30, measuredUnit: .milliliter))
		let dose = ANDoseConcept(amount: 0.060, unit: .liter)
		#expect(FriendlyDoseConversionService.amount(for: dose, mode: .friendly, using: mapping) == 2)
		#expect(FriendlyDoseConversionService.amount(for: dose, mode: .measured, using: mapping) == 60)
		#expect(FriendlyDoseConversionService.amount(for: .init(amount: 60, unit: .gram), mode: .friendly, using: mapping) == nil)
	}

	@Test func neverInfersDropEquivalence() throws {
		let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: .drop, measuredAmount: 1, measuredUnit: .milliliter))
		#expect(FriendlyDoseConversionService.amount(for: .init(amount: 3, unit: .drop), mode: .friendly, using: mapping) == nil)
	}

	@Test func preservesRecordedValueAcrossStrengthChanges() throws {
		let original = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let replacement = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 250, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let dose = ANDoseConcept(amount: 1, unit: .tablet)
		#expect(FriendlyDoseConversionService.amount(for: dose, mode: .measured, using: original) == 500)
		#expect(FriendlyDoseConversionService.amount(for: dose, mode: .measured, using: replacement) == 250)
	}
}

extension FriendlyDoseConversionTests {
	@Test func legacyRecordAndStockKeepTheirExistingUnits() throws {
		let medication = ANMedicationConcept(clinicalName: "Fixture", quantity: 12, prescribedUnit: .tablet)
		let dose = ANDoseConcept(amount: 2, unit: .tablet)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: dose, date: .now)
		var snapshot = MedicationPersistenceSnapshot(medications: [medication], events: [])
		try snapshot.recordDose(event)
		#expect(snapshot.events.first?.dose == dose)
		#expect(snapshot.events.first?.friendlyDoseConversion == nil)
		#expect(snapshot.medications.first?.quantity == 10)
		snapshot.deleteEvents(ids: [event.id])
		#expect(snapshot.medications.first?.quantity == 12)
	}

	@Test func staleConversionDoesNotRecordOrDebitStock() throws {
		let previous = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram, linkedCountUnit: .tablet))
		let current = try #require(ANFriendlyDoseConversion(
			friendlyUnit: .pill, measuredAmount: 250, measuredUnit: .milligram, linkedCountUnit: .tablet))
		var medication = ANMedicationConcept(clinicalName: "Fixture", quantity: 12, prescribedUnit: .tablet)
		medication.friendlyDoseConversion = previous
		let dose = ANDoseConcept(amount: 1, unit: .tablet)
		let event = ANEventConcept(eventType: .doseTaken, medication: medication, dose: dose, date: .now,
			friendlyDoseConversion: previous)
		var snapshot = MedicationPersistenceSnapshot(medications: [medication], events: [])
		try snapshot.recordDose(event)
		medication.friendlyDoseConversion = current
		medication.quantity = snapshot.medications[0].quantity
		snapshot.replaceMedication(medication, at: 0)
		try snapshot.recordDose(event)
		let stale = ANEventConcept(eventType: .doseTaken, medication: medication, dose: dose, date: .now,
			friendlyDoseConversion: previous)
		do {
			try snapshot.recordDose(stale)
			Issue.record("A stale conversion was accepted")
		} catch PersistenceTransactionError.conversionChanged {}
		#expect(snapshot.events.count == 1)
		#expect(snapshot.events.first?.friendlyDoseConversion == previous)
		#expect(snapshot.medications.first?.quantity == 11)
	}

	@Test func explicitConversionRequiresTheCurrentStockUnit() throws {
		let conversion = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 500, measuredUnit: .milligram))
		let medication = ANMedicationConcept(clinicalName: "Fixture", quantity: 15, prescribedUnit: .gram,
			friendlyDoseConversion: conversion)
		var snapshot = MedicationPersistenceSnapshot(medications: [medication], events: [])
		let stale = ANEventConcept(eventType: .doseTaken, medication: medication,
			dose: .init(amount: 500, unit: .milligram), date: .now, friendlyDoseConversion: conversion)
		do {
			try snapshot.recordDose(stale)
			Issue.record("Accepted a converted dose with an outdated stock unit")
		} catch PersistenceTransactionError.conversionChanged {}
		#expect(snapshot.events.isEmpty)
		#expect(snapshot.medications.first?.quantity == 15)
		var current = stale
		current.dose = .init(amount: 0.5, unit: .gram)
		try snapshot.recordDose(current)
		#expect(snapshot.medications.first?.quantity == 14.5)
	}

	@Test func friendlyAmountLabelsAndSummariesFollowTheQuantity() throws {
		let locale = Locale(identifier: "en_US")
		let forms: [(ANFriendlyDoseConversion.FriendlyUnit, String, String)] = [
			(.pill, "pill", "pills"), (.capsule, "capsule", "capsules"), (.cup, "cup", "cups"),
			(.shot, "shot", "shots"), (.puff, "puff", "puffs"), (.patch, "patch", "patches"),
			(.drop, "drop", "drops"), (.spray, "spray", "sprays"), (.scoop, "scoop", "scoops"),
			(.application, "application", "applications"),
		]
		#expect(Set(forms.map { $0.0 }).union([.custom]) == Set(ANFriendlyDoseConversion.FriendlyUnit.allCases))
		for (unit, singular, plural) in forms {
			let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: unit, measuredAmount: 30, measuredUnit: .milliliter))
			for (amount, quantity, name) in [(0.0, "0", plural), (0.5, "0.5", plural), (1, "1", singular), (1.5, "1.5", plural), (2, "2", plural)] {
				#expect(FriendlyDoseConversionService.friendlyName(for: mapping, amount: amount, locale: locale) == name)
				#expect(FriendlyDoseConversionService.text(amount, mode: .friendly, using: mapping, locale: locale) == "\(quantity) \(name)")
			}
		}
	}

	@Test func customCountLabelsUseTheSavedForms() throws {
		let locale = Locale(identifier: "en_US")
		let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: .custom, customSingular: "brush", customPlural: "brushes",
			measuredAmount: 10, measuredUnit: .milliliter))
		#expect(FriendlyDoseConversionService.friendlyName(for: mapping, amount: 1, locale: locale) == "brush")
		#expect(FriendlyDoseConversionService.friendlyName(for: mapping, amount: 2, locale: locale) == "brushes")
		#expect(FriendlyDoseConversionService.text(0.5, mode: .friendly, using: mapping, locale: locale) == "0.5 brushes")
	}

	@Test func measuredUnitSymbolsAreTheSameForOneAndTwo() throws {
		let locale = Locale(identifier: "en_US")
		for unit in ANFriendlyDoseConversion.MeasuredUnit.allCases {
			let mapping = try #require(ANFriendlyDoseConversion(friendlyUnit: .pill, measuredAmount: 1, measuredUnit: unit))
			#expect(FriendlyDoseConversionService.text(1, mode: .measured, using: mapping, locale: locale) == "1 \(unit.symbol)")
			#expect(FriendlyDoseConversionService.text(2, mode: .measured, using: mapping, locale: locale) == "2 \(unit.symbol)")
		}
	}

	@Test func historyUsesCommonFractionsAndRoundsOtherFriendlyAmounts() throws {
		let locale = Locale(identifier: "en_US")
		let cup = try #require(ANFriendlyDoseConversion(friendlyUnit: .cup, measuredAmount: 30, measuredUnit: .milliliter))
		for (amount, expected) in [
			(0.666_666_666_67, "2/3 cups"), (1.5, "1 1/2 cups"), (0.66, "0.7 cups"),
			(0.675_70, "0.7 cups"), (0.999_9, "1 cup"), (0.001, "<0.1 cups"), (2, "2 cups")
		] {
			#expect(FriendlyDoseConversionService.compactFriendlyText(amount, using: cup, locale: locale) == expected)
		}
		let custom = try #require(ANFriendlyDoseConversion(friendlyUnit: .custom, customSingular: "spoonful", customPlural: "spoonfuls",
			measuredAmount: 30, measuredUnit: .milliliter))
		#expect(FriendlyDoseConversionService.compactFriendlyText(0.75, using: custom, locale: locale) == "3/4 spoonfuls")
		#expect(FriendlyDoseConversionService.compactFriendlyText(0.675_70, using: cup, locale: Locale(identifier: "de_DE")) == "0,7 cups")
	}

	@Test func differentOunceIdentitiesNeverCrossMassAndVolume() throws {
		let ounce = try #require(ANFriendlyDoseConversion(friendlyUnit: .scoop, measuredAmount: 1, measuredUnit: .ounce))
		let fluidOunce = try #require(ANFriendlyDoseConversion(friendlyUnit: .cup, measuredAmount: 1, measuredUnit: .usFluidOunce))
		let milligrams = FriendlyDoseConversionService.dose(1, mode: .friendly, using: ounce, storedUnit: .milligram)
		let milliliters = FriendlyDoseConversionService.dose(1, mode: .friendly, using: fluidOunce, storedUnit: .milliliter)
		#expect(milligrams?.amount == 28_349.523_125)
		#expect(milliliters?.amount == 29.573_529_562_5)
		#expect(FriendlyDoseConversionService.dose(1, mode: .friendly, using: ounce, storedUnit: .milliliter) == nil)
	}
}
