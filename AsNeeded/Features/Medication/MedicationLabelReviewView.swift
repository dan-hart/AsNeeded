import SFSafeSymbols
import SwiftUI

struct MedicationLabelReviewView: View {
	@Environment(\.fontFamily) private var family
	@Environment(\.dismiss) private var dismiss
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var field: LabelField? = .name
	@State private var review: MedicationLabelReview
	@State private var editing = false
	@State private var enlarged = false
	let photo: UIImage?
	let suggestions: LabelSuggestions
	let retake: () -> Void
	let apply: (MedicationLabelReview.Checked) -> Void

	init(photo: UIImage?, suggestions: LabelSuggestions, retake: @escaping () -> Void,
		apply: @escaping (MedicationLabelReview.Checked) -> Void) {
		self.photo = photo
		self.suggestions = suggestions
		self.retake = retake
		self.apply = apply
		_review = State(initialValue: MedicationLabelReview(suggestions.values))
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					if let field {
						stepHeader(field)
						if let photo { source(photo, region: suggestions.regions[field]) }
						valueCard(field)
					} else {
						Text("Review your details").font(.customFont(family, style: .title, weight: .bold))
						Text("Compare these details with the printed label one last time. Tap a field to check it again.")
							.font(.customFont(family, style: .callout)).foregroundStyle(.secondary)
						if let photo { source(photo, region: nil) }
						summary
					}
				}.padding(.horizontal, 20).padding(.vertical, 12)
			}
			.id(field)
			.background(Color(.systemGroupedBackground))
			.safeAreaInset(edge: .bottom, spacing: 0) { actions }
			.customNavigationTitle("Review Label")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
				ToolbarItem(placement: .topBarTrailing) {
					if photo != nil { Button("Retake", action: retake).accessibilityIdentifier("scan.retake") }
				}
			}
			.sheet(isPresented: $enlarged) {
				if let photo {
					NavigationStack {
						ScrollView([.horizontal, .vertical]) {
							Image(uiImage: photo).resizable().scaledToFit().frame(width: min(1600, photo.size.width))
						}
						.customNavigationTitle("Printed Label")
						.toolbar { Button("Done") { enlarged = false } }
					}
				}
			}
			.sheet(isPresented: $editing) {
				if let field {
					LabelCorrection(field: field, photo: photo, region: suggestions.regions[field],
						text: review.values[field] ?? "") { text in
						review.edit(field, text: text)
						editing = false
					}
				}
			}
		}.tint(.accent)
	}

	private func stepHeader(_ field: LabelField) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 7) {
				ForEach(LabelField.allCases, id: \.self) { step in
					Capsule().fill(step.rawValue <= field.rawValue ? Color.accent : Color.secondary.opacity(0.18)).frame(height: 5)
				}
			}.accessibilityHidden(true)
			Text("Step \(field.rawValue + 1) of 3")
				.font(.customFont(family, style: .subheadline, weight: .semibold)).foregroundStyle(.accent)
			Text(field.prompt).font(.customFont(family, style: .title, weight: .bold)).accessibilityAddTraits(.isHeader)
			Text(field.guidance).font(.customFont(family, style: .callout)).foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private func source(_ image: UIImage, region: CGRect?) -> some View {
		VStack(spacing: 2) {
			HStack {
				Text("Printed label").font(.customFont(family, style: .subheadline, weight: .semibold))
				Spacer()
				Button { enlarged = true } label: {
					Label("Enlarge", systemSymbol: .plusMagnifyingglass)
						.font(.customFont(family, style: .subheadline, weight: .medium)).frame(minHeight: 44)
				}
			}
			LabelPhoto(image: image, region: region, maxHeight: field == nil ? 178 : 245)
		}
	}

	private func valueCard(_ field: LabelField) -> some View {
		let value = review.values[field] ?? ""
		return VStack(alignment: .leading, spacing: 7) {
			HStack {
				Text(field.title).foregroundStyle(.secondary).font(.customFont(family, style: .subheadline, weight: .semibold))
				Spacer()
				Button { editing = true } label: {
					Label("Edit", systemSymbol: .pencil).font(.customFont(family, style: .callout, weight: .semibold)).frame(minHeight: 44)
				}.accessibilityIdentifier("scan.edit")
			}
			if value.isEmpty {
				Text(field == .name ? "Enter the name from your label." : "Enter this from your label or leave it out.")
			} else {
				Text(verbatim: value).font(.customFont(family, style: field == .directions ? .title3 : .title2, weight: .medium))
					.noTruncate().frame(maxWidth: .infinity, alignment: .leading)
			}
		}.glassCard(cornerRadius: 18, padding: 16)
	}

	private var summary: some View {
		VStack(spacing: 14) {
			ForEach(LabelField.allCases, id: \.self) { step in
				if step != .name { Divider() }
				Button { field = step } label: {
					HStack(spacing: 12) {
						Image(systemSymbol: review.values[step] == nil ? .minusCircle : .checkmarkCircleFill)
							.foregroundStyle(review.values[step] == nil ? Color.secondary : .accent)
						VStack(alignment: .leading, spacing: 4) {
							Text(step.title).font(.customFont(family, style: .subheadline)).foregroundStyle(.secondary)
							Text(verbatim: review.values[step] ?? String(localized: "Left out"))
								.font(.customFont(family, style: .body, weight: .medium)).noTruncate()
						}.frame(maxWidth: .infinity, alignment: .leading)
						Image(systemSymbol: .chevronRight).foregroundStyle(.secondary)
					}.contentShape(Rectangle())
				}.buttonStyle(.plain).accessibilityIdentifier("scan.review.\(step.rawValue)")
			}
		}.glassCard(padding: 16)
	}

	private var actions: some View {
		VStack(spacing: 8) {
			if field == nil {
				Text("You’ll still need to save the medication.")
					.foregroundStyle(.secondary).font(.customFont(family, style: .footnote))
			}
			Button {
				if let field { advance(field) }
				else if let result = review.result { apply(result) }
			} label: {
				HStack {
					Image(systemSymbol: field == nil ? .arrowRight : .checkmark)
					Text(field?.confirmation ?? "Use checked details").fixedSize(horizontal: false, vertical: true)
				}
				.font(.customFont(family, style: .headline, weight: .semibold))
				.filledButtonForeground(against: .accent)
				.frame(maxWidth: .infinity, minHeight: 56)
				.background(Color.accent.dynamicFilledButtonBackground, in: RoundedRectangle(cornerRadius: 16))
			}.accessibilityIdentifier(field == nil ? "scan.use" : "scan.check")
			.disabled(field.map { (review.values[$0] ?? "").isEmpty } ?? (review.result == nil))
			if let field {
				Button(field == .name ? "Cancel review" : field == .strength ? "Leave out strength" : "Leave out directions") {
					if field == .name { dismiss() } else { advance(field, omit: true) }
				}.frame(minHeight: 44).accessibilityIdentifier("scan.skip")
			}
		}.padding(.horizontal, 18).padding(.vertical, 10).background(.regularMaterial)
	}

	private func advance(_ step: LabelField, omit: Bool = false) {
		review.confirm(step, omit: omit)
		withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { field = review.next }
	}
}

