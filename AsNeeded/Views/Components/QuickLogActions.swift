import SwiftUI
import UIKit

/// In a scrolling list a swipe must cancel both the tap and the hold.
struct QuickLogActions: ViewModifier {
	let cornerRadius: CGFloat
	let color: Color
	let onSelect: () -> Void
	let onQuickLog: (() async -> Bool)?
	var onSuccess: () -> Void = {}
	@State private var isPressed = false
	@State private var isSaving = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var holdProgress: Double = 0

	func body(content: Content) -> some View {
		content
			.doseLogHoldRing(RoundedRectangle(cornerRadius: cornerRadius), color: color,
				isHolding: isPressed && onQuickLog != nil, progress: holdProgress)
			.contentShape(Rectangle())
			.onTapGesture { openDoseForm() }
			.gesture(QuickLogHoldGesture(isEnabled: onQuickLog != nil, onTouch: updateHold, onHold: quickLog))
			.accessibilityElement(children: .ignore)
			.accessibilityAddTraits(.isButton)
			.accessibilityAction { openDoseForm() }
			.accessibilityValue(isSaving ? Text("Logging dose") : Text(""))
			.accessibilityHint(onQuickLog == nil
				? Text("Tap to enter dose amount")
				: Text("Tap to customize dose, hold to log default dose"))
			.accessibilityActions {
				if onQuickLog != nil {
					Button("Quick log default dose", action: quickLog)
				}
			}
	}

	private func updateHold(_ touching: Bool) {
		isPressed = touching
		if touching && !reduceMotion {
			withAnimation(.linear(duration: 0.5)) { holdProgress = 1 }
		} else {
			var transaction = Transaction()
			transaction.disablesAnimations = true
			withTransaction(transaction) { holdProgress = touching ? 0.5 : 0 }
		}
	}

	private func openDoseForm() {
		guard !isSaving else { return }
		onSelect()
	}

	private func quickLog() {
		guard let onQuickLog, !isSaving else { return }
		isSaving = true
		HapticsManager.shared.heavyImpact()
		Task { @MainActor in
			let saved = await onQuickLog()
			isSaving = false
			if saved { onSuccess() }
		}
	}
}

/// Unlike a zero-distance drag, the recognizer stays possible and releases vertical swipes to the scroll view.
private struct QuickLogHoldGesture: UIGestureRecognizerRepresentable {
	let isEnabled: Bool
	let onTouch: (Bool) -> Void
	let onHold: () -> Void

	func makeUIGestureRecognizer(context: Context) -> Recognizer {
		let recognizer = Recognizer()
		recognizer.minimumPressDuration = 0.5
		recognizer.allowableMovement = 10
		recognizer.cancelsTouchesInView = true
		recognizer.onTouch = onTouch
		recognizer.onHold = onHold
		recognizer.isEnabled = isEnabled
		recognizer.addTarget(recognizer, action: #selector(Recognizer.handleHold))
		return recognizer
	}

	func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
		recognizer.isEnabled = isEnabled
		recognizer.onTouch = onTouch
		recognizer.onHold = onHold
	}

	final class Recognizer: UILongPressGestureRecognizer {
		var onTouch: ((Bool) -> Void)?
		var onHold: (() -> Void)?
		private var pendingHold: (() -> Void)?

		@objc func handleHold() {
			if state == .began { pendingHold?() }
		}

		override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
			// A redraw during the hold must not substitute a different default dose.
			if pendingHold == nil { pendingHold = onHold }
			super.touchesBegan(touches, with: event)
			onTouch?(true)
		}

		override func reset() {
			pendingHold = nil
			super.reset()
			onTouch?(false)
		}
	}
}
