import CryptoKit
import Foundation
import Synchronization
@testable import PasskeyCore

final class MockVerification: UserVerification {
	private let state = Mutex(false)

	var isInvalidated: Bool { state.withLock { $0 } }

	func invalidate() {
		state.withLock { $0 = true }
	}
}

struct MockStoreError: Error {}

actor MockStore: CredentialStore {
	enum Operation {
		case read
		case create
		case sign
		case delete
	}

	typealias Hook = @Sendable ([Credential]) async throws -> Void

	private(set) var stored: [Credential] = []
	private(set) var deletions: [[Credential]] = []
	private(set) var signatures = 0
	private var keys: [[UInt8]: P256.Signing.PrivateKey] = [:]
	private var hooks: [Operation: Hook] = [:]

	var identifiers: [[UInt8]] { stored.map(\.id) }

	func before(_ operation: Operation, _ hook: @escaping Hook) {
		hooks[operation] = hook
	}

	func fail(_ operation: Operation) {
		before(operation) { _ in throw MockStoreError() }
	}

	func credentials() async throws -> [Credential] {
		try await hooks[.read]?([])
		return stored
	}

	func create(_ credential: Credential) async throws -> [UInt8] {
		try await hooks[.create]?([credential])
		let key = P256.Signing.PrivateKey()
		stored.append(credential)
		keys[credential.id] = key
		return Array(key.publicKey.x963Representation)
	}

	func signature(for message: [UInt8], credential: Credential, verification: MockVerification) async throws -> [UInt8] {
		try await hooks[.sign]?([credential])
		guard !verification.isInvalidated, let key = keys[credential.id] else { throw MockStoreError() }
		signatures += 1
		return Array(try key.signature(for: message).derRepresentation)
	}

	func delete(_ credentials: [Credential]) async throws {
		try await hooks[.delete]?(credentials)
		deletions.append(credentials)
		for credential in credentials {
			stored.removeAll { $0.id == credential.id }
			keys[credential.id] = nil
		}
	}
}

final class MockApproval: Approval {
	enum Behavior: Sendable {
		case approve
		case approveAfter(@Sendable () async -> Void)
		case deny
		case timeOut
		case waitForCancellation

		static let approveAfterCancellation = approveAfter(untilCancelled)
	}

	private let behavior: Mutex<Behavior>
	private let log = Mutex<[ApprovalRequest]>([])
	private let verifications = Mutex<[MockVerification]>([])

	init(_ behavior: Behavior = .approve) {
		self.behavior = Mutex(behavior)
	}

	var requests: [ApprovalRequest] { log.withLock { $0 } }
	var issued: [MockVerification] { verifications.withLock { $0 } }
	var hasOpenVerification: Bool { issued.contains { !$0.isInvalidated } }

	func set(_ newBehavior: Behavior) {
		behavior.withLock { $0 = newBehavior }
	}

	func waitForRequests() async -> Bool {
		await eventually { !self.requests.isEmpty }
	}

	func approve(_ request: ApprovalRequest) async -> ApprovalResult<MockVerification> {
		log.withLock { $0.append(request) }
		switch behavior.withLock({ $0 }) {
		case .approve:
			return approved()
		case let .approveAfter(wait):
			await wait()
			return approved()
		case .deny:
			return .denied
		case .timeOut:
			return .timedOut
		case .waitForCancellation:
			await untilCancelled()
			return .denied
		}
	}

	private func approved() -> ApprovalResult<MockVerification> {
		let verification = MockVerification()
		verifications.withLock { $0.append(verification) }
		return .approved(verification)
	}
}

@Sendable func untilCancelled() async {
	try? await Task.sleep(for: .seconds(3600))
}

@Sendable func cancelCurrentTask(_: [Credential]) {
	withUnsafeCurrentTask { $0?.cancel() }
}

actor ScriptedHandler: CTAPHIDHandler {
	private let delay: Duration
	private(set) var requests: [[UInt8]] = []
	private(set) var wasCancelled = false

	init(delay: Duration = .zero) {
		self.delay = delay
	}

	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		requests.append(request)
		if delay > .zero {
			try? await Task.sleep(for: delay)
		}
		if Task.isCancelled {
			wasCancelled = true
			return [StatusCode.keepaliveCancel.rawValue]
		}
		return [0x00] + request
	}
}

actor GatedHandler: CTAPHIDHandler {
	private(set) var requests: [[UInt8]] = []
	private(set) var cancelled: [[UInt8]] = []
	private var gates: [[UInt8]: CheckedContinuation<Void, Never>] = [:]

	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		requests.append(request)
		keepalive.status = .userPresenceNeeded
		await withCheckedContinuation { gates[request] = $0 }
		if Task.isCancelled {
			cancelled.append(request)
		}
		return [0x00] + request
	}

	func release(_ request: [UInt8]) {
		gates.removeValue(forKey: request)?.resume()
	}
}
