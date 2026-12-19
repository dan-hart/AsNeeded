import ANModelKit
import SFSafeSymbols
import SwiftUI

/// Screen presentation only. Never written to defaults, models, backups, or extensions.
@MainActor
final class DemoModeState: ObservableObject {
	static let shared = DemoModeState()
	@Published private(set) var isEnabled = false

	func enable() { isEnabled = true }
	func confirmDisable(_ confirmed: Bool) {
		if confirmed { isEnabled = false }
	}

	func name(_ original: String) -> String {
		isEnabled && !original.isEmpty ? String(localized: "Hidden medication") : original
	}

	func displayUnit(_ unit: ANUnitConcept) -> ANUnitConcept {
		isEnabled ? .unit : unit
	}

	func medicationSymbol(custom: String?, fallback: String) -> String {
		isEnabled ? "pills.fill" : (custom ?? fallback)
	}

	// A fixed demo palette prevents the saved color from identifying medication.
	// Each tint works with the existing white or high-contrast black controls.
	private static let medicationPalette = [
		Color(red: 31 / 255, green: 114 / 255, blue: 222 / 255),
		Color(red: 0, green: 132 / 255, blue: 117 / 255),
		Color(red: 156 / 255, green: 85 / 255, blue: 202 / 255),
	]

	func medicationColor(_ original: Color, id: UUID? = nil) -> Color {
		guard isEnabled else { return original }
		let index = Int(id?.uuid.15 ?? 0) % Self.medicationPalette.count
		return Self.medicationPalette[index]
	}

	var warningSymbol: SFSymbol { .exclamationmarkTriangleFill }
	var warningColor: Color { .orange }
	var warningTitle: String { String(localized: "A dose may need review") }
	var warningPrivacyDetail: String { String(localized: "Warning details are hidden in Demo Mode.") }
	var noteHiddenText: String { String(localized: "Note hidden in Demo Mode") }
	var reflectionHiddenText: String { String(localized: "Dose details hidden in Demo Mode") }

	func warningText(_ original: String) -> String {
		isEnabled ? warningTitle : original
	}

	func noteText(_ note: String?) -> String? {
		guard isEnabled else { return note }
		guard let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
		return noteHiddenText
	}
}

@MainActor
extension ANMedicationConcept {
	var demoDisplayName: String { DemoModeState.shared.name(displayName) }
	var demoClinicalName: String { DemoModeState.shared.name(clinicalName) }
	var demoDisplaySymbol: String { DemoModeState.shared.medicationSymbol(custom: symbolInfo?.name, fallback: defaultSymbol) }
	var demoDisplayColor: Color { DemoModeState.shared.medicationColor(displayColor, id: id) }
}

private struct DemoNameRedaction: ViewModifier {
	@ObservedObject private var demoMode = DemoModeState.shared

	func body(content: Content) -> some View {
		if demoMode.isEnabled {
			content.redacted(reason: .placeholder)
				.accessibilityLabel("Medication name hidden")
		} else {
			content
		}
	}
}

struct DemoModeBanner: View {
	@ObservedObject private var demoMode = DemoModeState.shared
	@Environment(\.fontFamily) private var fontFamily
	@State private var showDisableConfirmation = false
	var onDisableRequest: (() -> Void)? = nil

	var body: some View {
		Group {
			if demoMode.isEnabled { banner }
		}
		.confirmDemoModeDisable(isPresented: $showDisableConfirmation)
	}

	private var banner: some View {
		Button {
			if let onDisableRequest { onDisableRequest() }
			else { showDisableConfirmation = true }
		} label: {
			Label("Demo Mode is on · Tap to turn off", systemSymbol: .exclamationmarkTriangleFill)
				.font(.customFont(fontFamily, style: .subheadline, weight: .semibold))
				.fixedSize(horizontal: false, vertical: true)
				.foregroundStyle(.black)
				.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
				.padding(12)
				.background(.yellow, in: RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
		.accessibilityLabel("Demo Mode is on. Turn off Demo Mode")
		.accessibilityHint("Asks for confirmation before showing private details")
		.padding(.vertical, 8)
	}
}

private struct DemoModeDisableConfirmation: ViewModifier {
	@ObservedObject private var demoMode = DemoModeState.shared
	@Binding var isPresented: Bool
	let onCancel: () -> Void
	let onConfirm: () -> Void

	func body(content: Content) -> some View {
		content.alert("Are you sure you want to turn off demo mode?", isPresented: $isPresented) {
			Button("No", role: .cancel, action: onCancel)
			Button("Yes") {
				demoMode.confirmDisable(true)
				onConfirm()
			}
		}
		.tint(.accent)
	}
}

private struct DemoMedicationSearch: ViewModifier {
	@ObservedObject private var demoMode = DemoModeState.shared
	@Environment(\.fontFamily) private var fontFamily
	@Binding var query: String

	func body(content: Content) -> some View {
		if demoMode.isEnabled {
			VStack(spacing: 0) {
				SecureField("Search medications", text: $query)
					.font(.customFont(fontFamily, style: .body))
					.textFieldStyle(.roundedBorder)
					.demoNameRedacted()
					.accessibilityLabel("Search medications")
					.padding()
				content
			}
		} else {
			content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search medications")
		}
	}
}

extension View {
	func confirmDemoModeDisable(isPresented: Binding<Bool>, onCancel: @escaping () -> Void = {},
		onConfirm: @escaping () -> Void = {}) -> some View {
		modifier(DemoModeDisableConfirmation(isPresented: isPresented, onCancel: onCancel, onConfirm: onConfirm))
	}

	func demoNameRedacted() -> some View { modifier(DemoNameRedaction()) }

	func demoMedicationSearch(query: Binding<String>) -> some View {
		modifier(DemoMedicationSearch(query: query))
	}
}
