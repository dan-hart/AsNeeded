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
			withAnimation(.linear(duration: DoseLogPressState.holdDuration)) { holdProgress = 1 }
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
		updateHold(false)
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
		recognizer.minimumPressDuration = DoseLogPressState.holdDuration
		recognizer.allowableMovement = 10
		recognizer.cancelsTouchesInView = true
		recognizer.onTouch = onTouch
		recognizer.onHold = onHold
		recognizer.isEnabled = isEnabled
		return recognizer
	}

	func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) {
		if recognizer.isEnabled != isEnabled { recognizer.isEnabled = isEnabled }
		recognizer.onTouch = onTouch
		recognizer.onHold = onHold
	}

	func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
		// A continuous recognizer begins at the threshold, not when the finger lifts.
		if recognizer.state == .began { recognizer.completeHold() }
	}

	final class Recognizer: UILongPressGestureRecognizer {
		var onTouch: ((Bool) -> Void)?
		var onHold: (() -> Void)?
		private var pendingHold: (() -> Void)?
		private var thresholdTask: Task<Void, Never>?
		private var origin: CGPoint?

		func completeHold() {
			let action = pendingHold
			pendingHold = nil
			thresholdTask?.cancel()
			thresholdTask = nil
			action?()
		}

		override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
			// A redraw during the hold must not substitute a different default dose.
			if state == .possible, pendingHold == nil, touches.count == 1, let touch = touches.first {
				pendingHold = onHold
				origin = touch.location(in: nil)
				onTouch?(true)
				// Do not let SwiftUI's gesture arbitration postpone the save until lift.
				let clock = ContinuousClock()
				let deadline = clock.now.advanced(by: .seconds(minimumPressDuration))
				thresholdTask = Task { @MainActor [weak self] in
					do { try await clock.sleep(until: deadline) } catch { return }
					guard !Task.isCancelled, let self, state == .possible || state == .began || state == .changed else { return }
					completeHold()
				}
			} else if origin != nil {
				cancelPendingHold()
			}
			super.touchesBegan(touches, with: event)
		}

		override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
			if let origin, touches.contains(where: { touch in
				let point = touch.location(in: nil)
				return hypot(point.x - origin.x, point.y - origin.y) > allowableMovement
			}) {
				cancelPendingHold()
			}
			super.touchesMoved(touches, with: event)
		}

		override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
			cancelPendingHold()
			super.touchesEnded(touches, with: event)
		}

		override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
			cancelPendingHold()
			super.touchesCancelled(touches, with: event)
		}

		override func reset() {
			cancelPendingHold()
			super.reset()
		}

		private func cancelPendingHold() {
			let wasTracking = origin != nil
			origin = nil
			pendingHold = nil
			thresholdTask?.cancel()
			thresholdTask = nil
			if wasTracking { onTouch?(false) }
		}
	}
}
