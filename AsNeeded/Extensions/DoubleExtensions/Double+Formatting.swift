// Double+Formatting.swift
// Provides a global, reusable way to format Double values for UI display

import Foundation

extension Double {
	/// Read-only quantity display. Never feed a display value back into a calculation or editor.
	var formattedAmount: String { formattedAmount(locale: .current) }

	func formattedAmount(locale: Locale) -> String {
		renderedAmount { value in
			value.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...1)))
		}
	}

	/// Pass the displayed quantity to localized plural rules; tiny nonzero values must not appear as zero.
	func renderedAmount(approximately: Bool = false, _ render: (Double) -> String) -> String {
		if self > 0 && self < 0.1 { return "<" + render(0.1) }
		if self < 0 && self > -0.1 { return ">" + render(-0.1) }
		// Keep whole/extreme numbers intact and avoid overflow when multiplying to round.
		let display = abs(self) < 1e15 && rounded(.towardZero) != self
			? (self * 10).rounded() / 10 : self
		let result = render(display)
		return approximately && isFinite && display != self ? "≈" + result : result
	}

	/// Rounded quantities used as evidence should not imply that the stored value changed.
	var approximateFormattedAmount: String {
		renderedAmount(approximately: true) { $0.formattedAmount }
	}
}
