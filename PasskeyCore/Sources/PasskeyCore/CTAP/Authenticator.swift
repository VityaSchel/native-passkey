import CryptoKit
import Foundation
import os

public actor Authenticator<Store: CredentialStore, Approver: Approval>: CTAPHIDHandler where Store.Verification == Approver.Verification {
	struct Timing {
		var approvalTimeout = Duration.seconds(120)
		var nextAssertionTimeout = Duration.seconds(30)
		var missingProbeLifetime = Duration.seconds(5)
		var repeatedDenialWindow = Duration.seconds(2)
	}

	private enum Command: UInt8 {
		case makeCredential = 0x01
		case getAssertion = 0x02
		case getInfo = 0x04
		case getNextAssertion = 0x08
		case selection = 0x0B
	}

	private let store: Store
	private let approval: Approver
	private let timing: Timing
	private let logger = Logger(subsystem: "dev.hloth.nativepasskey", category: "CTAP")
	private let signposter = OSSignposter(subsystem: "dev.hloth.nativepasskey", category: "CTAP")
	private var isBusy = false
	private var missingProbe: (relyingPartyID: String, deadline: ContinuousClock.Instant)?
	private var pendingAssertions: (responses: [[CBOR: CBOR]], deadline: ContinuousClock.Instant)?
	private var denied: (request: [UInt8], deadline: ContinuousClock.Instant)?
	private var isRefusalFinal = false

	public init(store: Store, approval: Approver) {
		self.init(store: store, approval: approval, timing: Timing())
	}

	init(store: Store, approval: Approver, timing: Timing) {
		self.store = store
		self.approval = approval
		self.timing = timing
	}

	public func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		guard let rawCommand = request.first, let command = Command(rawValue: rawCommand) else {
			return [StatusCode.invalidCommand.rawValue]
		}
		if command != .getNextAssertion {
			pendingAssertions = nil
		}
		guard !isBusy else { return [StatusCode.channelBusy.rawValue] }
		isBusy = true
		defer { isBusy = false }
		if let denied, denied.request == request, denied.deadline > .now {
			self.denied = nil
			logger.notice("Command \(rawCommand) repeats a refused request and is cancelled without asking")
			return [StatusCode.keepaliveCancel.rawValue]
		}
		isRefusalFinal = false

		do throws(StatusCode) {
			let parameters = try Self.parameters(Array(request.dropFirst()))
			let response: CBOR? = switch command {
			case .getInfo: AuthenticatorInfo.response
			case .makeCredential: try await makeCredential(MakeCredentialRequest(parameters), keepalive: keepalive)
			case .getAssertion: try await getAssertion(GetAssertionRequest(parameters), keepalive: keepalive)
			case .getNextAssertion: try nextAssertion()
			case .selection: try await select(keepalive: keepalive)
			}
			return [StatusCode.success.rawValue] + (response?.encoded ?? [])
		} catch {
			logger.notice("Command \(rawCommand) failed with status \(error.rawValue)")
			if error == .operationDenied, !isRefusalFinal {
				denied = (request, .now + timing.repeatedDenialWindow)
			}
			return [error.rawValue]
		}
	}

	private static func parameters(_ encoded: [UInt8]) throws(StatusCode) -> Parameters {
		guard !encoded.isEmpty else { return [:] }
		guard let decoded = try? CBOR(decoding: encoded) else { throw .invalidCBOR }
		guard let parameters = decoded.map else { throw .cborUnexpectedType }
		return parameters
	}

	private func makeCredential(_ request: MakeCredentialRequest, keepalive: KeepaliveSignal) async throws(StatusCode) -> CBOR {
		let missingProbe = missingProbe
		self.missingProbe = nil
		guard let touchRequest = request.touchRequest else { return try await register(request, keepalive: keepalive) }
		let site = missingProbe.flatMap { $0.deadline > .now ? DisplayText.relyingParty($0.relyingPartyID) : nil }
		isRefusalFinal = true
		try await approve(touchRequest == .selection ? .select : .reportMissing(site: site), keepalive: keepalive).invalidate()
		throw .pinNotSet
	}

	private func register(_ request: MakeCredentialRequest, keepalive: KeepaliveSignal) async throws(StatusCode) -> CBOR {
		let relyingPartyHash = Self.hash(request.relyingPartyID)
		let existing = try await credentials(relyingPartyHash: relyingPartyHash)
		let isExcluded = existing.contains { request.excludeList.contains($0.id) }
		let replaced = request.residentKey && !isExcluded ? existing.filter { $0.isDiscoverable && $0.userHandle == request.userHandle } : []

		let account = replaced.first.map(\.accountName) ?? DisplayText.account(userName: request.userName, displayName: request.userDisplayName)
		let verification = try await approve(.register(site: DisplayText.relyingParty(request.relyingPartyID), account: account, isReplacement: !replaced.isEmpty), keepalive: keepalive)
		defer { verification.invalidate() }
		guard !isExcluded else { throw .credentialExcluded }

		let credential = Credential(id: Self.randomCredentialID(), relyingPartyID: request.relyingPartyID, relyingPartyHash: relyingPartyHash, userHandle: request.userHandle, userName: request.userName, userDisplayName: request.userDisplayName, isDiscoverable: request.residentKey, created: .now)
		let publicKey = try await storing("Creating a credential") { try await store.create(credential) }
		do throws(StatusCode) {
			let authenticatorData = try AuthenticatorData.attested(relyingPartyHash: relyingPartyHash, credentialID: credential.id, x963: publicKey)
			guard !Task.isCancelled else { throw .keepaliveCancel }
			if !replaced.isEmpty {
				try await storing("Replacing a discoverable credential") { try await store.delete(replaced) }
			}
			return [1: "none", 2: .bytes(authenticatorData), 3: [:]]
		} catch {
			_ = try? await storing("Discarding a new credential") { try await store.delete([credential]) }
			throw error
		}
	}

	private func getAssertion(_ request: GetAssertionRequest, keepalive: KeepaliveSignal) async throws(StatusCode) -> CBOR {
		let relyingPartyHash = Self.hash(request.relyingPartyID)
		let stored = try await credentials(relyingPartyHash: relyingPartyHash)
		let applicable: [Credential] = if let allowList = request.allowList {
			allowList.compactMap { id in stored.first { $0.id == id } }
		} else {
			stored.filter(\.isDiscoverable).sorted { $0.created > $1.created }
		}

		missingProbe = nil
		guard request.userPresence || request.userVerification else {
			guard request.allowList != nil, let credential = applicable.first else {
				missingProbe = (request.relyingPartyID, .now + timing.missingProbeLifetime)
				throw .noCredentials
			}
			return .map(Self.assertion(credential, authenticatorData: AuthenticatorData.make(relyingPartyHash: relyingPartyHash, flags: []), signature: [], user: nil))
		}

		let site = DisplayText.relyingParty(request.relyingPartyID)
		let selected = request.allowList == nil ? applicable : Array(applicable.prefix(1))
		let verification = try await approve(selected.isEmpty ? .reportMissing(site: site) : .signIn(site: site, accounts: selected.map(\.accountName)), keepalive: keepalive)
		defer { verification.invalidate() }
		guard !selected.isEmpty else { throw .noCredentials }

		let authenticatorData = AuthenticatorData.make(relyingPartyHash: relyingPartyHash, flags: [.userPresent, .userVerified])
		var responses: [[CBOR: CBOR]] = []
		for credential in selected {
			let signature = try await storing("Signing") { try await store.signature(for: authenticatorData + request.clientDataHash, credential: credential, verification: verification) }
			guard !Task.isCancelled else { throw .keepaliveCancel }
			signposter.emitEvent("Signature done")
			let user: CBOR? = credential.isDiscoverable ? Self.user(credential, identifying: selected.count > 1) : nil
			responses.append(Self.assertion(credential, authenticatorData: authenticatorData, signature: signature, user: user))
		}

		var first = responses.removeFirst()
		if !responses.isEmpty {
			first[5] = CBOR(selected.count)
			pendingAssertions = (responses, .now + timing.nextAssertionTimeout)
		}
		return .map(first)
	}

	private func nextAssertion() throws(StatusCode) -> CBOR {
		guard var pending = pendingAssertions, pending.deadline > .now else {
			pendingAssertions = nil
			throw .notAllowed
		}
		let next = pending.responses.removeFirst()
		pendingAssertions = pending.responses.isEmpty ? nil : pending
		return .map(next)
	}

	private func select(keepalive: KeepaliveSignal) async throws(StatusCode) -> CBOR? {
		isRefusalFinal = true
		let verification = try await approve(.select, keepalive: keepalive)
		verification.invalidate()
		return nil
	}

	private func approve(_ request: ApprovalRequest, keepalive: KeepaliveSignal) async throws(StatusCode) -> Store.Verification {
		keepalive.status = .userPresenceNeeded
		defer { keepalive.status = .processing }
		let outcome = await withTaskGroup(of: ApprovalResult<Store.Verification>.self) { [approval, timeout = timing.approvalTimeout] group in
			group.addTask { await approval.approve(request) }
			group.addTask {
				try? await Task.sleep(for: timeout)
				return .timedOut
			}
			let winner = await group.next() ?? .timedOut
			group.cancelAll()
			for await case let .approved(late) in group {
				late.invalidate()
			}
			return winner
		}
		signposter.emitEvent("Verification result")

		switch outcome {
		case let .approved(verification) where Task.isCancelled:
			verification.invalidate()
			throw .keepaliveCancel
		case let .approved(verification):
			return verification
		case _ where Task.isCancelled:
			throw .keepaliveCancel
		case .timedOut:
			throw .userActionTimeout
		case .denied:
			throw .operationDenied
		}
	}

	private func credentials(relyingPartyHash: [UInt8]) async throws(StatusCode) -> [Credential] {
		try await storing("Reading credentials") { try await store.credentials().filter { $0.relyingPartyHash == relyingPartyHash } }
	}

	private func storing<Value>(_ action: String, _ operation: () async throws -> Value) async throws(StatusCode) -> Value {
		do {
			return try await operation()
		} catch {
			logger.error("\(action, privacy: .public) failed: \(error, privacy: .public)")
			throw .other
		}
	}

	private static func assertion(_ credential: Credential, authenticatorData: [UInt8], signature: [UInt8], user: CBOR?) -> [CBOR: CBOR] {
		var response: [CBOR: CBOR] = [
			1: ["id": .bytes(credential.id), "type": "public-key"],
			2: .bytes(authenticatorData),
			3: .bytes(signature),
		]
		response[4] = user
		return response
	}

	private static func user(_ credential: Credential, identifying: Bool) -> CBOR {
		var user: [CBOR: CBOR] = ["id": .bytes(credential.userHandle)]
		if identifying {
			user["name"] = .text(credential.userName)
			user["displayName"] = .text(credential.userDisplayName)
		}
		return .map(user)
	}

	private static func hash(_ relyingPartyID: String) -> [UInt8] {
		Array(SHA256.hash(data: Data(relyingPartyID.utf8)))
	}

	private static func randomCredentialID() -> [UInt8] {
		var generator = SystemRandomNumberGenerator()
		return (0..<AuthenticatorInfo.credentialIDLength).map { _ in generator.next() }
	}
}
