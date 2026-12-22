import SFSafeSymbols
import SwiftUI

struct SettingsSupportSectionView: View {
	@Environment(\.fontFamily) private var fontFamily
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Support")
				.font(.customFont(fontFamily, style: .title2, weight: .semibold))
				.accessibilityAddTraits(.isHeader)

			VStack(alignment: .leading, spacing: 12) {
				supportLink
				Text("I think healthcare tools should be free for everyone. I keep As Needed free and open source so anyone can check how it works. Tips, Buy Me a Coffee, and optional subscriptions help me maintain it and add features.")
					.font(.customFont(fontFamily, style: .caption))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.padding(14)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
			.overlay {
				RoundedRectangle(cornerRadius: 16)
					.strokeBorder(Color.accent.opacity(contrast == .increased ? 0.65 : 0.24), lineWidth: 1)
					.allowsHitTesting(false)
			}
		}
	}

	private var supportLink: some View {
		let palette = Color.accent.filledButtonColors(for: colorScheme, contrast: contrast)

		return NavigationLink {
			SupportView()
		} label: {
			HStack(spacing: 10) {
				if !dynamicTypeSize.isAccessibilitySize {
					Image(systemSymbol: .heartFill)
						.accessibilityHidden(true)
				}
				Text("Support As Needed")
					.fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: .infinity, alignment: .leading)
				if !dynamicTypeSize.isAccessibilitySize {
					Image(systemSymbol: .chevronForward)
						.font(.system(size: 12, weight: .semibold))
						.accessibilityHidden(true)
				}
			}
			.font(.customFont(fontFamily, style: .headline, weight: .semibold))
			.contrastingForeground(against: palette.background, in: colorScheme)
			.padding(.horizontal, 14)
			.padding(.vertical, 10)
			.frame(maxWidth: .infinity, minHeight: 48)
			.background(palette.background, in: RoundedRectangle(cornerRadius: 12))
			.contentShape(RoundedRectangle(cornerRadius: 12))
		}
		.buttonStyle(.plain)
		.accessibilityIdentifier("settings-featured-support")
	}
}

#if DEBUG
#Preview {
	SettingsSupportSectionView()
		.padding()
}
#endif
