import ANModelKit
import SFSafeSymbols
import SwiftUI

/// Pick once for a new draft. Existing records, including unit-based defaults, stay untouched.
@MainActor
struct MedicationAppearanceSuggestion {
	private static let symbols: [SFSymbol] = [
		.pillsFill, .pillFill, .crossCaseFill, .heartTextSquareFill, .staroflifeFill,
		.waveformPathEcg, .stethoscope, .leafFill, .starFill, .cubeFill,
	]

	let symbol: String?
	let colorHex: String?

	init(medications: [ANMedicationConcept]) {
		let usedSymbols = medications.map(\.effectiveDisplaySymbol)
		let available = Self.leastUsed(Self.symbols.map(\.rawValue), among: usedSymbols)
		symbol = available.filter { $0 != usedSymbols.last }.randomElement() ?? available.first

		let savedColors = medications.compactMap { medication -> String? in
			guard let hex = medication.displayColorHex else { return nil }
			let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
			return trimmed.hasPrefix("#") ? trimmed : "#" + trimmed
		}
		let palette = MedicationColors.colors.map(\.hex)
		let candidates = Self.leastUsed(palette, among: savedColors)
		let hues = medications.compactMap { Self.hue(of: $0.displayColor) }
		// Once every swatch is in use, each has a zero-distance match. Favor the last hue then.
		let references = Set(palette).isSubset(of: savedColors) ? Array(hues.suffix(1)) : hues
		colorHex = Self.complementaryColor(from: candidates, avoiding: references)
	}

	private static func leastUsed(_ options: [String], among used: [String]) -> [String] {
		let counts = used.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
		let minimum = options.map { counts[$0, default: 0] }.min() ?? 0
		return options.filter { counts[$0, default: 0] == minimum }
	}

	private static func hue(of color: Color) -> CGFloat? {
		var hue: CGFloat = 0
		var saturation: CGFloat = 0
		guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil),
			saturation > 0 else { return nil }
		return hue
	}

	private static func complementaryColor(from candidates: [String], avoiding hues: [CGFloat]) -> String? {
		guard !hues.isEmpty else { return candidates.randomElement() }
		// Maximize distance to the nearest hue on the color wheel, allowing a small random spread.
		let scores = candidates.compactMap { hex -> (hex: String, distance: CGFloat)? in
			guard let color = Color(hex: hex), let hue = hue(of: color) else { return nil }
			let nearest = hues.lazy.map { other in
				let difference = abs(hue - other)
				return min(difference, 1 - difference)
			}.min() ?? 0
			return (hex, nearest)
		}
		let best = scores.map(\.distance).max() ?? 0
		return scores.filter { $0.distance >= best * 0.9 }.randomElement()?.hex
	}
}
