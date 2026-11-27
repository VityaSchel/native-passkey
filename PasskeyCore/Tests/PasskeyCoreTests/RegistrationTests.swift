import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct RegistrationTests {
	enum Interruption: CaseIterable {
		case cancel
		case initialize
		case disconnect
		case stop

		func happen(to device: TestDevice, on channel: UInt32, _ connections: Connections) async {
			switch self {
			case .cancel:
				await device.send(channel: channel, command: .cancel)
			case .initialize:
				await device.send(channel: channel, command: .initialize, payload: [9, 9, 9, 9, 9, 9, 9, 9])
			case .disconnect:
				connections.set([2])
				await device.send(channel: CTAPHID.broadcastChannel, command: .initialize, payload: [9, 9, 9, 9, 9, 9, 9, 9])
			case .stop:
				await device.server.stop()
			}
		}
	}

	@Test func replacesOnlyTheDiscoverableCredentialOfTheSameUser() async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential()))
		let secondFactor = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))
		let otherUser = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [9])))
		let otherSite = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: "other.example")))
		let replacement = try Registration(await authenticator.send(Requests.makeCredential()))
		#expect(await store.identifiers == [secondFactor, otherUser, otherSite, replacement].map(\.credentialID))
		#expect(approval.requests.map(\.isReplacement) == [false, false, false, false, true])
	}

	@Test func namesTheAccountWhosePasskeyIsReplaced() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval, store: MockStore())
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1], userName: "alice")))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2], userName: "bob")))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1], userName: "bob")))
		#expect(approval.requests.last == .register(site: "example.com", account: "alice", isReplacement: true))
	}

	@Test(arguments: [[1, 2, 3], [9]] as [[UInt8]])
	func rejectsExcludedCredentialWithoutReplacing(userHandle: [UInt8]) async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		let original = try Registration(await authenticator.send(Requests.makeCredential()))
		let response = try await authenticator.send(Requests.makeCredential(userHandle: userHandle, excludeList: [[0x00], original.credentialID]))
		#expect(response.status == StatusCode.credentialExcluded.rawValue)
		#expect(approval.requests.map(\.isReplacement) == [false, false])
		#expect(await store.identifiers == [original.credentialID])
	}

	@Test func deletesReplacedCredentialsInOneBatch() async throws {
		let store = MockStore()
		let authenticator = makeAuthenticator(store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential()))
		await store.fail(.delete)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.other.rawValue)
		let duplicates = await store.stored
		#expect(duplicates.count == 2)
		await store.before(.delete) { _ in }
		let replacement = try Registration(await authenticator.send(Requests.makeCredential()))
		#expect(await store.deletions == [duplicates])
		#expect(await store.identifiers == [replacement.credentialID])
	}

	@Test func keepsOriginalWhenReplacingFails() async throws {
		let store = MockStore()
		let authenticator = makeAuthenticator(store: store)
		let original = try Registration(await authenticator.send(Requests.makeCredential()))
		await store.before(.delete) { deleted in
			guard !deleted.map(\.id).contains(original.credentialID) else { throw MockStoreError() }
		}
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.other.rawValue)
		#expect(await store.identifiers == [original.credentialID])
	}

	@Test func reportsFailedCreation() async throws {
		let approval = MockApproval()
		let store = MockStore()
		await store.fail(.create)
		let response = try await makeAuthenticator(approval, store: store).send(Requests.makeCredential())
		#expect(response.status == StatusCode.other.rawValue)
		#expect(approval.issued.count == 1)
		#expect(!approval.hasOpenVerification)
	}

	@Test func cancelledRegistrationLeavesNothing() async throws {
		let approval = MockApproval()
		let store = MockStore()
		await store.before(.create, cancelCurrentTask)
		let request = Task { try await makeAuthenticator(approval, store: store).send(Requests.makeCredential()) }
		#expect(try await request.value.status == StatusCode.keepaliveCancel.rawValue)
		#expect(await store.stored.isEmpty)
		#expect(!approval.hasOpenVerification)
	}

	@Test(arguments: Interruption.allCases)
	func interruptedRegistrationKeepsTheOriginal(interruption: Interruption) async throws {
		let store = MockStore()
		let connections = Connections([1])
		let device = TestDevice(handler: makeAuthenticator(store: store), timing: .init(keepaliveInterval: .seconds(60)), connections: connections)
		let channel = try #require(await device.allocateChannel())
		let original = try Registration(Response(#require(await device.cbor(on: channel, Requests.makeCredential()))))
		await store.before(.create) { _ in await interruption.happen(to: device, on: channel, connections) }
		await device.send(channel: channel, command: .cbor, payload: Requests.makeCredential())
		#expect(await eventually { await !store.deletions.isEmpty })
		#expect(await store.identifiers == [original.credentialID])
	}
}

private extension ApprovalRequest {
	var isReplacement: Bool? {
		guard case let .register(_, _, isReplacement) = self else { return nil }
		return isReplacement
	}
}
