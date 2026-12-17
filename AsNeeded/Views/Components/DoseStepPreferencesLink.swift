import SFSafeSymbols
import SwiftUI

struct DoseStepPreferencesLink: View {
	@AppStorage(UserDefaultsKeys.doseStepPreferences) private var preferences = DoseStepPreferences()
	var medicationID: UUID? = nil

	private var configuredAmount: Double? {
		if let medicationID { return preferences.override(for: medicationID) }
		return preferences.fallback
	}

	private var title: LocalizedStringKey {
		medicationID == nil ? "Default Dose Step" : "Dose Step"
	}

	var body: some View {
		NavigationLink {
			DoseStepEditor(
				title: title,
				value: configuredAmount,
				fallback: preferences.fallback,
				allowsDefault: medicationID != nil
			) { newValue in
				if let medicationID {
					preferences.setOverride(newValue, for: medicationID)
				} else if let newValue {
					preferences.setFallback(newValue)
				}
			}
		} label: {
			DoseStepRow(title: title, amount: configuredAmount, fallback: preferences.fallback)
		}
		.buttonStyle(.plain)
	}
}

struct DoseStepRow: View {
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.locale) private var locale
	let title: LocalizedStringKey
	let amount: Double?
	let fallback: Double
	var symbol: SFSymbol = .chevronRight

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			VStack(alignment: .leading, spacing: 4) {
				Text(title)
					.font(.customFont(fontFamily, style: .body, weight: .semibold))
				let value = DoseAmountInput.text(for: amount ?? fallback, locale: locale)
				if amount == nil {
					Text("App default (\(value) per tap)")
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
				} else {
					Text("\(value) per tap")
						.font(.customFont(fontFamily, style: .subheadline))
						.foregroundStyle(.secondary)
				}
			}
			.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
			Image(systemSymbol: symbol)
				.font(.customFont(fontFamily, style: .caption, weight: .semibold))
				.foregroundStyle(.accent)
				.accessibilityHidden(true)
		}
		.foregroundStyle(.primary)
		.frame(minHeight: 44)
		.contentShape(Rectangle())
		.accessibilityElement(children: .combine)
	}
}

struct DoseStepEditor: View {
	private enum Choice: Equatable {
		case appDefault, preset(Double), custom

		init(amount: Double?) {
			guard let amount else { self = .appDefault; return }
			self = DoseStepPreferences.presets.contains(amount) ? .preset(amount) : .custom
		}
	}

	@Environment(\.dismiss) private var dismiss
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.locale) private var locale
	@FocusState private var editingCustom: Bool
	@State private var choice: Choice
	@State private var customText = ""
	let title: LocalizedStringKey
	let value: Double?
	let fallback: Double
	let allowsDefault: Bool
	let isSheet: Bool
	let confirmationTitle: LocalizedStringKey
	let save: (Double?) -> Void

	init(title: LocalizedStringKey, value: Double?, fallback: Double, allowsDefault: Bool, isSheet: Bool = false, confirmationTitle: LocalizedStringKey = "Save", save: @escaping (Double?) -> Void) {
		self.title = title
		self.value = value
		self.fallback = fallback
		self.allowsDefault = allowsDefault
		self.isSheet = isSheet
		self.confirmationTitle = confirmationTitle
		self.save = save
		_choice = State(initialValue: Choice(amount: value))
	}

	private var selectedAmount: Double? {
		switch choice {
		case .appDefault: nil
		case .preset(let amount): amount
		case .custom: DoseAmountInput.value(from: customText, locale: locale).flatMap(DoseStepPreferences.validated)
		}
	}

	var body: some View {
		Form {
			Section {
				if allowsDefault {
					let amount = DoseAmountInput.text(for: fallback, locale: locale)
					choiceRow(.appDefault, label: Text("Use App Default (\(amount))"))
				}
				ForEach(DoseStepPreferences.presets, id: \.self) { amount in
					choiceRow(.preset(amount), label: Text(DoseAmountInput.text(for: amount, locale: locale)))
				}
				choiceRow(.custom, label: Text("Custom"))
				if choice == .custom {
					TextField("Custom step, e.g. 0.25", text: $customText)
						.font(.customFont(fontFamily, style: .body))
						.keyboardType(.decimalPad)
						.focused($editingCustom)
						.accessibilityLabel("Custom dose step")
					if selectedAmount == nil {
						Text("Enter a number greater than zero.")
							.font(.customFont(fontFamily, style: .footnote))
							.foregroundStyle(.secondary)
					}
				}
			} header: {
				Text("Amount per tap")
			} footer: {
				Text(allowsDefault
					? "Changes how much + and − adjust the amount for this medication on this device. You can still type any valid amount."
					: "Used on this device when a medication doesn’t have its own step. You can still type any valid amount.")
			}
		}
		.customNavigationTitle(title, displayMode: .inline)
		.tint(.accent)
		.toolbar {
			if isSheet {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel", role: .cancel) { dismiss() }
				}
			}
			ToolbarItem(placement: .confirmationAction) {
				Button(confirmationTitle) {
					save(selectedAmount)
					dismiss()
				}
				.disabled(choice != .appDefault && selectedAmount == nil)
			}
		}
		.onAppear {
			if customText.isEmpty, let value, Choice(amount: value) == .custom {
				customText = DoseAmountInput.text(for: value, locale: locale)
			}
		}
	}

	private func choiceRow(_ item: Choice, label: Text) -> some View {
		Button {
			choice = item
			if item != .custom { editingCustom = false }
		} label: {
			HStack {
				label.font(.customFont(fontFamily, style: .body))
				Spacer()
				if item == choice {
					Image(systemSymbol: .checkmark)
						.foregroundStyle(.accent)
						.accessibilityHidden(true)
				}
			}
			.frame(minHeight: 32)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(item == choice ? .isSelected : [])
	}
}
