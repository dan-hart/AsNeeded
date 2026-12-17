import SwiftUI

struct DoseReflectionFields: View {
	@Binding var reason: String
	@Binding var symptomSeverityBefore: Int
	@Binding var symptomSeverityAfter: Int
	@Binding var effectiveness: Int
	@Binding var sideEffectsText: String
	let tint: Color
	var minimumColumnWidth: CGFloat = 220

	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize

	private let labelSpacing: CGFloat = 8
	private let reflectionGridSpacing: CGFloat = 10
	private let standardPadding: CGFloat = 12
	private let dateDisplayCornerRadius: CGFloat = 14

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			VStack(alignment: .leading, spacing: labelSpacing) {
				Text("Reason")
					.font(.customFont(fontFamily, style: .subheadline, weight: .medium))

				TextField("Example: headache", text: $reason, axis: .vertical)
					.lineLimit(1 ... 3)
					.font(.customFont(fontFamily, style: .body))
					.textFieldStyle(.roundedBorder)
					.accessibilityLabel("Reason for taking this dose")
			}

			LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
				? [GridItem(.flexible())]
				: [GridItem(.adaptive(minimum: minimumColumnWidth), spacing: reflectionGridSpacing)], spacing: reflectionGridSpacing) {
				scalePickerCard(
					title: String(localized: "Before"),
					subtitle: String(localized: "Symptom level before the dose"),
					selection: $symptomSeverityBefore
				)

				scalePickerCard(
					title: String(localized: "After"),
					subtitle: String(localized: "How you feel afterward"),
					selection: $symptomSeverityAfter
				)

				scalePickerCard(
					title: String(localized: "Effect"),
					subtitle: String(localized: "How helpful this dose feels"),
					selection: $effectiveness
				)

				VStack(alignment: .leading, spacing: labelSpacing) {
					Text("Side Effects")
						.font(.customFont(fontFamily, style: .subheadline, weight: .medium))

					Text("Separate with commas if needed.")
						.font(.customFont(fontFamily, style: .caption))
						.foregroundStyle(.secondary)

					TextField("Sleepy, dry mouth, nausea", text: $sideEffectsText, axis: .vertical)
						.font(.customFont(fontFamily, style: .body))
						.lineLimit(2 ... 4)
						.textFieldStyle(.roundedBorder)
						.accessibilityLabel("Side effects")
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(standardPadding)
				.background(
					RoundedRectangle(cornerRadius: dateDisplayCornerRadius, style: .continuous)
						.fill(Color(.tertiarySystemFill))
				)
			}
		}
	}

	@ViewBuilder
	private func scalePickerCard(title: String, subtitle: String, selection: Binding<Int>) -> some View {
		VStack(alignment: .leading, spacing: labelSpacing) {
			Text(title)
				.font(.customFont(fontFamily, style: .subheadline, weight: .medium))

			Text(subtitle)
				.font(.customFont(fontFamily, style: .caption))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)

			Text(selection.wrappedValue == 0 ? String(localized: "Not rated") : String(localized: "\(selection.wrappedValue) of 5"))
				.font(.customFont(fontFamily, style: .body, weight: .medium))
				.foregroundStyle(.primary)

			Slider(
				value: Binding(
					get: { Double(min(5, max(0, selection.wrappedValue))) },
					set: { selection.wrappedValue = Int($0.rounded()) }
				),
				in: 0 ... 5,
				step: 1
			) {
				Text("\(title): \(subtitle)")
					.font(.customFont(fontFamily, style: .body))
			} currentValueLabel: {
				Text(selection.wrappedValue == 0 ? String(localized: "Not rated") : String(localized: "\(selection.wrappedValue) of 5"))
					.font(.customFont(fontFamily, style: .body))
			} minimumValueLabel: {
				Text("Not rated")
					.font(.customFont(fontFamily, style: .caption))
			} maximumValueLabel: {
				Text("5")
					.font(.customFont(fontFamily, style: .caption))
			}
			.frame(maxWidth: .infinity, minHeight: 44)
			.tint(tint)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("\(title): \(subtitle)")
			.accessibilityValue(selection.wrappedValue == 0 ? String(localized: "Not rated") : String(localized: "\(selection.wrappedValue) of 5"))
			.accessibilityAdjustableAction { direction in
				switch direction {
				case .increment: selection.wrappedValue = min(5, max(0, selection.wrappedValue) + 1)
				case .decrement: selection.wrappedValue = max(0, min(5, selection.wrappedValue) - 1)
				@unknown default: break
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(standardPadding)
		.background(
			RoundedRectangle(cornerRadius: dateDisplayCornerRadius, style: .continuous)
				.fill(Color(.tertiarySystemFill))
		)
	}
}
