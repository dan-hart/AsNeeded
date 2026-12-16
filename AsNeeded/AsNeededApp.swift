//
//  AsNeededApp.swift
//  AsNeeded
//
//  Created by Dan Hart on 9/26/22.
//

import DHLoggingKit
import StoreKit
import UIKit
import SwiftUI

#if canImport(AppIntents)
    import AppIntents
#endif

@main
struct AsNeededApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var watchConnectivityReceiver = WCReceiver()
    @StateObject private var revenueCatManager = RevenueCatManager.shared
    @StateObject private var quickActionHandler = QuickActionHandler.shared
    @State private var migrationCoordinator = MigrationCoordinator.shared
    private let logger = DHLogger.general

    init() {
		AppTips.configure()
        // Configure RevenueCat on app launch
        RevenueCatManager.shared.configure()

        // Register custom fonts for accessibility
        FontManager.registerCustomFonts()

        // Configure navigation bar appearance with default font
        let savedFontFamily = UserDefaults.standard.string(forKey: UserDefaultsKeys.selectedFontFamily)
        let fontFamily = FontFamily(rawValue: savedFontFamily ?? FontFamily.system.rawValue) ?? .system
        NavigationBarAppearanceManager.configureAppearance(for: fontFamily)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if migrationCoordinator.isComplete {
                    // Migration complete - show normal app
                    ContentView()
						.background { PostDoseReviewWindowProbe().accessibilityHidden(true) }
                        .environmentObject(watchConnectivityReceiver)
                        .environmentObject(revenueCatManager)
                        .environmentObject(quickActionHandler)
                        .onAppear {
                            logger.info("AsNeeded app launched successfully")
                            Task { @MainActor in
                                AppReviewManager.shared.recordAppLaunch()

                                // Perform daily automatic backup cleanup if needed
                                await AutomaticBackupManager.shared.performDailyCleanupIfNeeded()
                            }
                        }
                        .onOpenURL { url in
                            AppReviewManager.shared.noteDoseActivity()
                            logger.info("Received URL")
                            quickActionHandler.handleURL(url)
                        }
                } else if migrationCoordinator.hasFailed, let error = migrationCoordinator.error {
                    // Migration failed - show error screen with retry option
                    MigrationErrorView(error: error) {
                        await migrationCoordinator.retry()
                    }
                } else {
                    // Migration in progress - show loading screen
                    MigrationLoadingView()
                        .task {
                            // Run migration on first launch
                            await migrationCoordinator.runMigrationIfNeeded()
                        }
                }
            }
			.task {
				await RetiredLiveActivityCleanup.endExistingActivities()
			}
        }
        .handlesExternalEvents(matching: ["asneeded"])
    }
}

/// Use the same window as the underlying app, independent of which tab produced the receipt.
private struct PostDoseReviewWindowProbe: UIViewRepresentable {
	@Environment(\.requestReview) private var requestReview
	@Environment(\.scenePhase) private var scenePhase
	@ObservedObject private var reviews = AppReviewManager.shared
	@ObservedObject private var navigation = NavigationManager.shared
	@ObservedObject private var demo = DemoModeState.shared

	func makeUIView(context: Context) -> Probe { Probe(frame: .zero) }

	func updateUIView(_ view: Probe, context: Context) {
		view.update(id: reviews.quietReceiptID, allowed: scenePhase == .active && !demo.isEnabled,
			tab: navigation.selectedTab, request: { requestReview() })
	}

	static func dismantleUIView(_ view: Probe, coordinator: ()) { view.stop() }

	@MainActor
	final class Probe: UIView {
		private var id: UUID?
		private var tab: Int?
		private var allowed = false
		private var idle: Task<Void, Never>?
		private weak var observedWindow: UIWindow?
		private let observer = QuietReviewTouchObserver()
		private var request: () -> Void = {}

		override init(frame: CGRect) {
			super.init(frame: frame)
			isUserInteractionEnabled = false
			observer.cancelsTouchesInView = false
			observer.delaysTouchesBegan = false
			observer.delaysTouchesEnded = false
			observer.onTouch = { AppReviewManager.shared.noteDoseActivity() }
		}

		required init?(coder: NSCoder) { nil }

		override func didMoveToWindow() {
			super.didMoveToWindow()
			observedWindow?.removeGestureRecognizer(observer)
			observedWindow = window
			window?.addGestureRecognizer(observer)
			if window == nil { stop() }
		}

		func update(id: UUID?, allowed: Bool, tab: Int, request: @escaping () -> Void) {
			self.request = request
			let interrupted = (self.tab != nil && self.tab != tab) || (self.allowed && !allowed)
			self.tab = tab
			self.allowed = allowed
			if interrupted {
				// Do not synchronously publish from within a SwiftUI update.
				stop()
				Task { AppReviewManager.shared.noteDoseActivity() }
				return
			}
			guard self.id != id else { return }
			idle?.cancel()
			self.id = id
			guard let id, allowed else { return }
			idle = Task { [weak self] in
				await AppReviewManager.shared.requestAutomaticReviewAfterIdle(
					for: id, isQuiet: { [weak self] in self?.isQuiet == true },
					request: { [weak self] in self?.request() }
				)
			}
		}

		func stop() {
			idle?.cancel()
			idle = nil
			id = nil
		}

		private var isQuiet: Bool {
			guard allowed, !DemoModeState.shared.isEnabled, tab == NavigationManager.shared.selectedTab,
				QuickActionHandler.shared.pendingAction == nil,
				!UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning,
				let window, window.isKeyWindow, let scene = window.windowScene,
				scene.activationState == .foregroundActive,
				UIApplication.shared.connectedScenes.filter({ $0.activationState == .foregroundActive }).count == 1,
				let root = window.rootViewController else { return false }
			return !hasPresentationOrTransition(root)
		}

		private func hasPresentationOrTransition(_ controller: UIViewController) -> Bool {
			controller.presentedViewController != nil || controller.transitionCoordinator != nil
				|| controller.children.contains(where: hasPresentationOrTransition)
		}
	}
}

@MainActor
private final class QuietReviewTouchObserver: UIGestureRecognizer {
	var onTouch: () -> Void = {}

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
		state = .failed
		onTouch()
	}

	override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
		state = .failed
		onTouch()
	}
}
