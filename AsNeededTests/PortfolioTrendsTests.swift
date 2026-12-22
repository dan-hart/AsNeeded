import Foundation
import Testing
@testable import AsNeeded

@Suite("All-medication trends")
struct PortfolioTrendsTests {
	private var calendar: Calendar {
		var c = Calendar(identifier: .gregorian)
		c.timeZone = TimeZone(identifier: "America/Chicago") ?? .gmt
		return c
	}
	private func date(_ day: Int, _ hour: Int = 12) throws -> Date {
		try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
	}
	private func range(_ start: Int, _ end: Int) throws -> TrendsDateRange {
		try #require(TrendsDateRange(start: date(start), end: date(end), calendar: calendar, now: date(21)))
	}
	private func logs(_ id: UUID, _ days: [Int], hour: Int = 12) throws -> [PortfolioTrends.Log] {
		try days.map { day in .init(medicationID: id, date: try date(day, hour)) }
	}

	@Test("An empty half and a cluster on one date do not qualify")
	func insufficientEvidence() throws {
		let a = UUID(), b = UUID()
		let series = PortfolioTrends(logs: try logs(a,[14,15,16,17]) + logs(b,[2,2,2,2,12,13,14]),
			range: try range(1, 20), calendar: calendar)
		#expect(series.comparisons.isEmpty)
		#expect(series.total == 11)
	}

	@Test("Equal complete-day periods keep raw frequency and ignore one middle day")
	func comparableHalves() throws {
		let a = UUID(), b = UUID(), c = UUID()
		let result = PortfolioTrends(logs: try logs(a,[1,3,5,6,7,8,9,10,11,12]) +
			logs(b,[1,2,2,3,3,7,10]) + logs(c,[2,4,7,8,9]),
			range: try range(1,11), calendar: calendar)
		#expect(result.halfDays == 5)
		#expect(result.skipsMiddleDay)
		#expect(result.comparisons[a] == .init(earlier: 3, later: 5, direction: .more))
		#expect(result.comparisons[b] == .init(earlier: 5, later: 2, direction: .less))
		#expect(result.comparisons[c] == .init(earlier: 2, later: 3, direction: .steady))
		#expect(result.total == 21)
	}

	@Test("Time-of-day uses local boundaries and does not claim tied periods")
	func timing() throws {
		let a = UUID()
		let result = PortfolioTrends(logs: try logs(a,[7,8,9], hour: 18) + logs(a,[7], hour: 5) + logs(a,[8], hour: 6)
			+ logs(a,[9], hour: 12) + logs(a,[11], hour: 18), range: try range(7,10), calendar: calendar)
		let clock = try #require(result.timing[a])
		#expect(clock.counts == [1,1,1,3])
		#expect(clock.peak == 3)
		#expect(result.total == 6)
		#expect(result.chart.reduce(0) { $0 + $1.count } == 6)
		let tied = PortfolioTrends(logs: try logs(a,[7,8], hour: 18) + logs(a,[9,10], hour: 6),
			range: try range(7,10), calendar: calendar)
		#expect(tied.timing[a]?.peak == nil)
	}
}
