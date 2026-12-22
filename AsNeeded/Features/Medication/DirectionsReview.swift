import ANModelKit
import SFSafeSymbols
import SwiftUI

struct DirectionsReview: View {
	let medication: String
	@Binding var source: String
	@Binding var reviewing: Bool
	@Binding var checked: Set<String>
	let apply: (String, DirectionSuggestion) -> Void

	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.dismiss) private var dismiss
	@Environment(\.dynamicTypeSize) private var typeSize
	@FocusState private var typing: Bool

	private var suggestion: DirectionSuggestion? { DirectionSuggestion.read(source) }

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 22) {
					HStack(spacing: 10) {
						Image(systemSymbol: .pills)
							.foregroundStyle(.accent)
							.accessibilityHidden(true)
						Text(verbatim: medication)
							.noTruncate()
							.accessibilityAddTraits(.isHeader)
					}
					.font(.customFont(fontFamily, style: .title2, weight: .bold))
					.padding(.horizontal, 4)
					if reviewing {
						original
						if let suggestion {
							checklist(suggestion)
						} else {
							manualEntry
						}
					} else {
						entry
					}
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 18)
				.frame(maxWidth: 550, alignment: .leading)
				.frame(maxWidth: .infinity)
			}
			.background(Color(.systemGroupedBackground))
			.scrollDismissesKeyboard(.interactively)
			.safeAreaInset(edge: .bottom) { footer }
			.customNavigationTitle(reviewing ? "Review Directions" : "Use My Directions")
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button { dismiss() } label: { Image(systemSymbol: .xmark) }
						.accessibilityLabel("Cancel directions")
				}
			}
			.tint(.accent)
		}
	}

	// MARK: - Entry
	private var entry: some View {
		VStack(alignment: .leading, spacing: 14) {
			VStack(alignment: .leading, spacing: 12) {
				Text("Directions on your label")
					.font(.customFont(fontFamily, style: .headline, weight: .semibold))
				Text("Include the full instructions, even if they continue on another line.")
					.font(.customFont(fontFamily, style: .subheadline))
					.foregroundStyle(Color.primary.opacity(0.68))
				TextField("Paste or type your directions", text: $source, axis: .vertical)
					.lineLimit(5...12)
					.font(.customFont(fontFamily, style: .body))
					.autocorrectionDisabled()
					.focused($typing)
					.padding(14)
					.background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
					.overlay(RoundedRectangle(cornerRadius: 12).stroke(typing ? Color.accent : Color.clear, lineWidth: 1.5))
					.accessibilityIdentifier("directions.input")
				HStack {
					if source.isEmpty {
						PasteButton(payloadType: String.self) { strings in
							if strings.count == 1, let text = strings.first { source = text }
						}
						.buttonStyle(.bordered)
						Spacer()
					} else {
						Spacer()
						Button("Clear") { source = "" }
							.font(.customFont(fontFamily, style: .body))
							.frame(minHeight: 44)
							.accessibilityIdentifier("directions.clear")
					}
				}
			}
			.glassCard()
			Label {
				Text("Your directions stay on this device. You’ll check each detail before filling in the form.")
					.fixedSize(horizontal: false, vertical: true)
			} icon: {
				Image(systemSymbol: .lockFill)
			}
			.font(.customFont(fontFamily, style: .footnote))
			.foregroundStyle(Color.primary.opacity(0.68))
			.padding(.horizontal, 5)
		}
	}

	// MARK: - Review
	private var original: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack {
				Label("Your directions", systemSymbol: .textDocument)
					.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
					.foregroundStyle(Color.primary.opacity(0.68))
				Spacer()
				Button("Edit") {
					checked.removeAll()
					reviewing = false
				}
				.font(.customFont(fontFamily, style: .body, weight: .medium))
				.frame(minWidth: 44, minHeight: 44)
				.accessibilityIdentifier("directions.edit")
			}
			Text(verbatim: source)
				.font(.customFont(fontFamily, style: .body))
				.lineSpacing(3)
				.fixedSize(horizontal: false, vertical: true)
		}
		.padding(.top, -9)
		.glassCard(padding: 18)
	}

	private func checklist(_ value: DirectionSuggestion) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			VStack(alignment: .leading, spacing: 5) {
				Text("Check each detail")
					.font(.customFont(fontFamily, style: .title3, weight: .semibold))
					.accessibilityAddTraits(.isHeader)
				Text("Compare with your label. Tap each matching value or edit the directions above.")
					.font(.customFont(fontFamily, style: .subheadline))
					.foregroundStyle(Color.primary.opacity(0.68))
					.fixedSize(horizontal: false, vertical: true)
			}
			.padding(.horizontal, 4)
			VStack(spacing: 0) {
				if let amount = value.tablets {
					item("Dose", value: ANUnitConcept.tablet.localizedAmount(for: Double(amount)), id: "dose")
					Divider()
				}
				item("Minimum time between doses", value: String(localized: "\(value.hours) hours"), id: "hours")
				if let maximum = value.maximum {
					Divider()
					item("Maximum in 24 hours", value: ANUnitConcept.tablet.localizedAmount(for: Double(maximum)), id: "max")
				}
			}
			.padding(.horizontal, 16)
			.glassCard(padding: 0)
			Text("\(checked.count) of \(value.count) checked")
				.font(.customFont(fontFamily, style: .footnote, weight: .medium))
				.foregroundStyle(Color.primary.opacity(0.68))
				.padding(.horizontal, 4)
		}
	}

	private func item(_ label: LocalizedStringKey, value: String, id: String) -> some View {
		let selected = checked.contains(id)
		let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
		return Button {
			if selected { checked.remove(id) } else { checked.insert(id) }
		} label: {
			HStack(spacing: 12) {
				Image(systemSymbol: selected ? .checkmarkCircleFill : .circle)
					.foregroundStyle(selected ? Color.accent : Color.secondary)
					.font(.customFont(fontFamily, style: .title2))
					.accessibilityHidden(true)
				layout {
					Text(label)
						.font(.customFont(fontFamily, style: .subheadline))
						.fixedSize(horizontal: false, vertical: true)
						.frame(maxWidth: .infinity, alignment: .leading)
					Text(verbatim: value)
						.font(.customFont(fontFamily, style: .body, weight: .semibold))
						.fixedSize(horizontal: false, vertical: true)
						.layoutPriority(1)
				}
			}
			.multilineTextAlignment(.leading)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, minHeight: 64)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityValue(selected ? Text("Checked") : Text("Unchecked"))
		.accessibilityIdentifier("directions.\(id)")
	}

	private var manualEntry: some View {
		let range = DirectionSuggestion.hasRange(source)
		return VStack(alignment: .leading, spacing: 12) {
			Label {
				Text(range ? "Your label gives a range" : "Please enter these details by hand")
					.font(.customFont(fontFamily, style: .headline, weight: .semibold))
			} icon: {
				Image(systemSymbol: .exclamationmarkTriangle)
					.foregroundStyle(.orange)
			}
			Text(range ? "The form needs one minimum time between doses. We can’t choose a time from a range." : "We couldn’t match the full instructions to the dose and limit fields.")
				.font(.customFont(fontFamily, style: .body))
			Text("Nothing was filled in. If you’re unsure what to enter, ask your pharmacist.")
				.font(.customFont(fontFamily, style: .subheadline))
				.foregroundStyle(Color.primary.opacity(0.68))
		}
		.fixedSize(horizontal: false, vertical: true)
		.frame(maxWidth: .infinity, alignment: .leading)
		.glassCard()
	}

	// MARK: - Commit to the unsaved draft
	private var footer: some View {
		let match = reviewing ? suggestion : nil
		let disabled = reviewing ? (match.map { $0.count != checked.count } ?? false) : source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		let title: LocalizedStringKey = !reviewing ? "Review Directions" : (match == nil ? "Enter Manually" : "Use Checked Details")
		return Button {
			typing = false
			if !reviewing {
				checked.removeAll()
				reviewing = true
			} else {
				if let match {
					guard checked.count == match.count else { return }
					apply(medication, match)
				}
				dismiss()
			}
		} label: {
			Text(title)
				.font(.customFont(fontFamily, style: .headline, weight: .semibold))
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity)
				.padding(.vertical, 18)
				.filledButtonForeground(against: disabled ? .gray : .accent)
				.background(disabled ? Color.gray : Color.accent, in: RoundedRectangle(cornerRadius: 16))
		}
		.buttonStyle(.plain)
		.disabled(disabled)
		.accessibilityIdentifier("directions.continue")
		.padding(16)
		.background(.regularMaterial)
	}
}
