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
		case requesting, permissionGranted, camera, denied, unavailable, startupFailed, unreadable
		case review(UIImage?, LabelSuggestions)
	}

	@State private var phase: Phase = .requesting
	@State private var scanner: DataScannerViewController?
	@State private var reading = false
	@State private var cameraReady = false
	@State private var attempt = 0

	var body: some View {
		Group {
			switch phase {
			case .requesting:
				cameraProgress.task(id: attempt) { await prepare() }
			case .permissionGranted:
				cameraProgress.task(id: scene) {
					guard scene == .active else { return }
					await openCamera()
				}
			case .camera:
				if let scanner {
					camera(scanner)
				}
			case .denied:
				fallback("Camera access is off", message: "You can allow camera access in Settings or enter your medication by hand.")
			case .unavailable:
				fallback("Camera unavailable", message: "Label scanning needs a supported iPhone or iPad with an available camera.")
			case .startupFailed:
				fallback("Camera unavailable", message: "The camera didn’t start. Try again or enter the label by hand.", retry: true, retryTitle: "Try Again")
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
			else if next == .inactive && scanner != nil { cameraReady = false }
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
		// The permission callback may arrive before the sheet's scene is active again.
		phase = .permissionGranted
	}

	private func openCamera() async {
		let available = await LabelCameraStartup.waitForAvailability {
			DataScannerViewController.isAvailable
		}
		guard !Task.isCancelled, !demo.isEnabled else { return }
		guard available else { phase = .startupFailed; return }
		cameraReady = false
		scanner = DataScannerViewController(recognizedDataTypes: [.text()], qualityLevel: .accurate,
			recognizesMultipleItems: true, isHighlightingEnabled: false)
		phase = .camera
	}

	private var cameraProgress: some View {
		VStack(spacing: 20) {
			ProgressView("Opening camera…")
			Button("Cancel", action: cancel)
				.buttonStyle(.bordered)
				.frame(minHeight: 44)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color(.systemBackground).ignoresSafeArea())
	}

	private func restart() {
		attempt += 1
		cameraReady = false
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
			LabelCamera(controller: controller, active: scene == .active) { ready in
				guard controller === scanner else { return }
				if ready {
					cameraReady = true
				} else {
					scanner = nil
					phase = .startupFailed
				}
			}.ignoresSafeArea()
			if cameraReady { cameraControls { reading = true } }
			else { cameraProgress }
		}
		.background(Color(.systemBackground))
		.task(id: scene) {
			guard scene == .active, !cameraReady else { return }
			do { try await Task.sleep(for: .seconds(3)) } catch { return }
			guard !Task.isCancelled, !cameraReady, controller === scanner else { return }
			scanner = nil
			phase = .startupFailed
		}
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

	private func cameraControls(capture: @escaping () -> Void) -> some View {
		VStack(spacing: 14) {
			Button("Cancel", action: cancel).buttonStyle(.bordered).frame(maxWidth: .infinity, alignment: .leading)
			Text("Fit the name, strength and all directions in the frame.")
				.multilineTextAlignment(.center).padding().background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
			Spacer()
			Text("Read on this device. The photo won’t be saved. Double-check every detail before saving.")
				.font(.customFont(family, style: .callout))
				.multilineTextAlignment(.center).padding().background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
			Button(action: capture) {
				ZStack {
					Circle().strokeBorder(.white, lineWidth: 4)
					if reading { ProgressView() } else { Circle().padding(7) }
				}.frame(width: 76, height: 76)
			}.accessibilityLabel("Capture label").disabled(reading)
		}.padding().foregroundStyle(.white).tint(.white)
	}

	private func fallback(_ title: LocalizedStringKey, message: LocalizedStringKey, retry: Bool = false,
		retryTitle: LocalizedStringKey = "Retake") -> some View {
		ContentUnavailableView {
			Label(title, systemSymbol: .camera)
		} description: {
			Text(message)
		} actions: {
			if retry { Button(retryTitle, action: restart).buttonStyle(.borderedProminent) }
			Button(previous == nil ? "Enter manually" : "Back to medication", action: cancel)
		}
	}
}

private struct LabelCamera: UIViewControllerRepresentable {
	let controller: DataScannerViewController
	let active: Bool
	let reportStarted: (Bool) -> Void

	func makeUIViewController(context: Context) -> Host {
		Host(scanner: controller)
	}

	func updateUIViewController(_ host: Host, context: Context) {
		host.update(active: active, reportStarted: reportStarted)
	}

	static func dismantleUIViewController(_ host: Host, coordinator: Void) {
		host.invalidate()
	}

	/// Wait for the real sheet transition, not a queued task from controller construction.
	final class Host: UIViewController, DataScannerViewControllerDelegate {
		private let scanner: DataScannerViewController
		private var active = false
		private var appeared = false
		private var attempted = false
		private var valid = true
		private var startup: Task<Void, Never>?
		private var reportStarted: ((Bool) -> Void)?

		init(scanner: DataScannerViewController) {
			self.scanner = scanner
			super.init(nibName: nil, bundle: nil)
		}

		@available(*, unavailable)
		required init?(coder: NSCoder) { return nil }

		override func viewDidLoad() {
			super.viewDidLoad()
			addChild(scanner)
			scanner.view.translatesAutoresizingMaskIntoConstraints = false
			view.addSubview(scanner.view)
			NSLayoutConstraint.activate([
				scanner.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
				scanner.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
				scanner.view.topAnchor.constraint(equalTo: view.topAnchor),
				scanner.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
			])
			scanner.didMove(toParent: self)
			scanner.delegate = self
		}

		override func viewDidAppear(_ animated: Bool) {
			super.viewDidAppear(animated)
			appeared = true
			startIfReady()
		}

		override func viewWillDisappear(_ animated: Bool) {
			super.viewWillDisappear(animated)
			appeared = false
			stop()
		}

		func update(active: Bool, reportStarted: @escaping (Bool) -> Void) {
			self.active = active
			self.reportStarted = reportStarted
			if active { startIfReady() } else { stop() }
		}

		private func startIfReady() {
			guard valid, startup == nil,
				LabelCameraStartup.canStart(active: active, attached: appeared && viewIfLoaded?.window != nil,
					attempted: attempted) else { return }
			attempted = true
			startup = Task { @MainActor [weak self] in
				guard let self, !Task.isCancelled else { return }
				defer { startup = nil }
				guard active, appeared, valid, viewIfLoaded?.window != nil else { return }
				do {
					try scanner.startScanning()
					reportStarted?(true)
				} catch {
					reportStarted?(false)
				}
			}
		}

		private func stop() {
			startup?.cancel()
			startup = nil
			attempted = false
			if scanner.isScanning { scanner.stopScanning() }
		}

		func invalidate() {
			valid = false
			stop()
			scanner.delegate = nil
			reportStarted = nil
		}

		func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
			guard valid, active, appeared else { return }
			reportStarted?(false)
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
