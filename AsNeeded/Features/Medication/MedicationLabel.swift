import Foundation

enum LabelField: Int, CaseIterable {
	case name, strength, directions

	var title: String {
		switch self {
		case .name: String(localized: "Medication name")
		case .strength: String(localized: "Strength and units")
		case .directions: String(localized: "Directions")
		}
	}
}

/// All recognition output is provisional, including high-confidence results.
struct MedicationLabelReview {
	struct Checked {
		let name: String
		let details: MedicationLabelDetails
	}

	private(set) var values: [LabelField: String]
	private var checked: Set<LabelField> = []

	init(_ values: [LabelField: String]) {
		self.values = values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
	}

	mutating func edit(_ field: LabelField, text: String) {
		let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if field == .name, values[field] != value { checked.removeAll() }
		checked.remove(field)
		values[field] = value
	}

	mutating func confirm(_ field: LabelField, omit: Bool = false) {
		if omit {
			guard field != .name else { return }
			values[field] = nil
		} else {
			guard let value = values[field], !value.isEmpty, value.count <= 4096 else { return }
		}
		checked.insert(field)
	}

	var next: LabelField? { LabelField.allCases.first { !checked.contains($0) } }

	var result: Checked? {
		guard next == nil, let name = values[.name], !name.isEmpty else { return nil }
		return Checked(name: name, details: MedicationLabelDetails(strength: values[.strength], directions: values[.directions]))
	}
}

/// Conservative English label suggestions. Keep printed text intact. Ambiguous
/// fields stay blank so the user can read the original or explicitly omit them.
struct LabelSuggestions {
	struct Line {
		let text: String
		/// Normalized, top-left origin, in the same orientation as the displayed photo.
		var rect: CGRect = .zero
	}

	var values: [LabelField: String] = [:]
	var regions: [LabelField: CGRect] = [:]

	init(values: [LabelField: String]) { self.values = values }

	init(lines: [Line]) {
		let lines = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
		let metadata = #"\b(rx|pharmacy|pharmacist|refills?|qty|quantity|prescriber|patient|dob|dr|phone|expires?|discard|filled|ndc|manufacturer|address|store|lot|generic for|substituted for)\b|[#@:]"#
		let start = #"^(?:sig\W+)?(?:take|apply|inject|inhale|instill|place|use|dissolve|chew|spray|swallow|insert|give|put)\b"#
		let strength = #"(?:\d+(?:[.,]\d+)?|[.,]\d+)(?:\s*[-–/]\s*\d+(?:[.,]\d+)?)?\s*(?:(?:mcg|µg|μg|mg|g|ml|units?|iu|meq)\b|%)(?:\s*[/–-]\s*(?:\d+(?:[.,]\d+)?\s*)?(?:mcg|mg|g|ml|l|units?|hr|h|dose|actuation)\b)*"#
		func matches(_ pattern: String, _ text: String) -> Bool {
			text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
		}
		func clipped(_ line: Line) -> Bool {
			let r = line.rect
			return !r.isEmpty && (r.minX < 0.005 || r.minY < 0.005 || r.maxX > 0.995 || r.maxY > 0.995)
		}
		let starts = lines.indices.filter { matches(start, lines[$0].text) }
		var candidates: [(String, String, CGRect)] = []
		for i in lines.indices {
			let line = lines[i]
			guard !matches(start, line.text), !matches(metadata, line.text),
				let range = line.text.range(of: strength, options: [.regularExpression, .caseInsensitive]) else { continue }
			let name = String(line.text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
			let suffix = String(line.text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
			// A standalone strength could follow a patient name, pharmacy or address.
			// Only suggest a product when both fields are on the same line.
			guard !clipped(line), !matches(metadata, name),
				matches(#"^[a-z][a-z /'-]{1,90}$"#, name),
				!matches(#"\b(take|every|hours?|days?|daily|not|more|than|maximum|limit|by mouth|per|contains)\b"#, name),
				suffix.isEmpty || matches(#"^(?:(?:er|xr|sr|dr|xl|cr|la|ir|odt|hcl|tab|tabs|tablets?|capsules?|caps?|cream|gel|solution|liquid|spray|oral|suspension|ointment|patch|inhaler)\s*){1,4}$"#, suffix)
			else { continue }
			// Keep release and formulation qualifiers after the strength.
			candidates.append((suffix.isEmpty ? name : name + " " + suffix, String(line.text[range]), line.rect))
		}
		guard candidates.count <= 1, starts.count <= 1 else { return }
		if let (name, strength, box) = candidates.first {
			values[.name] = name
			values[.strength] = strength
			regions[.name] = box
			regions[.strength] = box
		}
		guard let first = starts.first else { return }
		let continuation = #"^(?:\d|every\b|as\b|if\b|when\b|only\b|for\b|with\b|without\b|by\b|at\b|do\b|no\b|not\b|never\b|maximum\b|max\b|repeat\b|may\b|up\b|and\b|or\b|then\b|until\b|to\b|in\b|on\b|once\b|twice\b|daily\b|hours?\b|days?\b|tablets?\b|capsules?\b|needed\b|before\b|after\b)"#
		var words: [String] = []
		var region = CGRect.null
		for line in lines[first...] {
			if matches(#"^(?:rx|refills?|qty|quantity|discard after|filled|ndc|expires?)\b"#, line.text) { break }
			guard words.isEmpty || matches(continuation, line.text),
				!clipped(line), words.count < 8,
				!matches(metadata, line.text.replacingOccurrences(of: #"(?i)^sig:\s*"#, with: "", options: .regularExpression)),
				!matches(#"\b\d{3}[-. )]+\d{3}[-. ]+\d{4}\b"#, line.text) else { return }
			words.append(line.text)
			region = region.union(line.rect)
		}
		let text = words.joined(separator: "\n")
		guard !text.isEmpty, text.count <= 4096,
			!matches(#"(?:\b(?:every|do not|by|for|as|with|to|and|or|than|up|if)|[-/])\s*$"#, text) else { return }
		values[.directions] = text
		regions[.directions] = region
	}
}
