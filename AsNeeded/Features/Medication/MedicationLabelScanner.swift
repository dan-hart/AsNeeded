import AVFoundation
import SFSafeSymbols
import SwiftUI
import Vision
import VisionKit

struct MedicationLabelScanner: View {
	@Environment(\.dismiss) private var dismiss
	@Environment(\.scenePhase) private var scene
	@Environment(\.fontFamily) private var family
	@ObservedObject private var demo = DemoModeState.shared
	let previous: MedicationLabelReview.Checked?
	let apply: (MedicationLabelReview.Checked) -> Void

	private enum Phase {
		case requesting, camera, denied, unavailable, unreadable
		case review(UIImage?, LabelSuggestions)
	}

	@State private var phase: Phase = .requesting
	@State private var scanner: DataScannerViewController?
	@State private var reading = false
	@State private var attempt = 0

	var body: some View {
		Group {
			switch phase {
			case .requesting:
				ProgressView().task(id: attempt) { await prepare() }
			case .camera:
				if let scanner {
					camera(scanner)
				}
			case .denied:
				fallback("Camera access is off", message: "You can allow camera access in Settings or enter your medication by hand.")
			case .unavailable:
				fallback("Camera unavailable", message: "Label scanning needs a supported iPhone or iPad with an available camera.")
			case .unreadable:
				fallback("Couldn’t read the label", message: "Try again in good light with the entire printed label in focus.", retry: true)
			case let .review(photo, suggestions):
				MedicationLabelReviewView(photo: photo, suggestions: suggestions, retake: restart) { checked in
					guard !demo.isEnabled, scene == .active else { return }
					apply(checked)
					dismiss()
				}
			}
		}
		.font(.customFont(family, style: .body))
		.privacySensitive()
		.overlay { if scene != .active || demo.isEnabled { Color(.systemBackground).ignoresSafeArea() } }
		.onChange(of: scene) { _, next in
			if next == .background { cancel() }
		}
		.onChange(of: demo.isEnabled) { _, enabled in if enabled { cancel() } }
		.onDisappear { scanner?.stopScanning() }
	}

	private func prepare() async {
		if let previous, attempt == 0 {
			phase = .review(nil, LabelSuggestions(values: [
				.name: previous.name, .strength: previous.details.strength ?? "",
				.directions: previous.details.directions ?? ""
			]))
			return
		}
		guard DataScannerViewController.isSupported else { phase = .unavailable; return }
		let granted: Bool
		switch AVCaptureDevice.authorizationStatus(for: .video) {
		case .authorized: granted = true
		case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
		case .denied: granted = false
		case .restricted: phase = .unavailable; return
		@unknown default: phase = .unavailable; return
		}
		guard !Task.isCancelled, !demo.isEnabled else { return }
		guard granted else { phase = .denied; return }
		guard DataScannerViewController.isAvailable else { phase = .unavailable; return }
		scanner = DataScannerViewController(recognizedDataTypes: [.text()], qualityLevel: .accurate,
			recognizesMultipleItems: true, isHighlightingEnabled: false)
		phase = .camera
	}

	private func restart() {
		attempt += 1
		reading = false
		phase = .requesting
	}

	private func cancel() {
		scanner?.stopScanning()
		scanner = nil
		phase = .unavailable
		dismiss()
	}

	private func camera(_ controller: DataScannerViewController) -> some View {
		ZStack {
			LabelCamera(controller: controller) {
				guard controller === scanner else { return }
				scanner = nil
				phase = .unavailable
			}.ignoresSafeArea()
			VStack(spacing: 14) {
				Button("Cancel", action: cancel).buttonStyle(.bordered).frame(maxWidth: .infinity, alignment: .leading)
				Text("Fit the name, strength and all directions in the frame.")
					.multilineTextAlignment(.center).padding().background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
				Spacer()
				Text("Read on this device. The photo won’t be saved. Double-check every detail before saving.")
					.font(.customFont(family, style: .callout))
					.multilineTextAlignment(.center).padding().background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
				Button { reading = true } label: {
					ZStack {
						Circle().strokeBorder(.white, lineWidth: 4)
						if reading { ProgressView() } else { Circle().padding(7) }
					}.frame(width: 76, height: 76)
				}.accessibilityLabel("Capture label").disabled(reading)
			}.padding().foregroundStyle(.white).tint(.white)
		}
		.background(.black)
		.task(id: reading) {
			guard reading else { return }
			do {
				let photo = try await controller.capturePhoto()
				try Task.checkCancellation()
				controller.stopScanning()
				let (image, suggestions) = try await LabelRecognition.read(photo)
				guard !Task.isCancelled, controller === scanner else { return }
				scanner = nil
				phase = .review(image, suggestions)
			} catch {
				guard !Task.isCancelled, controller === scanner else { return }
				controller.stopScanning()
				scanner = nil
				phase = .unreadable
			}
		}
	}

	private func fallback(_ title: LocalizedStringKey, message: LocalizedStringKey, retry: Bool = false) -> some View {
		ContentUnavailableView {
			Label(title, systemSymbol: .camera)
		} description: {
			Text(message)
		} actions: {
			if retry { Button("Retake", action: restart).buttonStyle(.borderedProminent) }
			Button(previous == nil ? "Enter manually" : "Back to medication", action: cancel)
		}
	}
}

private struct LabelCamera: UIViewControllerRepresentable {
	let controller: DataScannerViewController
	let failed: () -> Void
	func makeCoordinator() -> Coordinator { Coordinator(failed) }
	func makeUIViewController(context: Context) -> DataScannerViewController {
		controller.delegate = context.coordinator
		Task { @MainActor [weak controller] in
			guard let controller, controller.delegate != nil else { return }
			do { try controller.startScanning() } catch { failed() }
		}
		return controller
	}
	func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
	static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
		controller.delegate = nil
		controller.stopScanning()
	}

	@MainActor
	final class Coordinator: NSObject, DataScannerViewControllerDelegate {
		let failed: () -> Void
		init(_ failed: @escaping () -> Void) { self.failed = failed }
		func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
			failed()
		}
	}
}

enum LabelRecognition {
	enum Failure: Error { case unreadable }

	@concurrent
	static func read(_ photo: UIImage) async throws -> (UIImage, LabelSuggestions) {
		// Draw once to normalize camera orientation. Vision and review use the same pixels.
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		let image = UIGraphicsImageRenderer(size: photo.size, format: format).image { _ in
			photo.draw(at: .zero)
		}
		guard let pixels = image.cgImage else { throw Failure.unreadable }
		var request = RecognizeTextRequest()
		request.recognitionLevel = .accurate
		request.usesLanguageCorrection = false
		let observations = try await request.perform(on: pixels, orientation: .up)
		try Task.checkCancellation()
		let lines = observations.compactMap { item -> LabelSuggestions.Line? in
			guard let text = item.topCandidates(1).first?.string else { return nil }
			let rect = item.boundingBox.cgRect
			return .init(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
				rect: CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height))
		}
		guard !lines.isEmpty else { throw Failure.unreadable }
		return (image, LabelSuggestions(lines: lines))
	}
}
