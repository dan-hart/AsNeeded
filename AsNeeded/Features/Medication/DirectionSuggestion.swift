import Foundation

/// Only complete, supported sentences can produce a draft.
struct DirectionSuggestion: Equatable {
	let tablets: Int?
	let hours: Int
	let maximum: Int?

	static func read(_ text: String) -> Self? {
		guard text.count <= 4096 else { return nil }
		let line = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
		if let match = line.wholeMatch(of: /(?:wait|leave) at least ([1-9][0-9]?) hours between doses\.?/),
		   let hours = Int(match.1) {
			return Self(tablets: nil, hours: hours, maximum: nil)
		}
		guard let match = line.wholeMatch(of: /take ([1-9]) (tablets?) (?:by mouth )?every ([1-9][0-9]?) hours as needed(?:\. (?:maximum|do not exceed) ([1-9][0-9]?) (tablets?) in any 24 hours)?\.?/),
		      let tablets = Int(match.1), let hours = Int(match.3),
		      match.2 == (tablets == 1 ? "tablet" : "tablets") else { return nil }
		let maximum = match.4.flatMap { Int($0) }
		if let maximum, maximum < tablets || match.5 != (maximum == 1 ? "tablet" : "tablets") { return nil }
		return Self(tablets: tablets, hours: hours, maximum: maximum)
	}

	static func hasRange(_ text: String) -> Bool {
		text.lowercased().contains(/[0-9]+\s*(?:to|–|-)\s*[0-9]+\s*hours/)
	}

	var count: Int { 1 + (tablets == nil ? 0 : 1) + (maximum == nil ? 0 : 1) }
}
