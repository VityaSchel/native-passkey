import CryptoKit
import Foundation
import Synchronization

struct Faults: OptionSet {
	let rawValue: UInt8
	static let denied = Faults(rawValue: 0x01)
	static let timedOut = Faults(rawValue: 0x02)
	static let cancelled = Faults(rawValue: 0x04)
	static let read = Faults(rawValue: 0x08)
	static let create = Faults(rawValue: 0x10)
	static let sign = Faults(rawValue: 0x20)
	static let delete = Faults(rawValue: 0x40)
}

final class FuzzVerification: UserVerification {
	private let state = Mutex(false)

	var isInvalidated: Bool { state.withLock { $0 } }

	func invalidate() {
		state.withLock { $0 = true }
	}
}

actor FuzzStore: CredentialStore {
	struct Failure: Error {}

	private static let known = Credential(id: Array(1...32), relyingPartyID: "example.com", relyingPartyHash: Array(SHA256.hash(data: Data("example.com".utf8))), userHandle: [], userName: "", userDisplayName: "", isDiscoverable: false, created: .distantPast)

	private(set) var stored = [known]
	private var faults: Faults = []

	func set(_ faults: Faults) {
		self.faults = faults
	}

	func credentials() throws -> [Credential] {
		try fail(.read)
		return stored
	}

	func create(_ credential: Credential) throws -> [UInt8] {
		try fail(.create)
		cancel()
		stored.append(credential)
		return [0x04] + [UInt8](repeating: 0x01, count: 64)
	}

	func signature(for message: [UInt8], credential: Credential, verification: FuzzVerification) throws -> [UInt8] {
		try fail(.sign)
		cancel()
		precondition(!verification.isInvalidated)
		return [0x30, 0x00]
	}

	func delete(_ credentials: [Credential]) throws {
		try fail(.delete)
		stored.removeAll(where: credentials.contains)
	}

	private func fail(_ fault: Faults) throws {
		guard !faults.contains(fault) else { throw Failure() }
	}

	private func cancel() {
		guard faults.contains(.cancelled) else { return }
		withUnsafeCurrentTask { $0?.cancel() }
	}
}

final class FuzzApproval: Approval {
	private let state = Mutex((faults: Faults(), issued: [FuzzVerification]()))

	var hasOpenVerification: Bool { state.withLock { $0.issued.contains { !$0.isInvalidated } } }

	func set(_ faults: Faults) {
		state.withLock { $0.faults = faults }
	}

	func approve(_ request: ApprovalRequest) async -> ApprovalResult<FuzzVerification> {
		precondition(!request.dialogText.isEmpty)
		return state.withLock { state in
			guard !state.faults.contains(.denied) else { return .denied }
			guard !state.faults.contains(.timedOut) else { return .timedOut }
			let verification = FuzzVerification()
			state.issued.append(verification)
			return .approved(verification)
		}
	}
}

@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzCTAP(_ data: UnsafePointer<UInt8>, _ count: Int) -> CInt {
	let bytes = Array(UnsafeBufferPointer(start: data, count: count))
	runBlocking {
		let store = FuzzStore()
		let approval = FuzzApproval()
		let authenticator = Authenticator(store: store, approval: approval)
		var input = bytes[...]
		while input.count >= 3 {
			let header = Array(input.prefix(3))
			let message = Array(input.dropFirst(3).prefix(Int(header[1]) << 8 | Int(header[2])))
			input = input.dropFirst(3 + message.count)

			let faults = Faults(rawValue: header[0])
			await store.set(faults)
			approval.set(faults)
			let before = await store.stored
			let response = await Task { await authenticator.handle(message, keepalive: KeepaliveSignal()) }.value
			let after = await store.stored

			precondition(!response.isEmpty && response.count <= CTAPHID.maximumMessageSize)
			precondition(!approval.hasOpenVerification)
			let isSuccess = response[0] == StatusCode.success.rawValue
			precondition(response.count == 1 || (isSuccess && (try? CBOR(decoding: Array(response.dropFirst()))) != nil))
			precondition(after == before || (isSuccess && !faults.contains(.cancelled)) || faults.contains(.delete))
		}
	}
	return 0
}
