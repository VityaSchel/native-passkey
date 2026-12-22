import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppModelTests {
	private let system = FakeSystem()
	private let presented = Presented()

	@MainActor
	private final class Presented {
		var issues: [Issue] = []
	}

	private func makeModel() -> AppModel {
		let model = AppModel(system: system)
		model.problemDidAppear = { [presented] in presented.issues.append($0) }
		return model
	}

	private func startedModel() async -> AppModel {
		let model = makeModel()
		await model.start()
		return model
	}

	@Test func startsTheKeyWhenThePermissionIsGranted() async {
		let model = await startedModel()
		#expect(system.runningKeys == 1)
		#expect(model.issues.isEmpty)
		#expect(presented.issues.isEmpty)
	}

	@Test func asksForSetUpBeforeAnythingElse() async {
		system.isSetUp = false
		system.permissionAtLaunch = .notAsked
		system.isBackgroundAllowed = false
		let model = await startedModel()
		#expect(model.issues == [.setUp])
		#expect(system.runningKeys == 0)
		#expect(system.registrations == 0)
		#expect(system.requests == 0)
	}

	@Test(arguments: [DeviceControlPermission.denied, .notAsked])
	func stopsTheKeyAndPresentsALostPermissionOnce(lost: DeviceControlPermission) async {
		let model = await startedModel()
		system.answers = [lost]
		await model.refresh()
		await model.refresh()
		#expect(system.runningKeys == 0)
		#expect(model.issues == [.permission])
		#expect(presented.issues == [.permission])
	}

	@Test func presentsThePermissionAgainWhenItIsLostAgain() async {
		let model = await startedModel()
		for answer in [DeviceControlPermission.denied, .granted, .notAsked] {
			system.answers = [answer]
			await model.refresh()
		}
		#expect(presented.issues == [.permission, .permission])
		#expect(system.runningKeys == 0)
		#expect(system.startedKeys == 2)
	}

	@Test func presentsAPermissionMissingAtLaunch() async {
		system.permissionAtLaunch = .denied
		_ = await startedModel()
		#expect(presented.issues == [.permission])
	}

	@Test func doesNotPresentAProblemThatExistedBeforeATakeover() async {
		system.permissionAtLaunch = .denied
		let model = makeModel()
		await model.start(presentingExistingProblems: false)
		#expect(model.issues == [.permission])
		#expect(presented.issues.isEmpty)
	}

	@Test func presentsAPermissionLostDuringTheFirstCheckOfATakeover() async {
		let model = makeModel()
		system.answers = [.granted, .denied]
		system.duringStart = { await model.refresh() }
		await model.start(presentingExistingProblems: false)
		#expect(model.issues == [.permission])
		#expect(presented.issues == [.permission])
	}

	@Test func presentsAPermissionLostAfterATakeover() async {
		let model = makeModel()
		await model.start(presentingExistingProblems: false)
		system.answers = [.denied]
		await model.refresh()
		#expect(presented.issues == [.permission])
	}

	@Test func keepsTheKeyWhenThePermissionCannotBeChecked() async {
		system.answers = [nil]
		let model = await startedModel()
		#expect(system.runningKeys == 1)
		#expect(model.issues.isEmpty)
	}

	@Test func presentsAKeyThatDoesNotStartAndRecovers() async {
		system.failsToStart = true
		let model = await startedModel()
		await model.resolve(.virtualKey)
		#expect(model.issues == [.virtualKey])
		#expect(presented.issues == [.virtualKey])
		system.failsToStart = false
		await model.resolve(.virtualKey)
		#expect(model.issues.isEmpty)
		#expect(system.runningKeys == 1)
	}

	@Test func blamesThePermissionForAKeyThatFailedBeforeItWasLost() async {
		system.failsToStart = true
		let model = await startedModel()
		system.answers = [.denied]
		await model.refresh()
		#expect(model.issues == [.permission])
	}

	@Test func restartsAKeyThatEndedUnexpectedly() async {
		let model = await startedModel()
		system.keyEnds[0]()
		#expect(await eventually { system.startedKeys == 2 })
		#expect(system.runningKeys == 1)
		#expect(model.issues.isEmpty)
		#expect(presented.issues.isEmpty)
	}

	@Test func reportsAKeyThatKeepsEnding() async {
		let model = await startedModel()
		system.keyEnds[0]()
		#expect(await eventually { system.startedKeys == 2 })
		system.keyEnds[1]()
		#expect(await eventually { model.issues == [.virtualKey] })
		#expect(system.startedKeys == 2)
		#expect(system.runningKeys == 0)
		#expect(presented.issues == [.virtualKey])
	}

	@Test func keepsAKeyThatKeepsEndingStoppedUntilItIsTriedAgain() async {
		let model = await startedModel()
		system.keyEnds[0]()
		#expect(await eventually { system.startedKeys == 2 })
		system.keyEnds[1]()
		#expect(await eventually { model.issues == [.virtualKey] })
		await model.refresh()
		#expect(model.issues == [.virtualKey])
		#expect(system.startedKeys == 2)
		await model.resolve(.virtualKey)
		#expect(model.issues.isEmpty)
		#expect(system.runningKeys == 1)
	}

	@Test func startsAKeyThatKeptEndingWhenItsSessionReturns() async {
		let model = await startedModel()
		system.keyEnds[0]()
		#expect(await eventually { system.startedKeys == 2 })
		system.keyEnds[1]()
		#expect(await eventually { model.issues == [.virtualKey] })
		await model.sessionDidResignActive()
		await model.sessionDidBecomeActive()
		#expect(model.issues.isEmpty)
		#expect(system.runningKeys == 1)
	}

	@Test func restartsAKeyThatEndsAgainLater() async {
		let model = AppModel(system: system, restartWindow: .zero)
		await model.start()
		for end in 0..<2 {
			system.keyEnds[end]()
			#expect(await eventually { system.startedKeys == end + 2 })
		}
		#expect(model.issues.isEmpty)
	}

	@Test func ignoresTheEndOfAKeyItReplaced() async {
		let model = await startedModel()
		system.answers = [.denied]
		await model.refresh()
		system.answers = [.granted]
		await model.refresh()
		system.keyEnds[0]()
		#expect(await !eventually { system.startedKeys == 3 })
		#expect(system.runningKeys == 1)
	}

	@Test func startsOnlyOneKey() async {
		let model = await startedModel()
		await model.refresh()
		await model.refresh()
		#expect(system.startedKeys == 1)
	}

	@Test func offersTheKeyOnlyToTheActiveSession() async {
		let model = await startedModel()
		await model.sessionDidResignActive()
		#expect(system.runningKeys == 0)
		await model.refresh()
		#expect(system.runningKeys == 0)
		await model.sessionDidBecomeActive()
		#expect(system.runningKeys == 1)
	}

	@Test func waitsForItsSessionWhenLaunchedInTheBackground() async {
		system.isSessionOnConsole = false
		let model = await startedModel()
		#expect(system.startedKeys == 0)
		await model.sessionDidBecomeActive()
		#expect(system.runningKeys == 1)
	}

	@Test func stopsAKeyThatStartedAfterItsSessionBecameInactive() async {
		let model = makeModel()
		system.duringStart = { await model.sessionDidResignActive() }
		await model.start()
		#expect(system.startedKeys == 1)
		#expect(system.runningKeys == 0)
	}

	@Test func noticesAPermissionLostWhileTheSessionWasInactive() async {
		let model = await startedModel()
		await model.sessionDidResignActive()
		system.answers = [.denied]
		await model.sessionDidBecomeActive()
		#expect(model.issues == [.permission])
		#expect(system.startedKeys == 1)
	}

	@Test func checksAgainWhenSomethingChangesDuringACheck() async {
		let model = makeModel()
		system.answers = [.granted, .denied]
		system.duringStart = { await model.refresh() }
		await model.start()
		#expect(system.runningKeys == 0)
		#expect(model.issues == [.permission])
	}

	@Test func setUpRegistersAndRequestsWithoutPresentingTheRequestAsAProblem() async {
		system.isSetUp = false
		system.permissionAtLaunch = .notAsked
		system.isBackgroundAllowed = false
		let model = await startedModel()
		system.duringRequest = { await model.refresh() }
		await model.resolve(.setUp)
		#expect(system.isSetUp)
		#expect(system.registrations == 1)
		#expect(system.requests == 1)
		#expect(system.opened.isEmpty)
		#expect(model.issues == [.permission])
		#expect(presented.issues.isEmpty)
	}

	@Test func setUpShowsTheBackgroundItemItRegistered() async {
		system.isSetUp = false
		system.isBackgroundAllowed = false
		let model = await startedModel()
		var changes: [[Issue]] = []
		model.issuesDidChange = { changes.append($0) }
		await model.resolve(.setUp)
		#expect(changes == [[]])
	}

	@Test func followsASessionThatChangesBeforeTheStart() async {
		system.isSessionOnConsole = false
		let model = makeModel()
		system.isSessionOnConsole = true
		await model.start()
		#expect(system.runningKeys == 1)
	}

	@Test func setUpContinuesWhenRegisteringFails() async {
		system.isSetUp = false
		system.failsToRegister = true
		system.isBackgroundAllowed = false
		let model = await startedModel()
		await model.resolve(.setUp)
		#expect(model.issues == [.background])
	}

	@Test func opensSettingsForADeniedPermission() async {
		system.permissionAtLaunch = .denied
		let model = await startedModel()
		await model.resolve(.permission)
		#expect(system.opened == [.deviceControl])
		#expect(system.requests == 0)
	}

	@Test func requestsThePermissionAgainAfterARemoval() async {
		system.permissionAtLaunch = .notAsked
		let model = await startedModel()
		await model.resolve(.permission)
		#expect(system.requests == 1)
		#expect(system.opened.isEmpty)
	}

	@Test func opensSettingsWhenThePermissionCannotBeRequested() async {
		system.permissionAtLaunch = .notAsked
		system.requestAnswer = nil
		let model = await startedModel()
		await model.resolve(.permission)
		#expect(system.opened == [.deviceControl])
	}

	@Test func registersAMissingBackgroundItem() async {
		system.isBackgroundAllowed = false
		let model = await startedModel()
		#expect(model.issues == [.background])
		await model.resolve(.background)
		#expect(model.issues.isEmpty)
		#expect(system.registrations == 1)
		#expect(system.opened.isEmpty)
	}

	@Test func opensSettingsWhenRegisteringTheBackgroundItemFails() async {
		system.isBackgroundAllowed = false
		system.failsToRegister = true
		let model = await startedModel()
		await model.resolve(.background)
		#expect(system.registrations == 1)
		#expect(system.opened == [.background])
		#expect(model.issues == [.background])
	}

	@Test func warnsAboutTouchIDWithoutPresentingIt() async {
		system.isTouchIDUnusable = true
		let model = await startedModel()
		#expect(model.issues == [.touchID])
		#expect(presented.issues.isEmpty)
		#expect(system.runningKeys == 1)
	}

	@Test func reloadsPasskeysThatFailedToLoadWhenTheyChange() async {
		system.failsToLoad = true
		let model = await startedModel()
		#expect(model.passkeys.hasFailed)
		system.failsToLoad = false
		system.passkeyChanged.yield()
		#expect(await eventually { !model.passkeys.hasFailed })
	}

	private func eventually(_ condition: () -> Bool) async -> Bool {
		for _ in 0..<200 {
			if condition() { return true }
			await Task.yield()
		}
		return condition()
	}
}

private extension AppModel.Passkeys {
	var hasFailed: Bool {
		if case .failed = self { true } else { false }
	}
}
