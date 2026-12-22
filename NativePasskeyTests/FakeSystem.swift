import PasskeyCore

@MainActor
final class FakeSystem: AppSystem {
	struct Failure: Error {}

	var isSetUp = true
	var isSessionOnConsole = true
	var permissionAtLaunch = DeviceControlPermission.granted
	var isBackgroundAllowed = true
	let (passkeyChanges, passkeyChanged) = AsyncStream<Void>.makeStream()

	var answers: [DeviceControlPermission?] = []
	var isTouchIDUnusable = false
	var failsToStart = false
	var failsToRegister = false
	var failsToLoad = false
	var requestAnswer: DeviceControlPermission? = .notAsked
	var duringStart: () async -> Void = {}
	var duringRequest: () async -> Void = {}

	private(set) var runningKeys = 0
	private(set) var startedKeys = 0
	private(set) var requests = 0
	private(set) var registrations = 0
	private(set) var opened: [SystemSettings] = []
	private(set) var keyEnds: [@Sendable () -> Void] = []

	func permission() async -> DeviceControlPermission? {
		answers.count > 1 ? answers.removeFirst() : answers.first ?? permissionAtLaunch
	}

	func requestPermission() async -> DeviceControlPermission? {
		requests += 1
		await duringRequest()
		return requestAnswer
	}

	func status() async -> SystemStatus {
		SystemStatus(isTouchIDUnusable: isTouchIDUnusable, isBackgroundAllowed: isBackgroundAllowed)
	}

	func startKey(ended: @escaping @Sendable () -> Void) async throws -> @Sendable () async -> Void {
		await duringStart()
		startedKeys += 1
		guard !failsToStart else { throw Failure() }
		runningKeys += 1
		keyEnds.append(ended)
		return { await self.keyDidStop() }
	}

	func credentials() async throws -> [Credential] {
		guard !failsToLoad else { throw Failure() }
		return []
	}

	func delete(_ credentials: [Credential]) async throws {}

	func registerBackgroundActivity() throws {
		registrations += 1
		guard !failsToRegister else { throw Failure() }
		isBackgroundAllowed = true
	}

	func open(_ settings: SystemSettings) {
		opened.append(settings)
	}

	private func keyDidStop() {
		runningKeys -= 1
	}
}
