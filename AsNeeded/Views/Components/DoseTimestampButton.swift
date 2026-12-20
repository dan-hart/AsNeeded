import SwiftUI

/// Changes only the presentation of an already-recorded timestamp.
struct DoseTimestampButton: View {
	let date: Date
	var includesLastTakenLabel = false

	@Environment(\.calendar) private var calendar
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.locale) private var locale
	@Environment(\.timeZone) private var timeZone
	@State private var showsExactTime = false

	var body: some View {
		Button {
			showsExactTime.toggle()
		} label: {
			Group {
				if showsExactTime {
					label(date.formatted(Date.FormatStyle(
						date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone
					)))
				} else {
					TimelineView(.everyMinute) { context in
						let localCalendar = calendarWithTimeZone
						let timestamp = date.doseRelativeTimestamp(now: context.date, calendar: localCalendar, locale: locale)
						label(timestamp)
					}
				}
			}
			.font(.customFont(fontFamily, style: .subheadline))
			.foregroundStyle(Color.accent)
			.multilineTextAlignment(.leading)
			.fixedSize(horizontal: false, vertical: true)
			.frame(minWidth: 44, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityHint(showsExactTime ? Text("Show relative time") : Text("Show exact date and time"))
	}

	private var calendarWithTimeZone: Calendar {
		var calendar = calendar
		calendar.timeZone = timeZone
		return calendar
	}

	private func label(_ timestamp: String) -> Text {
		(includesLastTakenLabel ? Text("Last taken \(timestamp)") : Text(verbatim: timestamp))
			.underline()
	}
}
