import SwiftUI

/// A short, scalable reminder next to user-configured guidance, not part of dose validation.
struct MedicationCareNote: View {
	var showsBasis = false
	var showsDirections = true
	@Environment(\.fontFamily) private var fontFamily

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			if showsBasis {
				Text("Based only on your saved limits and logged doses. Follow your prescription and care instructions.")
			} else if showsDirections {
				Text("Follow your prescription and care instructions.")
			}
			Text("Consult a licensed medical professional before making any changes to your medication.")
		}
		.font(.customFont(fontFamily, style: .caption))
		.foregroundStyle(.secondary)
		.fixedSize(horizontal: false, vertical: true)
		.accessibilityElement(children: .combine)
	}
}
