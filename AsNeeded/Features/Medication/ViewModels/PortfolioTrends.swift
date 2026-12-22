import Foundation

/// Describes recorded activity only. Counts never combine dosage quantities or imply adherence.
struct PortfolioTrends {
	struct Log {
		let medicationID: UUID
		let date: Date
	}

	enum Direction: Equatable, Hashable, Sendable { case more, less, steady }
	struct Comparison: Equatable {
		let earlier: Int
		let later: Int
		let direction: Direction
	}

	struct Timing {
		let counts: [Int]
		var total: Int { counts.reduce(0, +) }
		var peak: Int? {
			guard let maximum = counts.max(), maximum * 2 >= total,
				counts.filter({ $0 == maximum }).count == 1 else { return nil }
			return counts.firstIndex(of: maximum)
		}
	}

	struct Bar: Identifiable {
		struct ID: Hashable {
			let medicationID: UUID
			let bucket: Int
		}
		let id: ID
		let date: Date
		let count: Int
	}

	private struct Counter {
		var earlier = 0
		var later = 0
		var earlierDays: Set<Int> = []
		var laterDays: Set<Int> = []
		var loggedDays: Set<Int> = []
		var timing = [0, 0, 0, 0]
	}

	let comparisons: [UUID: Comparison]
	let timing: [UUID: Timing]
	let chart: [Bar]
	let total: Int
	let halfDays: Int
	let skipsMiddleDay: Bool
	let bucketDays: Int
	let endExclusive: Date

	init(logs: [Log], range: TrendsDateRange, calendar: Calendar) {
		let days = range.dayCount(calendar: calendar)
		let half = days / 2
		let bucketWidth = days <= 31 ? 1 : days <= 100 ? 7 : max(7, (days + 25) / 26)
		let endExclusive = calendar.date(byAdding: .day, value: 1, to: range.end) ?? range.end
		self.halfDays = half
		self.skipsMiddleDay = !days.isMultiple(of: 2)
		self.bucketDays = bucketWidth
		self.endExclusive = endExclusive

		var rows: [UUID: Counter] = [:]
		var barCounts: [Bar.ID: Int] = [:]
		var dayIndices: [Date: Int] = [:]
		for log in logs where log.date >= range.start && log.date < endExclusive {
			let date = calendar.startOfDay(for: log.date)
			let day: Int
			if let cached = dayIndices[date] {
				day = cached
			} else {
				guard let offset = calendar.dateComponents([.day], from: range.start, to: date).day else { continue }
				day = offset
				dayIndices[date] = offset
			}
			let hourIndex = calendar.component(.hour, from: log.date) / 6
			guard (0..<4).contains(hourIndex) else { continue }
			rows[log.medicationID, default: Counter()].timing[hourIndex] += 1
			rows[log.medicationID, default: Counter()].loggedDays.insert(day)
			if day < half {
				rows[log.medicationID, default: Counter()].earlier += 1
				rows[log.medicationID, default: Counter()].earlierDays.insert(day)
			} else if day >= days - half {
				rows[log.medicationID, default: Counter()].later += 1
				rows[log.medicationID, default: Counter()].laterDays.insert(day)
			}
			barCounts[.init(medicationID: log.medicationID, bucket: day / bucketWidth), default: 0] += 1
		}
		comparisons = rows.compactMapValues { row in
			guard row.earlierDays.count >= 2, row.laterDays.count >= 2 else { return nil }
			let difference = row.later - row.earlier
			let meaningful = abs(difference) >= 2 && Double(abs(difference)) / Double(row.earlier) >= 0.20
			return Comparison(earlier: row.earlier, later: row.later, direction: meaningful ? (difference > 0 ? .more : .less) : .steady)
		}
		timing = rows.compactMapValues { row in
			guard row.loggedDays.count >= 3 else { return nil }
			return Timing(counts: row.timing)
		}
		chart = barCounts.compactMap { key, count in
			let offset = key.bucket * bucketWidth
			let length = min(bucketWidth, days - offset)
			guard let start = calendar.date(byAdding: .day, value: offset, to: range.start),
				let end = calendar.date(byAdding: .day, value: length, to: start) else { return nil }
			return Bar(id: key, date: start.addingTimeInterval(end.timeIntervalSince(start) / 2), count: count)
		}.sorted { lhs, rhs in
			lhs.date == rhs.date ? lhs.id.medicationID.uuidString < rhs.id.medicationID.uuidString : lhs.date < rhs.date
		}
		total = barCounts.values.reduce(0, +)
	}
}
