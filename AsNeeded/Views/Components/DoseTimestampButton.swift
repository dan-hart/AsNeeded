import SwiftUI

/// Changes only the presentation of a recorded or calculated timestamp.
struct DoseTimestampButton: View {
	let date: Date
	var includesLastTakenLabel = false
	var context: Context = .timestamp
	var heading: Text? = nil

	enum Context {
		case timestamp
		case doseWindow
		case withinSavedLimits
		case savedWindow
	}

	@Environment(\.calendar) private var calendar
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.locale) private var locale
	@Environment(\.timeZone) private var timeZone
	@State private var showsExactTime = false

	var body: some View {
		Button {
			showsExactTime.toggle()
		} label: {
			VStack(alignment: .leading, spacing: 2) {
				if let heading {
					heading
						.font(.customFont(fontFamily, style: .subheadline, weight: .medium))
						.foregroundStyle(.primary)
				}
				timestamp
					.font(.customFont(fontFamily, style: .caption))
					.foregroundStyle(.secondary)
			}
			.multilineTextAlignment(.leading)
			.fixedSize(horizontal: false, vertical: true)
			.frame(minWidth: 44, minHeight: 44, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityHint(showsExactTime ? Text("Show relative time") : Text("Show exact date and time"))
	}

	@ViewBuilder
	private var timestamp: some View {
		if showsExactTime {
			label(date.formatted(Date.FormatStyle(
				date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone
			)))
		} else {
			TimelineView(.everyMinute) { timeline in
				label(date.doseRelativeTimestamp(
					now: timeline.date, calendar: calendarWithTimeZone, locale: locale, isFutureWindow: context != .timestamp
				))
			}
		}
	}

	private var calendarWithTimeZone: Calendar {
		var calendar = calendar
		calendar.timeZone = timeZone
		return calendar
	}

	private func label(_ timestamp: String) -> Text {
		switch context {
		case .timestamp:
			includesLastTakenLabel ? Text("Last taken \(timestamp)") : Text(verbatim: timestamp)
		case .doseWindow:
			Text("Next dose window: \(timestamp)")
		case .withinSavedLimits:
			Text("Next time within saved limits: \(timestamp).")
		case .savedWindow:
			Text("Next saved window \(timestamp)")
		}
	}
}
