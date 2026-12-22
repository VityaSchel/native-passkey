import Foundation
import Observation
import os
import PasskeyCore

struct Passkey: Identifiable {
	let credential: Credential
	let site: String
	let account: String

	var id: [UInt8] { credential.id }
	var created: Date { credential.created }

	init(_ credential: Credential) {
		self.credential = credential
		site = DisplayText.relyingParty(credential.relyingPartyID)
		account = credential.accountName ?? String(localized: "No account name")
	}
}

@MainActor
@Observable
final class AppModel {
	enum Passkeys {
		case loading
		case loaded([Passkey])
		case failed
	}

	private(set) var passkeys = Passkeys.loading
	private(set) var issues: [Issue] = []
	private(set) var isSearching = false
	private(set) var searchRequests = 0

	@ObservationIgnored var issuesDidChange: ([Issue]) -> Void = { _ in }
	@ObservationIgnored var problemDidAppear: (Issue) -> Void = { _ in }
	@ObservationIgnored private let system: any AppSystem
	@ObservationIgnored private let restartWindow: Duration
	@ObservationIgnored private let logger = Logger(subsystem: "dev.hloth.nativepasskey", category: "App")
	@ObservationIgnored private var permission: DeviceControlPermission
	@ObservationIgnored private var stopRunningKey: (@Sendable () async -> Void)?
	@ObservationIgnored private var keyGeneration = 0
	@ObservationIgnored private var lastUnexpectedEnd: ContinuousClock.Instant?
	@ObservationIgnored private var hasActivationFailed = false
	@ObservationIgnored private var keepsEnding = false
	@ObservationIgnored private var status: SystemStatus?
	@ObservationIgnored private var isRefreshing = false
	@ObservationIgnored private var needsRefresh = false
	@ObservationIgnored private var isSessionActive = false

	var isSetUp: Bool { system.isSetUp }

	private var isKeyWanted: Bool { isSessionActive && permission == .granted }

	init(system: any AppSystem, restartWindow: Duration = .seconds(60)) {
		self.system = system
		self.restartWindow = restartWindow
		permission = system.permissionAtLaunch
	}

	func start(presentingExistingProblems: Bool = true) async {
		isSessionActive = system.isSessionOnConsole
		Task { [changes = system.passkeyChanges] in
			for await _ in changes {
				await loadPasskeys()
			}
		}
		await refresh(announcing: presentingExistingProblems)
		await loadPasskeys()
	}

	func refresh(announcing: Bool = true) async {
		needsRefresh = true
		guard !isRefreshing else { return }
		isRefreshing = true
		defer { isRefreshing = false }
		var announcing = announcing
		while needsRefresh {
			needsRefresh = false
			if let checked = await system.permission() {
				permission = checked
			} else {
				logger.error("Checking the Device Control permission failed")
			}
			await updateKey()
			status = await system.status()
			updateIssues(announcing: announcing)
			announcing = true
		}
	}

	func sessionDidResignActive() async {
		isSessionActive = false
		await updateKey()
	}

	func sessionDidBecomeActive() async {
		isSessionActive = true
		await refresh()
	}

	func loadPasskeys() async {
		do {
			passkeys = .loaded(try await system.credentials().map(Passkey.init))
		} catch {
			logger.error("Reading credentials failed: \(error, privacy: .public)")
			passkeys = .failed
		}
	}

	func delete(_ passkeys: [Passkey]) async -> Bool {
		do {
			try await system.delete(passkeys.map(\.credential))
			return true
		} catch {
			logger.error("Deleting credentials failed: \(error, privacy: .public)")
			return false
		}
	}

	func resolve(_ issue: Issue) async {
		switch issue {
		case .setUp: await setUp()
		case .permission: await requestPermission()
		case .virtualKey: keepsEnding = false
		case .touchID: system.open(.touchID)
		case .background: await allowBackgroundActivity()
		}
		await refresh()
	}

	func beginSearch() {
		isSearching = true
		searchRequests += 1
	}

	func endSearch() {
		isSearching = false
	}

	private func updateIssues(announcing: Bool) {
		let current = Issue.allCases.filter {
			switch $0 {
			case .setUp: !isSetUp
			case .permission: isSetUp && permission != .granted
			case .virtualKey: permission == .granted && hasActivationFailed
			case .touchID: status?.isTouchIDUnusable == true
			case .background: isSetUp && status?.isBackgroundAllowed == false
			}
		}
		let problem = current.first { $0.stopsPasskeys && !issues.contains($0) }
		if current != issues {
			issues = current
			issuesDidChange(current)
		}
		if announcing, let problem {
			problemDidAppear(problem)
		}
	}

	private func updateKey() async {
		guard isKeyWanted else {
			keepsEnding = false
			return await stopKey()
		}
		guard stopRunningKey == nil, !keepsEnding else { return }
		keyGeneration += 1
		let generation = keyGeneration
		do {
			stopRunningKey = try await system.startKey { [weak self] in
				Task { @MainActor in await self?.keyEnded(generation) }
			}
			hasActivationFailed = false
			if !isKeyWanted {
				await stopKey()
			}
		} catch {
			if !hasActivationFailed {
				logger.fault("Starting the virtual security key failed: \(error, privacy: .public)")
			}
			hasActivationFailed = true
		}
	}

	private func keyEnded(_ generation: Int) async {
		guard generation == keyGeneration, stopRunningKey != nil else { return }
		logger.error("The virtual security key ended unexpectedly")
		keepsEnding = lastUnexpectedEnd.map { .now - $0 < restartWindow } ?? false
		lastUnexpectedEnd = .now
		await stopKey()
		if keepsEnding {
			hasActivationFailed = true
			updateIssues(announcing: true)
		} else {
			await refresh()
		}
	}

	private func stopKey() async {
		let stop = stopRunningKey
		stopRunningKey = nil
		await stop?()
	}

	private func requestPermission() async {
		if permission != .denied, await system.requestPermission() != nil { return }
		system.open(.deviceControl)
	}

	private func setUp() async {
		await registerBackgroundActivity()
		system.isSetUp = true
		updateIssues(announcing: false)
		if permission != .granted {
			await requestPermission()
		}
	}

	private func allowBackgroundActivity() async {
		await registerBackgroundActivity()
		if status?.isBackgroundAllowed != true {
			system.open(.background)
		}
	}

	private func registerBackgroundActivity() async {
		do {
			try system.registerBackgroundActivity()
		} catch {
			logger.error("Registering the background item failed: \(error, privacy: .public)")
		}
		status = await system.status()
	}
}
