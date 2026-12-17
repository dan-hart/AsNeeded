// AppReviewManagerTests.swift
// Unit tests for AppReviewManager opt-out logic

@testable import AsNeeded
import Foundation
import Testing

@MainActor
@Suite("AppReviewManager Review Opt-Out Tests")
struct AppReviewManagerTests {
	private let preferences: IsolatedTestPreferences

	init() throws { preferences = try IsolatedTestPreferences() }

	private func createTestManager() -> AppReviewManager {
		AppReviewManager(defaults: preferences.defaults)
	}

    // MARK: - Opt-Out Preference Tests

    @Test("User can opt out of reviews")
    func userCanOptOut() {
        let manager = createTestManager()

        // Initially not opted out
        #expect(manager.hasOptedOutOfReviews == false, "User should not be opted out by default")

        // Opt out
        manager.hasOptedOutOfReviews = true

        // Verify opt-out persisted
        #expect(manager.hasOptedOutOfReviews == true, "User should be opted out after setting")
    }

    @Test("Reset preferences clears opt-out")
    func resetPreferencesClearsOptOut() {
        let manager = createTestManager()

        // Opt out
        manager.hasOptedOutOfReviews = true
        #expect(manager.hasOptedOutOfReviews == true)

        // Reset
        manager.resetReviewPreferences()

        // Verify opt-out cleared
        #expect(manager.hasOptedOutOfReviews == false, "Opt-out should be cleared after reset")
    }

    // MARK: - Manual Review Request Tests

    @Test("Manual review requests always allowed regardless of opt-out")
    func manualReviewBypassesOptOut() {
        let manager = createTestManager()

        // Opt out of reviews
        manager.hasOptedOutOfReviews = true

        // Manual requests should still be allowed
        #expect(manager.canMakeReviewRequest() == true, "Manual review requests should bypass opt-out")
    }

    @Test("Manual review requests allowed when not opted out")
    func manualReviewWhenNotOptedOut() {
        let manager = createTestManager()

        // Not opted out
        manager.hasOptedOutOfReviews = false

        // Manual requests should be allowed
        #expect(manager.canMakeReviewRequest() == true, "Manual review requests should be allowed when not opted out")
    }

    // MARK: - CTA Visibility Tests

    @Test("Review CTAs always visible via ReviewService")
    func cTAsAlwaysVisible() {
        let manager = createTestManager()
        let reviewService = ReviewService.shared

        // CTAs should be visible when not opted out
        manager.hasOptedOutOfReviews = false
        #expect(reviewService.canShowReviewButtons == true, "CTAs should be visible when not opted out")

        // CTAs should still be visible when opted out
        manager.hasOptedOutOfReviews = true
        #expect(reviewService.canShowReviewButtons == true, "CTAs should remain visible even when opted out")
    }

    // MARK: - Engagement Tracking Tests

    @Test("Engagement stats track correctly")
    func engagementTracking() {
        let manager = createTestManager()

        // Record engagement
        manager.recordAppLaunch()
        manager.recordMedicationEvent()

        // Get stats
        let stats = manager.getEngagementStats()

        // Verify tracking
        #expect(stats.launches == 1, "Launch count should be tracked")
        #expect(stats.events == 1, "Event count should be tracked")
    }

    @Test("Reset engagement tracking clears all stats")
    func testResetEngagementTracking() {
        let manager = createTestManager()

        // Record engagement
        manager.recordAppLaunch()
        manager.recordMedicationEvent()

        // Reset tracking
        manager.resetEngagementTracking()

        // Get stats
        let stats = manager.getEngagementStats()

        // Verify all cleared
        #expect(stats.launches == 0, "Launches should be 0 after reset")
        #expect(stats.events == 0, "Events should be 0 after reset")
        #expect(stats.consecutiveDays == 0, "Consecutive days should be 0 after reset")
    }

    // MARK: - Consecutive Days Tracking Tests

    @Test("Consecutive days tracking starts at 1 on first use")
    func consecutiveDaysInitial() {
        let manager = createTestManager()

        // First app launch
        manager.recordAppLaunch()

        // Check consecutive days
        let stats = manager.getEngagementStats()
        #expect(stats.consecutiveDays == 1, "Consecutive days should be 1 on first use")
    }

    // MARK: - Integration Tests