private extension LabelField {
	var prompt: LocalizedStringKey {
		switch self {
		case .name: "Check the name"
		case .strength: "Check the strength"
		case .directions: "Check the directions"
		}
	}
	var guidance: LocalizedStringKey {
		switch self {
		case .name: "Scans can make mistakes. Double-check every detail against your printed label, including any letters after the name."
		case .strength: "Compare each number, decimal point and unit. The strength on the label can differ from the dose you take."
		case .directions: "Check every word and number. Look for missing lines, ranges and words like “only” or “do not”."
		}
	}
	var confirmation: LocalizedStringKey {
		switch self {
		case .name: "I checked the name"
		case .strength: "I checked the strength and units"
		case .directions: "I checked every line"
		}
	}
}

private struct LabelPhoto: View {
	let image: UIImage
	let region: CGRect?
	var maxHeight: CGFloat = 245
	var body: some View {
		Image(uiImage: image).resizable().scaledToFit()
			.overlay {
				if let rect = region, !rect.isEmpty {
					GeometryReader { proxy in
						RoundedRectangle(cornerRadius: 5).stroke(.yellow, lineWidth: 2)
							.frame(width: rect.width * proxy.size.width + 6, height: rect.height * proxy.size.height + 6)
							.position(x: rect.midX * proxy.size.width, y: rect.midY * proxy.size.height)
					}
				}
			}
			.frame(maxWidth: .infinity, maxHeight: maxHeight)
			.clipShape(RoundedRectangle(cornerRadius: 10))
			.accessibilityLabel("Original label photo")
	}
}

private struct LabelCorrection: View {
	@Environment(\.fontFamily) private var family
	@Environment(\.dismiss) private var dismiss
	@FocusState private var focused: Bool
	let field: LabelField
	let photo: UIImage?
	let region: CGRect?
	@State var text: String
	let done: (String) -> Void
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					if let photo { LabelPhoto(image: photo, region: region) }
					Text("Enter the exact wording on your label.").font(.customFont(family, style: .subheadline))
					TextField("Label text", text: $text, axis: .vertical)
						.font(.customFont(family, style: .body, weight: .medium))
						.lineLimit(2...8).focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
						.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
						.overlay(RoundedRectangle(cornerRadius: 12).stroke(.accent, lineWidth: 1.5))
						.accessibilityIdentifier("scan.correction")
					if text.count > 4096 { Text("Enter up to 4,096 characters.") }
				}.padding(20)
			}
			.background(Color(.systemGroupedBackground))
			.customNavigationTitle(verbatim: field.title)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { done(text) }.accessibilityIdentifier("scan.done")
						.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count > 4096)
				}
			}
			.onAppear { focused = true }
		}
	}
}
