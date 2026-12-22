import Foundation

enum LabelCameraStartup {
	static let maximumAvailabilityChecks = 9

	/// A permission callback can return before the presenting scene or UIKit host is ready.
	static func canStart(active: Bool, attached: Bool, attempted: Bool) -> Bool {
		active && attached && !attempted
	}

	@MainActor
	static func waitForAvailability(
		isAvailable: () -> Bool,
		pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(150)) }
	) async -> Bool {
		for check in 0..<maximumAvailabilityChecks {
			guard !Task.isCancelled else { return false }
			if isAvailable() { return true }
			guard check + 1 < maximumAvailabilityChecks else { break }
			do { try await pause() } catch { return false }
		}
		return false
	}
}
