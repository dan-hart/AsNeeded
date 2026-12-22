import Foundation
import Testing
@testable import AsNeeded

@Suite(.tags(.date, .formatter, .unit))
struct DoseTimestampFormattingTests {
	private let now = Date(timeIntervalSince1970: 1_797_768_000)
	private let english = Locale(identifier: "en_US")

	@Test(arguments: [
		(0, "now"),
		(59, "now"),
		(60, "1 minute ago"),
		(600, "10 minutes ago"),
		(3_599, "59 minutes ago"),
		(3_600, "1 hour ago"),
		(86_399, "23 hours ago"),
		(86_400, "1 day ago"),
		(172_800, "2 days ago"),
		(1_209_600, "2 weeks ago"),
		(2_592_000, "1 month ago"),
		(31_536_000, "1 year ago"),
		(-600, "in 10 minutes"),
	])
	func usesLargestCompletedRelativeUnit(seconds: Int, expected: String) {
		let date = now.addingTimeInterval(-Double(seconds))
		#expect(date.doseRelativeTimestamp(now: now, calendar: utc, locale: english) == expected)
	}

	@Test(arguments: [(1, "in 1 minute"), (1_441, "in 25 minutes"), (1_500, "in 25 minutes")])
	func futureSavedWindowRoundsPartialMinutesUp(seconds: Int, expected: String) {
		let date = now.addingTimeInterval(Double(seconds))
		#expect(date.doseRelativeTimestamp(now: now, calendar: utc, locale: english, isFutureWindow: true) == expected)
	}

	@Test func datesAreLocalized() {
		let date = now.addingTimeInterval(-600)
		let french = Locale(identifier: "fr_FR")
		let relative = date.doseRelativeTimestamp(now: now, calendar: utc, locale: french)
		#expect(relative == "il y a 10 minutes")
	}

	private var utc: Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .gmt
		return calendar
	}
}
