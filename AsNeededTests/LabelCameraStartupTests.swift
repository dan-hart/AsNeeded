import Testing
@testable import AsNeeded

@Suite("Label scanner camera startup")
@MainActor
struct LabelCameraStartupTests {
	@Test func waitsUntilActiveAndAttached() {
		#expect(!LabelCameraStartup.canStart(active: false, attached: true, attempted: false))
		#expect(!LabelCameraStartup.canStart(active: true, attached: false, attempted: false))
		#expect(LabelCameraStartup.canStart(active: true, attached: true, attempted: false))
		#expect(!LabelCameraStartup.canStart(active: true, attached: true, attempted: true))
	}

	@Test func newlyGrantedCameraCanBecomeAvailableAfterTwoChecks() async {
		var checks = 0
		var pauses = 0
		let result = await LabelCameraStartup.waitForAvailability {
			checks += 1
			return checks == 3
		} pause: {
			pauses += 1
		}
		#expect(result)
		#expect(checks == 3)
		#expect(pauses == 2)
	}

	@Test func unavailableCameraDoesNotWaitForever() async {
		var checks = 0
		let result = await LabelCameraStartup.waitForAvailability {
			checks += 1
			return false
		} pause: {}
		#expect(!result)
		#expect(checks == LabelCameraStartup.maximumAvailabilityChecks)
	}

	@Test func cancellationDuringWarmupDoesNotOpenCamera() async {
		let task = Task {
			await LabelCameraStartup.waitForAvailability { false } pause: { throw CancellationError() }
		}
		#expect(await task.value == false)
	}
}
