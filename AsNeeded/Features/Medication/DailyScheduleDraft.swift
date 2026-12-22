import ANModelKit
import Foundation

typealias DailyPlan = ANDailyMedicationSchedule

// MARK: - Scheduled directions
struct DailyScheduleDraft {
	private var planID = UUID()
	var source = ""
	var reviewing = false
	var unit: ANUnitConcept = .milligram
	var total = Decimal.zero
	var slots: [DailyPlan.Slot] = []
	var checked: Set<UUID> = []
	var totalChecked = false

	init(plan: DailyPlan? = nil) {
		if let plan {
			planID = plan.id
			unit = plan.unit
			total = plan.dailyTotal
			slots = plan.slots
			reviewing = true
		}
	}

	var sum: Decimal { slots.reduce(0) { $0 + $1.amount } }
	var plan: DailyPlan? { DailyPlan(id: planID, unit: unit, dailyTotal: total, slots: slots) }
	var ready: Bool { totalChecked && checked == Set(slots.map(\.id)) && plan != nil }

	static func amount(_ text: String) -> Decimal? {
		guard text.wholeMatch(of: /(?:[0-9]{1,6}|[0-9]{0,6}[.,][0-9]{1,4})/) != nil,
			let amount = DoseAmountInput.decimalValue(from: text), amount > 0 else { return nil }
		return amount
	}

	// Accept only an explicit total, optionally followed by a complete list of times and amounts.
	static func parse(_ text: String) -> Self? {
		guard text.count <= 4096 else { return nil }
		let line = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
		guard let match = line.wholeMatch(of: /(?:take )?([0-9.]+) (mg|ml|tablets?|capsules?) daily(?:\. (.+?))?\.?/),
			let total = amount(String(match.1)), let unit = readUnit(match.2) else { return nil }
		var draft = Self()
		draft.source = text
		draft.total = total
		draft.unit = unit
		draft.reviewing = true
		guard let times = match.3 else { return draft }
		for item in times.split(separator: ",", omittingEmptySubsequences: false) {
			guard let row = item.wholeMatch(of: /[ ]?([0-9.]+) (mg|ml|tablets?|capsules?) at ([0-9]{1,2}):([0-5][0-9]) (am|pm)/),
				let amount = amount(String(row.1)), readUnit(row.2) == unit,
				let hour = Int(row.3), (1...12).contains(hour), let minute = Int(row.4) else { return nil }
			let time = (hour % 12 + (row.5 == "pm" ? 12 : 0)) * 60 + minute
			guard !draft.slots.contains(where: { $0.minuteOfDay == time }),
				let slot = DailyPlan.Slot(minuteOfDay: time, amount: amount) else { return nil }
			draft.slots.append(slot)
		}
		draft.slots.sort { $0.minuteOfDay < $1.minuteOfDay }
		return draft
	}

	private static func readUnit(_ token: Substring) -> ANUnitConcept? {
		switch token {
		case "mg": .milligram
		case "ml": .milliliter
		case "tablet", "tablets": .tablet
		case "capsule", "capsules": .capsule
		default: nil
		}
	}

	mutating func replace(id: UUID, with slot: DailyPlan.Slot?) {
		slots.removeAll { $0.id == id }
		checked.remove(id)
		if let slot {
			slots.append(slot)
			slots.sort { $0.minuteOfDay < $1.minuteOfDay }
		}
	}
}

extension ANDailyMedicationSchedule.Slot {
	var period: String {
		switch minuteOfDay / 60 {
		case 5..<10: String(localized: "Morning")
		case 10..<12: String(localized: "Late morning")
		case 12..<14: String(localized: "Midday")
		case 14..<17: String(localized: "Afternoon")
		case 17..<21: String(localized: "Evening")
		default: String(localized: "Night")
		}
	}

	// A fixed UTC reference keeps the time picker independent of daylight saving transitions.
	var clock: String {
		var format = Date.FormatStyle(date: .omitted, time: .shortened)
		format.timeZone = .gmt
		return Date(timeIntervalSince1970: TimeInterval(minuteOfDay * 60)).formatted(format)
	}
}

extension ANUnitConcept {
	func plannedAmount(_ amount: Decimal) -> String {
		"\(DoseAmountInput.text(for: amount)) \(localizedAbbreviation)"
	}
}