    @Test("Complete opt-out flow preserves manual review access")
    func completeOptOutFlow() {
        let manager = createTestManager()
        let reviewService = ReviewService.shared

        // Initial state: not opted out
        #expect(manager.hasOptedOutOfReviews == false)
        #expect(reviewService.canShowReviewButtons == true)
        #expect(manager.canMakeReviewRequest() == true)

        // User opts out
        manager.hasOptedOutOfReviews = true

        // Verify: CTAs still visible, manual requests still allowed
        #expect(reviewService.canShowReviewButtons == true, "CTAs should remain visible after opt-out")
        #expect(manager.canMakeReviewRequest() == true, "Manual requests should still work after opt-out")
    }

    @Test("Engagement stats persist across opt-out changes")
    func engagementPersistsAcrossOptOut() {
        let manager = createTestManager()

        // Record engagement
        manager.recordAppLaunch()
        manager.recordAppLaunch()
        manager.recordMedicationEvent()

        // Get initial stats
        let initialStats = manager.getEngagementStats()
        let initialLaunches = initialStats.launches
        let initialEvents = initialStats.events

        // Opt out and back in
        manager.hasOptedOutOfReviews = true
        manager.hasOptedOutOfReviews = false

        // Get final stats
        let finalStats = manager.getEngagementStats()

        // Verify stats unchanged by opt-out
        #expect(finalStats.launches == initialLaunches, "Launch count should persist through opt-out changes")
        #expect(finalStats.events == initialEvents, "Event count should persist through opt-out changes")
    }

    @Test("Review service always returns true for CTA visibility")
    func reviewServiceCTAVisibility() {
        let reviewService = ReviewService.shared

        // Should always return true
        #expect(reviewService.canShowReviewButtons == true, "Review service should always show CTAs")

        // Even after multiple checks
        _ = reviewService.canShowReviewButtons
        _ = reviewService.canShowReviewButtons
        #expect(reviewService.canShowReviewButtons == true, "Review service should consistently show CTAs")
    }
	@Test("Review preferences and engagement are isolated and persist within their domain")
	func isolatedPreferenceDomains() throws {
		let manager = createTestManager()
		let otherPreferences = try IsolatedTestPreferences()
		let other = AppReviewManager(defaults: otherPreferences.defaults)
		manager.hasOptedOutOfReviews = true
		manager.recordAppLaunch()
		manager.recordMedicationEvent()
		#expect(!other.hasOptedOutOfReviews)
		#expect(other.getEngagementStats().launches == 0)
		#expect(other.getEngagementStats().events == 0)
		let reloaded = createTestManager()
		#expect(reloaded.hasOptedOutOfReviews)
		#expect(reloaded.getEngagementStats().launches == 1)
		#expect(reloaded.getEngagementStats().events == 1)
		other.resetReviewPreferences()
		other.resetEngagementTracking()
		#expect(manager.hasOptedOutOfReviews)
		#expect(manager.getEngagementStats().events == 1)
	}

