@testable import AsNeeded
import Combine
import Foundation
import Testing

@Suite("NavigationManager Tests", .tags(.navigation, .unit))
struct NavigationManagerTests {
	private let preferences: IsolatedTestPreferences
	private let navigation: NavigationManager

	@MainActor
	init() throws {
		let preferences = try IsolatedTestPreferences()
		self.preferences = preferences
		navigation = NavigationManager(defaults: preferences.defaults)
	}

	@Test("Add Medication from Trends replaces a deferred destination and opens only once")
	@MainActor
	func addFromEmptyTrends() {
		navigation.selectedTab = 2
		let previous = navigation.medicationRootRequestID
		navigation.pendingLogMedicationID = UUID().uuidString
		navigation.shouldShowLogDoseChooser = true
		navigation.pendingMedicationDetail = UUID().uuidString
		navigation.navigateToAddMedication()
		#expect(navigation.shouldShowAddMedication)
		#expect(navigation.selectedTab == 0)
		#expect(navigation.medicationRootRequestID != previous)
		#expect(navigation.pendingLogMedicationID == nil)
		#expect(!navigation.shouldShowLogDoseChooser)
		#expect(navigation.pendingMedicationDetail == nil)
		navigation.clearAddMedicationNavigation()
		#expect(!navigation.shouldShowAddMedication)
	}

    @MainActor
    private func resetNavigationManager() {
        let manager = navigation
        manager.selectedTab = 0
        manager.clearHistoryNavigation()
    }

    @Test("NavigationManager starts with a valid selected tab")
    @MainActor
    func validSelectedTab() {
        let manager = navigation
        #expect(manager.selectedTab >= 0, "Initial selected tab should be valid")
    }

    @Test("Initial state can be reset to defaults")
    @MainActor
    func initialState() {
        resetNavigationManager()
        let manager = navigation

        #expect(manager.selectedTab == 0)
        #expect(manager.historyTargetDate == nil)
        #expect(manager.historyTargetMedicationID == nil)
    }

    @Test("Navigate to history without parameters sets tab only")
    @MainActor
    func navigateToHistoryWithoutParameters() {
        resetNavigationManager()
        let manager = navigation

        manager.navigateToHistory()

        #expect(manager.selectedTab == 1)
        #expect(manager.historyTargetDate == nil)
        #expect(manager.historyTargetMedicationID == nil)
    }

    @Test("Navigate to history with date sets date and tab")
    @MainActor
    func navigateToHistoryWithDate() {
        resetNavigationManager()
        let manager = navigation
        let testDate = Date()

        manager.navigateToHistory(date: testDate)

        #expect(manager.selectedTab == 1)
        #expect(manager.historyTargetDate == testDate)
        #expect(manager.historyTargetMedicationID == nil)
    }

    @Test("Navigate to history with medication ID sets ID and tab")
    @MainActor
    func navigateToHistoryWithMedicationID() {
        resetNavigationManager()
        let manager = navigation
        let testID = UUID().uuidString

        manager.navigateToHistory(medicationID: testID)

        #expect(manager.selectedTab == 1)
        #expect(manager.historyTargetDate == nil)
        #expect(manager.historyTargetMedicationID == testID)
    }

    @Test("Navigate to history with both date and medication ID")
    @MainActor
    func navigateToHistoryWithBothParameters() {
        resetNavigationManager()
        let manager = navigation
        let testDate = Date()
        let testID = UUID().uuidString

        manager.navigateToHistory(date: testDate, medicationID: testID)

        #expect(manager.selectedTab == 1)
        #expect(manager.historyTargetDate == testDate)
        #expect(manager.historyTargetMedicationID == testID)
    }

    @Test("Clear history navigation resets target values")
    @MainActor
    func testClearHistoryNavigation() {
        resetNavigationManager()
        let manager = navigation
        let testDate = Date()
        let testID = UUID().uuidString

        // Set some values
        manager.navigateToHistory(date: testDate, medicationID: testID)

        // Clear navigation
        manager.clearHistoryNavigation()

        #expect(manager.historyTargetDate == nil)
        #expect(manager.historyTargetMedicationID == nil)
        // Note: selectedTab should remain unchanged
        #expect(manager.selectedTab == 1)
    }

    @Test("Tab selection persists after clearing navigation")
    @MainActor
    func tabSelectionPersistsAfterClear() {
        resetNavigationManager()
        let manager = navigation

        manager.navigateToHistory(date: Date(), medicationID: "test-id")
        let tabAfterNavigation = manager.selectedTab

        manager.clearHistoryNavigation()

        #expect(manager.selectedTab == tabAfterNavigation)
    }
}
