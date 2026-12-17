import Foundation
import SwiftUI


@MainActor
final class AppReviewManager: ObservableObject {
    static let shared = AppReviewManager()

    // MARK: - Constants

    private let minimumLaunchCount = 3
    private let minimumEventsCount = 2
	private static let automaticCooldown: TimeInterval = 120 * 86_400

	private let now: () -> Date
	private var didRecordLaunch = false
	private var receiptID: UUID?
	@Published private(set) var quietReceiptID: UUID?

	private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
		self.defaults = defaults
		self.now = now
	}

    // MARK: - User Preferences

    var hasOptedOutOfReviews: Bool {
        get { defaults.bool(forKey: AsNeeded.UserDefaultsKeys.hasUserOptedOutOfReviews) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: AsNeeded.UserDefaultsKeys.hasUserOptedOutOfReviews)
        }
    }

    // MARK: - Engagement Tracking

    /// Call this when the app launches
    func recordAppLaunch() {
        guard !didRecordLaunch else { return }
		didRecordLaunch = true
        let currentDate = now()
        let calendar = Calendar.current

        // Increment launch count
        let currentLaunchCount = defaults.integer(forKey: AsNeeded.UserDefaultsKeys.appLaunchCount)
        defaults.set(currentLaunchCount + 1, forKey: AsNeeded.UserDefaultsKeys.appLaunchCount)
        // Update consecutive days tracking
        updateConsecutiveDaysTracking(for: currentDate, calendar: calendar)

        // Update last use date
        defaults.set(currentDate, forKey: AsNeeded.UserDefaultsKeys.lastAppUseDate)
    }

	/// A new dose attempt or interaction invalidates the previous opportunity.
	func noteDoseActivity() {
		receiptID = nil
		if quietReceiptID != nil { quietReceiptID = nil }
	}

	/// Track engagement only. Persistence never initiates presentation.
	func recordMedicationEvent() {
		let key = UserDefaultsKeys.medicationEventsCount
		defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
	}

	/// Only a visible regular-dose receipt can open a rating opportunity.
	func noteDoseReceiptPresented(_ id: UUID) {
		noteDoseActivity()
		if isEligibleForAutomaticReview { receiptID = id }
	}

	/// The existing confirmation timer calls this after clearing Undo from the UI.
	func noteDoseReceiptExpired(_ id: UUID) {
		guard receiptID == id, quietReceiptID == nil else { return }
		quietReceiptID = id
	}

	func noteDoseReceiptInterrupted(_ id: UUID) {
		if receiptID == id { noteDoseActivity() }
	}

	func requestAutomaticReviewAfterIdle(
		for id: UUID,
		wait: @MainActor (_ remainsQuiet: @MainActor () -> Bool) async throws -> Void = { remainsQuiet in
			// The two-second wait includes time for the receipt animation to settle.
			// Keep checking that no other presentation starts during the remaining dwell.
			let end = ContinuousClock.now + .seconds(2)
			try await Task.sleep(for: .milliseconds(750))
			while ContinuousClock.now < end {
				guard remainsQuiet() else { throw CancellationError() }
				try await Task.sleep(for: .milliseconds(250))
			}
		},
		isQuiet: @escaping () -> Bool,
		request: () -> Void
	) async {
		func remainsQuiet() -> Bool {
			!Task.isCancelled && quietReceiptID == id && isEligibleForAutomaticReview && isQuiet()
		}
		guard quietReceiptID == id else { return }
		defer { noteDoseReceiptInterrupted(id) }
		do { try await wait(remainsQuiet) } catch { return }
		guard remainsQuiet() else { return }
		recordReviewRequest()
		request()
	}

	private var isEligibleForAutomaticReview: Bool {
		guard didRecordLaunch, !hasOptedOutOfReviews,
			defaults.integer(forKey: UserDefaultsKeys.appLaunchCount) >= minimumLaunchCount,
			defaults.integer(forKey: UserDefaultsKeys.medicationEventsCount) >= minimumEventsCount else { return false }
		let last = defaults.object(forKey: UserDefaultsKeys.lastReviewRequestDate) as? Date
		return last.map { now().timeIntervalSince($0) >= Self.automaticCooldown } ?? true
	}

    // MARK: - Private Methods

    private func updateConsecutiveDaysTracking(for currentDate: Date, calendar: Calendar) {
        let lastUseDate = defaults.object(forKey: AsNeeded.UserDefaultsKeys.lastAppUseDate) as? Date
        let currentConsecutiveDays = defaults.integer(forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)

        if let lastUse = lastUseDate {
            let daysBetween = calendar.dateComponents([.day], from: lastUse, to: currentDate).day ?? 0

            if daysBetween == 1 {
                // Consecutive day usage
                defaults.set(currentConsecutiveDays + 1, forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)
            } else if daysBetween > 1 {
                // Streak broken, reset to 1
                defaults.set(1, forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)
            }
            // If daysBetween == 0, it's the same day, don't change consecutive count
        } else {
            // First time using the app
            defaults.set(1, forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)
        }
    }

    // MARK: - Review Request Logic

    private func recordReviewRequest() {
        defaults.set(now(), forKey: AsNeeded.UserDefaultsKeys.lastReviewRequestDate)
    }

    // MARK: - Manual Review Request

	/// Open the App Store write-review page for this explicit user action.
	func requestManualReview() async {
		guard let url = AppURLs.appStoreReview else { return }
		recordReviewRequest()
		await UIApplication.shared.open(url)
	}

	/// Manual rating is independent of the automatic rating opt-out.
	func canMakeReviewRequest() -> Bool {
		AppURLs.appStoreReview != nil
	}

    // MARK: - Settings and Debug Info

    func getEngagementStats() -> (launches: Int, events: Int, consecutiveDays: Int, lastRequest: Date?) {
        let launches = defaults.integer(forKey: AsNeeded.UserDefaultsKeys.appLaunchCount)
        let events = defaults.integer(forKey: AsNeeded.UserDefaultsKeys.medicationEventsCount)
        let consecutiveDays = defaults.integer(forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)
        let lastRequest = defaults.object(forKey: AsNeeded.UserDefaultsKeys.lastReviewRequestDate) as? Date

        return (launches, events, consecutiveDays, lastRequest)
    }

    func resetReviewPreferences() {
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.hasUserOptedOutOfReviews)
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.lastReviewRequestDate)
        hasOptedOutOfReviews = false
    }

    func resetEngagementTracking() {
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.appLaunchCount)
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.medicationEventsCount)
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.consecutiveDaysOfUse)
        defaults.removeObject(forKey: AsNeeded.UserDefaultsKeys.lastAppUseDate)
    }
}