	private func eligibleManager(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> AppReviewManager {
		preferences.defaults.set(2, forKey: UserDefaultsKeys.appLaunchCount)
		preferences.defaults.set(1, forKey: UserDefaultsKeys.medicationEventsCount)
		let manager = AppReviewManager(defaults: preferences.defaults, now: { now })
		manager.recordAppLaunch()
		manager.recordMedicationEvent()
		return manager
	}

	@Test("No automatic request before the receipt expires; expiry permits one idle request")
	func expiryStartsDwell() async {
		let manager = eligibleManager()
		let id = UUID()
		var requests = 0
		var waits = 0
		manager.noteDoseReceiptPresented(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in waits += 1 }, isQuiet: { true }, request: { requests += 1 })
		#expect(requests == 0 && waits == 0)
		manager.noteDoseReceiptExpired(UUID())
		#expect(manager.quietReceiptID == nil)
		manager.noteDoseReceiptExpired(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in waits += 1 }, isQuiet: { true }, request: { requests += 1 })
		#expect(manager.quietReceiptID == nil)
		manager.noteDoseReceiptExpired(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in waits += 1 }, isQuiet: { true }, request: { requests += 1 })
		#expect(requests == 1 && waits == 1)
		#expect(manager.getEngagementStats().lastRequest != nil)
	}

	@Test("The default idle dwell requests after two seconds, not while Undo is visible")
	func defaultIdleDwell() async throws {
		let manager = eligibleManager()
		let receipt = UUID()
		manager.noteDoseReceiptPresented(receipt)
		await manager.requestAutomaticReviewAfterIdle(for: receipt, isQuiet: { true },
			request: { Issue.record("A still-visible receipt cannot prompt") })
		manager.noteDoseReceiptExpired(receipt)
		let started = ContinuousClock.now
		var requestedAfter: Duration?
		let task = Task {
			await manager.requestAutomaticReviewAfterIdle(for: receipt, isQuiet: { true },
				request: { requestedAfter = started.duration(to: .now) })
		}
		defer { task.cancel() }
		while requestedAfter == nil, started.duration(to: .now) < .seconds(6) {
			try await Task.sleep(for: .milliseconds(100))
		}
		let elapsed = try #require(requestedAfter)
		#expect(elapsed >= .seconds(2))
		#expect(elapsed < .seconds(6))
	}

	@Test("Manual dismissal, Undo and a new dose invalidate old receipt timers")
	func receiptInterruption() async {
		let manager = eligibleManager()
		let dismissed = UUID(), undone = UUID(), older = UUID()
		manager.noteDoseReceiptPresented(dismissed)
		manager.noteDoseReceiptInterrupted(dismissed)
		manager.noteDoseReceiptExpired(dismissed)
		#expect(manager.quietReceiptID == nil)

		manager.noteDoseReceiptPresented(undone)
		manager.noteDoseActivity()
		manager.noteDoseReceiptExpired(undone)
		#expect(manager.quietReceiptID == nil)

		manager.noteDoseReceiptPresented(older)
		manager.noteDoseReceiptExpired(older)
		let newer = UUID()
		await manager.requestAutomaticReviewAfterIdle(for: older, wait: { _ in
			manager.noteDoseActivity()
			manager.noteDoseReceiptPresented(newer)
			manager.noteDoseReceiptExpired(newer)
		}, isQuiet: { true }, request: { Issue.record("A superseded dose must not request a review") })
		#expect(manager.quietReceiptID == newer)
		#expect(manager.getEngagementStats().lastRequest == nil)
	}

	@Test("Automatic rating rechecks quiet presentation and opt-out during the dwell")
	func rechecksAfterIdle() async {
		let manager = eligibleManager()
		let id = UUID()
		manager.noteDoseReceiptPresented(id)
		manager.noteDoseReceiptExpired(id)
		var quiet = true
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { remainsQuiet in
			#expect(remainsQuiet())
			quiet = false
			#expect(!remainsQuiet())
		}, isQuiet: { quiet }, request: { Issue.record("The app is not quiet") })
		#expect(manager.getEngagementStats().lastRequest == nil)

		manager.hasOptedOutOfReviews = true
		manager.noteDoseReceiptPresented(id)
		manager.noteDoseReceiptExpired(id)
		#expect(manager.quietReceiptID == nil)
		manager.hasOptedOutOfReviews = false
		manager.noteDoseReceiptPresented(id)
		manager.noteDoseReceiptExpired(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in manager.hasOptedOutOfReviews = true },
			isQuiet: { true }, request: { Issue.record("The user opted out") })
		#expect(manager.getEngagementStats().lastRequest == nil)
	}

	@Test("A cancelled dwell does not request; cooldown applies at the next receipt")
	func cancelledDwellAndCooldown() async {
		let time = Date(timeIntervalSince1970: 1_800_000_000)
		let manager = eligibleManager(now: time)
		let id = UUID()
		manager.noteDoseReceiptPresented(id)
		manager.noteDoseReceiptExpired(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in throw CancellationError() },
			isQuiet: { true }, request: { Issue.record("A cancelled dwell cannot prompt") })
		#expect(manager.getEngagementStats().lastRequest == nil)

		manager.noteDoseReceiptPresented(id)
		manager.noteDoseReceiptExpired(id)
		await manager.requestAutomaticReviewAfterIdle(for: id, wait: { _ in }, isQuiet: { true }, request: {})
		#expect(manager.getEngagementStats().lastRequest == time)
		manager.noteDoseReceiptPresented(UUID())
		manager.noteDoseReceiptExpired(id)
		#expect(manager.quietReceiptID == nil)

		let later = AppReviewManager(defaults: preferences.defaults, now: { time.addingTimeInterval(120 * 86_400) })
		later.recordAppLaunch()
		later.noteDoseReceiptPresented(id)
		later.noteDoseReceiptExpired(id)
		#expect(later.quietReceiptID == id)
	}
}
