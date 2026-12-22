import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct AuthenticatorTests {
	@Test func advertisesBuiltInVerificationWithoutPIN() async throws {
		let response = try await makeAuthenticator().send([0x04])
		#expect(response.status == 0x00)
		#expect(response.body[1] == ["FIDO_2_0", "FIDO_2_1"])
		#expect(response.body[3] == .bytes([UInt8](repeating: 0, count: 16)))
		#expect(response.body[4] == ["rk": true, "up": true, "uv": true, "plat": false, "alwaysUv": true])
		#expect(response.body[5] == 7609)
		#expect(response.body[7] == 16)
		#expect(response.body[8] == 32)
		#expect(response.body[9] == ["usb"])
		#expect(response.body[0x0A] == [["alg": -7, "type": "public-key"]])
		#expect(response.body.count == 8)
	}

	@Test func limitsEveryWait() {
		let timing = Authenticator<MockStore, MockApproval>.Timing()
		#expect(timing.approvalTimeout == .seconds(120))
		#expect(timing.nextAssertionTimeout == .seconds(30))
		#expect(timing.missingProbeLifetime == .seconds(5))
		#expect(timing.repeatedDenialWindow == .seconds(2))
	}

	@Test func registersAndSignsInWithDiscoverableCredential() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let registration = try Registration(await authenticator.send(Requests.makeCredential()))
		#expect(registration.authenticatorData[32] == 0x45)
		#expect(registration.authenticatorData[33..<37] == [0, 0, 0, 0])
		#expect(Array(registration.authenticatorData[37..<53]) == [UInt8](repeating: 0, count: 16))
		#expect(registration.credentialID.count == 32)

		let assertion = try await authenticator.send(Requests.getAssertion())
		#expect(assertion.status == 0x00)
		#expect(assertion.body[1]?.map?["id"] == .bytes(registration.credentialID))
		#expect(assertion.body[4] == ["id": .bytes([1, 2, 3])])
		#expect(assertion.body[5] == nil)
		let authenticatorData = try #require(assertion.body[2]?.bytes)
		#expect(Array(authenticatorData.prefix(32)) == Requests.hash("example.com"))
		#expect(authenticatorData[32] == 0x05)
		#expect(authenticatorData.count == 37)
		#expect(try registration.signed(assertion))

		#expect(approval.requests == [
			.register(site: "example.com", account: "alice@example.com", isReplacement: false),
			.signIn(site: "example.com", accounts: ["alice@example.com"]),
		])
		#expect(approval.issued.count == 2)
		#expect(!approval.hasOpenVerification)
	}

	@Test func signsInWithNonDiscoverableCredentialOnlyThroughAllowList() async throws {
		let store = MockStore()
		let authenticator = makeAuthenticator(store: store)
		let registration = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))
		#expect(await store.stored.map(\.isDiscoverable) == [false])

		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.noCredentials.rawValue)

		let assertion = try await authenticator.send(Requests.getAssertion(allowList: [[0xEE], registration.credentialID]))
		#expect(assertion.status == 0x00)
		#expect(assertion.body[1]?.map?["id"] == .bytes(registration.credentialID))
		#expect(assertion.body[4] == nil)
		#expect(try registration.signed(assertion))
	}

	@Test func excludesNonDiscoverableCredentials() async throws {
		let authenticator = makeAuthenticator()
		let registration = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))
		#expect(try await authenticator.send(Requests.makeCredential(residentKey: false, excludeList: [registration.credentialID])).status == StatusCode.credentialExcluded.rawValue)
	}

	@Test func excludeListFromAnotherSiteDoesNotBlockRegistration() async throws {
		let authenticator = makeAuthenticator()
		let other = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: "other.example")))
		let response = try await authenticator.send(Requests.makeCredential(excludeList: [other.credentialID]))
		#expect(response.status == 0x00)
	}

	@Test func ignoresCredentialsBoundToAnotherSite() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let other = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: "evil.example", residentKey: false)))

		let assertion = try await authenticator.send(Requests.getAssertion(relyingParty: "example.com", allowList: [other.credentialID]))
		#expect(assertion.status == StatusCode.noCredentials.rawValue)
		#expect(approval.requests.last == .reportMissing(site: "example.com"))

		let probe = try await authenticator.send(Requests.getAssertion(relyingParty: "example.com", allowList: [other.credentialID], userPresence: false, userVerification: nil))
		#expect(probe.status == StatusCode.noCredentials.rawValue)

		let discoverable = try await authenticator.send(Requests.getAssertion(relyingParty: "example.com"))
		#expect(discoverable.status == StatusCode.noCredentials.rawValue)
	}

	@Test func matchesCredentialsByHash() async throws {
		let authenticator = makeAuthenticator()
		_ = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: "caf\u{E9}.example")))
		for other in ["cafe\u{301}.example", "CAF\u{E9}.example"] {
			#expect(try await authenticator.send(Requests.getAssertion(relyingParty: other)).status == StatusCode.noCredentials.rawValue)
		}
	}

	@Test func answersSilentProbeWithoutVerificationOrSignature() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let registration = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))

		let probe = try await authenticator.send(Requests.getAssertion(allowList: [[0x01], registration.credentialID], userPresence: false, userVerification: nil))
		#expect(probe.status == 0x00)
		#expect(probe.body[1]?.map?["id"] == .bytes(registration.credentialID))
		#expect(probe.body[2]?.bytes?[32] == 0x00)
		#expect(probe.body[3] == .bytes([]))
		#expect(probe.body[4] == nil)
		#expect(approval.requests.count == 1)
	}

	@Test func silentProbeWithoutAllowListRevealsNothing() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		_ = try Registration(await authenticator.send(Requests.makeCredential()))
		#expect(try await authenticator.send(Requests.getAssertion(userPresence: false, userVerification: nil)).status == StatusCode.noCredentials.rawValue)
		#expect(approval.requests.count == 1)
	}

	@Test func emptyAllowListIsNoAllowList() async throws {
		let authenticator = makeAuthenticator()
		let registration = try Registration(await authenticator.send(Requests.makeCredential()))
		#expect(try await authenticator.send(Requests.getAssertion(allowList: [])).body[1]?.map?["id"] == .bytes(registration.credentialID))
	}

	@Test func returnsEveryDiscoverableAccountNewestFirst() async throws {
		let authenticator = makeAuthenticator()
		let first = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1], userName: "first")))
		let second = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2], userName: "second")))
		let third = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [3], userName: "third")))

		let assertion = try await authenticator.send(Requests.getAssertion())
		#expect(assertion.body[5] == 3)
		#expect(assertion.body[1]?.map?["id"] == .bytes(third.credentialID))
		#expect(assertion.body[4] == ["id": .bytes([3]), "name": "third", "displayName": "Alice"])

		for registration in [second, first] {
			let next = try await authenticator.send([0x08])
			#expect(next.status == 0x00)
			#expect(next.body[1]?.map?["id"] == .bytes(registration.credentialID))
			#expect(next.body[5] == nil)
			#expect(try registration.signed(next))
		}

		#expect(try await authenticator.send([0x08]).status == StatusCode.notAllowed.rawValue)
	}

	@Test func getNextAssertionRequiresPrecedingAssertion() async throws {
		let authenticator = makeAuthenticator()
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1])))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2])))
		#expect(try await authenticator.send([0x08]).status == StatusCode.notAllowed.rawValue)
		#expect(try await authenticator.send(Requests.getAssertion()).body[5] == 2)
		#expect(try await authenticator.send([0x04]).status == 0x00)
		#expect(try await authenticator.send([0x08]).status == StatusCode.notAllowed.rawValue)
	}

	@Test(arguments: 1...2)
	func cancelledSignInSignsNothingMore(number: Int) async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1])))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2])))
		await store.before(.sign) { credentials in
			guard await store.signatures + 1 == number else { return }
			cancelCurrentTask(credentials)
		}
		let request = Task { try await authenticator.send(Requests.getAssertion()) }
		#expect(try await request.value.status == StatusCode.keepaliveCancel.rawValue)
		#expect(await store.signatures == number)
		#expect(!approval.hasOpenVerification)
		#expect(try await authenticator.send([0x08]).status == StatusCode.notAllowed.rawValue)
	}

	@Test func getNextAssertionExpires() async throws {
		let authenticator = makeAuthenticator(timing: .init(nextAssertionTimeout: .milliseconds(20)))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1])))
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2])))
		#expect(try await authenticator.send(Requests.getAssertion()).body[5] == 2)
		try await Task.sleep(for: .milliseconds(40))
		#expect(try await authenticator.send([0x08]).status == StatusCode.notAllowed.rawValue)
	}

	@Test func answersAnImmediateRepeatOfADeniedRequestWithoutAsking() async throws {
		let approval = MockApproval(.deny)
		let authenticator = makeAuthenticator(approval)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(Requests.getAssertion(allowList: [[1]], userPresence: false, userVerification: nil)).status == StatusCode.noCredentials.rawValue)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.keepaliveCancel.rawValue)
		#expect(approval.requests.count == 1)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(Requests.makeCredential(userHandle: [9])).status == StatusCode.operationDenied.rawValue)
		#expect(approval.requests.count == 3)
	}

	@Test func asksAgainForADeniedRequestRepeatedLater() async throws {
		let approval = MockApproval(.deny)
		let authenticator = makeAuthenticator(approval, timing: .init(repeatedDenialWindow: .milliseconds(20)))
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.operationDenied.rawValue)
		try await Task.sleep(for: .milliseconds(40))
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.operationDenied.rawValue)
		#expect(approval.requests.count == 2)
	}

	@Test(arguments: [
		[0x0B],
		Requests.blink(),
		Requests.makeCredential(relyingParty: ".dummy", userHandle: [0x01], userName: "dummy", residentKey: nil, overrides: [1: .bytes(Requests.hash(""))]),
		Requests.makeCredential(relyingParty: "localhost", userHandle: [0x01], userName: "dummy", residentKey: nil, overrides: [1: .bytes(Requests.hash(""))]),
	])
	func asksAgainForAnImmediatelyRepeatedRefusedTouchRequest(request: [UInt8]) async throws {
		let approval = MockApproval(.deny)
		let authenticator = makeAuthenticator(approval)
		#expect(try await authenticator.send(request).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(request).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.keepaliveCancel.rawValue)
		#expect(approval.requests.count == 3)
	}

	@Test func answersAnImmediateRepeatOfARefusedMissingPasskeyQuestionWithoutAsking() async throws {
		let approval = MockApproval(.deny)
		let authenticator = makeAuthenticator(approval)
		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.operationDenied.rawValue)
		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.keepaliveCancel.rawValue)
		#expect(approval.requests == [.reportMissing(site: "example.com")])
	}

	@Test(arguments: [
		(MockApproval.Behavior.deny, StatusCode.operationDenied),
		(.timeOut, .userActionTimeout),
	])
	func mapsApprovalOutcomes(behavior: MockApproval.Behavior, status: StatusCode) async throws {
		let store = MockStore()
		let authenticator = makeAuthenticator(MockApproval(behavior), store: store)
		#expect(try await authenticator.send(Requests.makeCredential()).status == status.rawValue)
		#expect(try await authenticator.send(Requests.getAssertion()).status == status.rawValue)
		#expect(await store.stored.isEmpty)
	}

	@Test func asksAgainForARequestThatTimedOut() async throws {
		let approval = MockApproval(.timeOut)
		let authenticator = makeAuthenticator(approval)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.userActionTimeout.rawValue)
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.userActionTimeout.rawValue)
		#expect(approval.requests.count == 2)
	}

	@Test func acceptsRequestsAtTheLimits() async throws {
		let authenticator = makeAuthenticator()
		let longest = String(repeating: "a", count: 253)
		let others = (1...15).map { [UInt8](repeating: $0, count: 32) }
		let registration = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: longest, userHandle: [UInt8](repeating: 1, count: 64), excludeList: others + [[0x10]])))
		let assertion = try await authenticator.send(Requests.getAssertion(relyingParty: longest, allowList: others + [registration.credentialID]))
		#expect(assertion.status == 0x00)
		#expect(try registration.signed(assertion))
	}

	@Test func timesOutWaitingForUser() async throws {
		let authenticator = makeAuthenticator(MockApproval(.waitForCancellation), timing: .init(approvalTimeout: .milliseconds(50)))
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.userActionTimeout.rawValue)
	}

	@Test(arguments: [Requests.makeCredential(), Requests.getAssertion(), [0x0B]])
	func cancellingTheTaskAnswersKeepaliveCancel(command: [UInt8]) async throws {
		let approval = MockApproval(.waitForCancellation)
		let authenticator = makeAuthenticator(approval)
		let request = Task { try await authenticator.send(command) }
		#expect(await approval.waitForRequests())
		request.cancel()
		#expect(try await request.value.status == StatusCode.keepaliveCancel.rawValue)
	}

	@Test func ignoresApprovalAfterCancel() async throws {
		let approval = MockApproval(.approveAfterCancellation)
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		let request = Task { try await authenticator.send(Requests.makeCredential()) }
		#expect(await approval.waitForRequests())
		request.cancel()
		#expect(try await request.value.status == StatusCode.keepaliveCancel.rawValue)
		#expect(await store.stored.isEmpty)
		#expect(approval.issued.count == 1)
		#expect(!approval.hasOpenVerification)
	}

	@Test func ignoresApprovalAfterTimeout() async throws {
		let approval = MockApproval(.approveAfterCancellation)
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store, timing: .init(approvalTimeout: .milliseconds(20)))
		#expect(try await authenticator.send(Requests.makeCredential()).status == StatusCode.userActionTimeout.rawValue)
		#expect(await store.stored.isEmpty)
		#expect(approval.issued.count == 1)
		#expect(!approval.hasOpenVerification)
	}

	@Test(arguments: 0..<20)
	func ignoresApprovalThatComesWithACancel(_: Int) async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential()))
		let (start, starter) = AsyncStream.makeStream(of: Void.self)
		let request = Task {
			for await _ in start {}
			return try await authenticator.send(Requests.getAssertion())
		}
		approval.set(.approveAfter { request.cancel() })
		starter.finish()
		#expect(try await request.value.status == StatusCode.keepaliveCancel.rawValue)
		#expect(await store.signatures == 0)
		#expect(!approval.hasOpenVerification)
	}

	@Test func asksNobodyWhenCredentialsCannotBeRead() async throws {
		let approval = MockApproval()
		let store = MockStore()
		await store.fail(.read)
		let authenticator = makeAuthenticator(approval, store: store)
		for request in [Requests.makeCredential(), Requests.getAssertion()] {
			#expect(try await authenticator.send(request).status == StatusCode.other.rawValue)
		}
		#expect(approval.requests.isEmpty)
	}

	@Test func reportsFailedSignature() async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential()))
		await store.fail(.sign)
		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.other.rawValue)
		#expect(await store.stored.count == 1)
		#expect(!approval.hasOpenVerification)
	}

	@Test func cancelOverCTAPHIDStopsApproval() async throws {
		let approval = MockApproval(.waitForCancellation)
		let device = TestDevice(handler: makeAuthenticator(approval))
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: Requests.makeCredential())
		let keepalive = await device.waitForMessage { $0.command == CTAPHID.Command.keepalive.rawValue && $0.payload == [CTAPHID.KeepaliveStatus.userPresenceNeeded.rawValue] }
		#expect(keepalive != nil)
		await device.send(channel: channel, command: .cancel)
		let response = await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue }
		#expect(response?.payload == [StatusCode.keepaliveCancel.rawValue])
		#expect(approval.requests.count == 1)
	}

	@Test func answersBusyWhileApprovalIsOpen() async throws {
		let approval = MockApproval(.waitForCancellation)
		let authenticator = makeAuthenticator(approval)
		let pending = Task { try await authenticator.send(Requests.makeCredential()) }
		#expect(await approval.waitForRequests())
		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.channelBusy.rawValue)
		#expect(try await authenticator.send([0x04]).status == StatusCode.channelBusy.rawValue)
		pending.cancel()
		_ = try await pending.value
		#expect(try await authenticator.send([0x04]).status == 0x00)
		#expect(approval.requests.count == 1)
	}

	@Test func selectionRequiresApproval() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let response = try await authenticator.send([0x0B])
		#expect(response.status == 0x00)
		#expect(response.body.isEmpty)
		#expect(approval.requests == [.select])
		#expect(!approval.hasOpenVerification)
		approval.set(.deny)
		#expect(try await authenticator.send([0x0B]).status == StatusCode.operationDenied.rawValue)
	}

	@Test(arguments: [
		([0x00], StatusCode.invalidCommand),
		([0x03], .invalidCommand),
		([0x06, 0xA0], .invalidCommand),
		([0x07], .invalidCommand),
		([0x0A, 0xA0], .invalidCommand),
		([0x40], .invalidCommand),
		([0x01], .missingParameter),
		([0x01, 0xFF], .invalidCBOR),
		([0x01, 0x01], .cborUnexpectedType),
		([0x02, 0xA1, 0x01], .invalidCBOR),
		([0x02, 0xA0], .missingParameter),
	] as [([UInt8], StatusCode)])
	func rejectsMalformedCommands(request: [UInt8], status: StatusCode) async throws {
		let approval = MockApproval()
		#expect(try await makeAuthenticator(approval).send(request).status == status.rawValue)
		#expect(approval.requests.isEmpty)
	}

	@Test(arguments: [
		([1: nil], StatusCode.missingParameter),
		([1: .bytes([1, 2, 3])], .invalidLength),
		([1: "hash"], .cborUnexpectedType),
		([2: nil], .missingParameter),
		([2: ["name": "Example"]], .missingParameter),
		([2: ["id": ""]], .invalidLength),
		([2: ["id": "example.com", "name": 1]], .cborUnexpectedType),
		([2: ["id": .text(String(repeating: "a", count: 254))]], .invalidLength),
		([3: ["name": "alice"]], .missingParameter),
		([3: ["id": .bytes([UInt8](repeating: 1, count: 65))]], .invalidLength),
		([3: ["id": "text"]], .cborUnexpectedType),
		([4: [["alg": -8, "type": "public-key"], ["alg": -7, "type": "other"]]], .unsupportedAlgorithm),
		([4: [["type": "public-key"]]], .missingParameter),
		([4: [["alg": "ES256", "type": "public-key"]]], .cborUnexpectedType),
		([4: [1]], .cborUnexpectedType),
		([5: [["id": .bytes([1])]]], .missingParameter),
		([5: .array([CBOR](repeating: ["id": .bytes([1]), "type": "public-key"], count: 17))], .limitExceeded),
		([6: "extensions"], .cborUnexpectedType),
		([7: ["up": false]], .invalidOption),
		([7: ["rk": "yes"]], .cborUnexpectedType),
		([8: .bytes([1, 2])], .missingParameter),
		([8: .bytes([1, 2]), 9: 2], .invalidParameter),
		([0x0A: 1], .invalidParameter),
	] as [([CBOR: CBOR?], StatusCode)])
	func rejectsInvalidMakeCredential(overrides: [CBOR: CBOR?], status: StatusCode) async throws {
		let approval = MockApproval()
		#expect(try await makeAuthenticator(approval).send(Requests.makeCredential(overrides: overrides)).status == status.rawValue)
		#expect(approval.requests.isEmpty)
	}

	@Test(arguments: [
		([1: nil], StatusCode.missingParameter),
		([1: 5], .cborUnexpectedType),
		([1: ""], .invalidLength),
		([1: .text(String(repeating: "a", count: 254))], .invalidLength),
		([2: nil], .missingParameter),
		([2: .bytes([0])], .invalidLength),
		([3: "list"], .cborUnexpectedType),
		([3: [["type": "public-key"]]], .missingParameter),
		([3: [1]], .cborUnexpectedType),
		([3: [["id": 5, "type": "public-key"]]], .cborUnexpectedType),
		([3: [["id": .bytes([1]), "type": "public-key", "transports": "usb"]]], .cborUnexpectedType),
		([4: "extensions"], .cborUnexpectedType),
		([5: ["rk": true]], .unsupportedOption),
		([5: ["up": 1]], .cborUnexpectedType),
		([6: .bytes([1])], .missingParameter),
		([6: .bytes([1]), 7: 1], .invalidParameter),
	] as [([CBOR: CBOR?], StatusCode)])
	func rejectsInvalidGetAssertion(overrides: [CBOR: CBOR?], status: StatusCode) async throws {
		let approval = MockApproval()
		#expect(try await makeAuthenticator(approval).send(Requests.getAssertion(overrides: overrides)).status == status.rawValue)
		#expect(approval.requests.isEmpty)
	}

	@Test func ignoresUnknownParametersOptionsAndCredentialTypes() async throws {
		let authenticator = makeAuthenticator()
		let registration = try Registration(await authenticator.send(Requests.makeCredential(overrides: [
			6: ["credProtect": 3, "hmac-secret": true],
			7: ["rk": true, "uv": true, "futureOption": "ignored"],
			0x20: "unknown",
		])))
		let assertion = try await authenticator.send(Requests.getAssertion(overrides: [
			3: [["id": .bytes(registration.credentialID), "type": "future-type"], Requests.descriptor(registration.credentialID)],
			4: ["hmac-secret": ["x": 1]],
		]))
		#expect(assertion.status == 0x00)
	}

	@Test func sanitizesWhatTheUserIsShown() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let site = "ex\u{202E}ample.com"
		_ = try Registration(await authenticator.send(Requests.makeCredential(relyingParty: site, userName: "alice\u{202E}moc.evil\u{200B}\n\"x")))
		_ = try await authenticator.send(Requests.getAssertion(relyingParty: site))
		_ = try await authenticator.send(Requests.getAssertion(relyingParty: site, allowList: [[0x01]]))
		_ = try await authenticator.send(Requests.getAssertion(relyingParty: site, allowList: [[0x01]], userPresence: false, userVerification: nil))
		_ = try await authenticator.send(Requests.blink())
		#expect(approval.requests == [
			.register(site: "ex?ample.com", account: "alicemoc.evil 'x", isReplacement: false),
			.signIn(site: "ex?ample.com", accounts: ["alicemoc.evil 'x"]),
			.reportMissing(site: "ex?ample.com"),
			.reportMissing(site: "ex?ample.com"),
		])
	}

	@Test func showsTheDisplayNameWhenNothingOfTheNameIsVisible() async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		_ = try Registration(await authenticator.send(Requests.makeCredential(userName: "\u{200B}")))
		_ = try await authenticator.send(Requests.getAssertion())
		#expect(approval.requests == [
			.register(site: "example.com", account: "Alice", isReplacement: false),
			.signIn(site: "example.com", accounts: ["Alice"]),
		])
		#expect(await store.stored.map(\.accountName) == ["Alice"])
	}

	@Test func verifiesAndSignsWhenSilentRequestAsksForVerification() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let registration = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))
		let assertion = try await authenticator.send(Requests.getAssertion(allowList: [registration.credentialID], userPresence: false, userVerification: true))
		#expect(assertion.status == 0x00)
		#expect(assertion.body[2]?.bytes?[32] == 0x05)
		#expect(try registration.signed(assertion))
		#expect(approval.requests.count == 2)
	}

	@Test(arguments: [(".dummy", ApprovalRequest.reportMissing(site: nil)), ("localhost", .select)])
	func treatsTouchOnlyRegistrationAsQuestion(relyingParty: String, question: ApprovalRequest) async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		let request = Requests.makeCredential(relyingParty: relyingParty, userHandle: [0x01], userName: "dummy", residentKey: nil, overrides: [1: .bytes(Requests.hash(""))])
		#expect(try await authenticator.send(request).status == StatusCode.pinNotSet.rawValue)
		#expect(approval.requests == [question])
		#expect(!approval.hasOpenVerification)
		#expect(await store.stored.isEmpty)
		approval.set(.deny)
		#expect(try await authenticator.send(request).status == StatusCode.operationDenied.rawValue)
	}

	@Test(arguments: [
		([0x01], "dummy", "real client data"),
		([0x02], "dummy", ""),
		([0x01], "alice", ""),
	] as [([UInt8], String, String)])
	func registersLocalhostForRealUsersAndClients(userHandle: [UInt8], userName: String, clientData: String) async throws {
		let store = MockStore()
		let request = Requests.makeCredential(relyingParty: "localhost", userHandle: userHandle, userName: userName, overrides: [1: .bytes(Requests.hash(clientData))])
		#expect(try await makeAuthenticator(store: store).send(request).status == StatusCode.success.rawValue)
		#expect(await store.stored.count == 1)
	}

	@Test func emptyPinUvAuthParamIsAQuestionForEverySite() async throws {
		let approval = MockApproval()
		let store = MockStore()
		#expect(try await makeAuthenticator(approval, store: store).send(Requests.makeCredential(overrides: [8: .bytes([])])).status == StatusCode.pinNotSet.rawValue)
		#expect(approval.requests == [.reportMissing(site: nil)])
		#expect(await store.stored.isEmpty)
	}

	@Test func acceptsES256AtAnyPosition() async throws {
		let algorithms: CBOR = [["alg": -7, "type": "public-key"], ["alg": -257, "type": "public-key"]]
		_ = try Registration(await makeAuthenticator().send(Requests.makeCredential(overrides: [4: algorithms])))
	}

	@Test func acceptsEmptyUserHandle() async throws {
		let authenticator = makeAuthenticator()
		_ = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [], residentKey: false)))
	}

	@Test func newClientTakesOverFromDisconnectedOne() async throws {
		let approval = MockApproval(.waitForCancellation)
		let connections = Connections([1])
		let slowTicks = CTAPHIDServer.Timing(keepaliveInterval: .seconds(60), messageTimeout: .seconds(1))
		let device = TestDevice(handler: makeAuthenticator(approval), timing: slowTicks, connections: connections)
		let first = try #require(await device.allocateChannel(nonce: [1, 1, 1, 1, 1, 1, 1, 1]))
		await device.send(channel: first, command: .cbor, payload: Requests.makeCredential())
		#expect(await approval.waitForRequests())
		connections.set([2])
		let second = try #require(await device.allocateChannel(nonce: [2, 2, 2, 2, 2, 2, 2, 2]))
		#expect(await device.cbor(on: second, [0x04])?.first == StatusCode.success.rawValue)
		approval.set(.approve)
		#expect(await device.cbor(on: second, Requests.makeCredential())?.first == StatusCode.success.rawValue)
		#expect(approval.requests.count == 2)
		#expect(await device.messages().filter { $0.channel == first } == [Message(channel: first, command: CTAPHID.Command.cbor.rawValue, payload: [StatusCode.keepaliveCancel.rawValue])])
	}

	@Test func namesOnlyTheAccountThatIsSignedIn() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let unnamed = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [1], userName: "", overrides: [3: ["id": .bytes([1])]])))
		let named = try Registration(await authenticator.send(Requests.makeCredential(userHandle: [2], userName: "bob")))
		#expect(try await authenticator.send(Requests.getAssertion(allowList: [unnamed.credentialID, named.credentialID])).status == StatusCode.success.rawValue)
		#expect(approval.requests.last == .signIn(site: "example.com", accounts: [nil]))
		#expect(try await authenticator.send(Requests.getAssertion()).status == StatusCode.success.rawValue)
		#expect(approval.requests.last == .signIn(site: "example.com", accounts: ["bob", nil]))
	}

	@Test(arguments: [[8: .bytes([])], [8: .bytes([]), 9: 1]] as [[CBOR: CBOR?]])
	func asksBeforeReportingMissingPasskey(pinUvAuthParam: [CBOR: CBOR?]) async throws {
		let approval = MockApproval()
		let store = MockStore()
		let authenticator = makeAuthenticator(approval, store: store)
		let blink = Requests.blink(pinUvAuthParam)

		#expect(try await authenticator.send(Requests.getAssertion(allowList: [[0x01]], userPresence: false, userVerification: nil)).status == StatusCode.noCredentials.rawValue)
		#expect(approval.requests.isEmpty)
		#expect(try await authenticator.send(blink).status == StatusCode.pinNotSet.rawValue)
		#expect(approval.requests == [.reportMissing(site: "example.com")])
		#expect(!approval.hasOpenVerification)

		#expect(try await authenticator.send(blink).status == StatusCode.pinNotSet.rawValue)
		#expect(approval.requests.last == .reportMissing(site: nil))

		approval.set(.deny)
		#expect(try await authenticator.send(blink).status == StatusCode.operationDenied.rawValue)
		#expect(await store.stored.isEmpty)
	}

	@Test func forgetsMissingPasskeyAfterSuccessfulProbe() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let registration = try Registration(await authenticator.send(Requests.makeCredential(residentKey: false)))
		_ = try await authenticator.send(Requests.getAssertion(allowList: [[0x01]], userPresence: false, userVerification: nil))
		_ = try await authenticator.send(Requests.getAssertion(allowList: [registration.credentialID], userPresence: false, userVerification: nil))
		_ = try await authenticator.send(Requests.blink())
		#expect(approval.requests.last == .reportMissing(site: nil))
	}

	@Test func forgetsMissingPasskeyAfterAWhile() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval, timing: .init(missingProbeLifetime: .milliseconds(20)))
		_ = try await authenticator.send(Requests.getAssertion(allowList: [[0x01]], userPresence: false, userVerification: nil))
		try await Task.sleep(for: .milliseconds(40))
		_ = try await authenticator.send(Requests.blink())
		#expect(approval.requests == [.reportMissing(site: nil)])
	}

	@Test func promptsAndSignsWithoutOptions() async throws {
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		let registration = try Registration(await authenticator.send(Requests.makeCredential()))
		let assertion = try await authenticator.send(Requests.getAssertion(overrides: [5: nil]))
		#expect(assertion.status == StatusCode.success.rawValue)
		#expect(assertion.body[2]?.bytes?[32] == 0x05)
		#expect(try registration.signed(assertion))
		#expect(approval.requests.count == 2)
	}

	@Test(arguments: [[7: ["uv": true]], [7: nil]] as [[CBOR: CBOR?]])
	func registersNonDiscoverableCredentialUnlessAsked(options: [CBOR: CBOR?]) async throws {
		let store = MockStore()
		_ = try Registration(await makeAuthenticator(store: store).send(Requests.makeCredential(overrides: options)))
		#expect(await store.stored.map(\.isDiscoverable) == [false])
	}

	@Test func skipsDescriptorsOfUnknownTypes() async throws {
		let authenticator = makeAuthenticator()
		let registration = try Registration(await authenticator.send(Requests.makeCredential()))
		let unknown: [CBOR: CBOR?] = [3: [["id": .bytes(registration.credentialID), "type": "future-type"]]]
		#expect(try await authenticator.send(Requests.getAssertion(overrides: unknown)).status == StatusCode.noCredentials.rawValue)
	}

	@Test(arguments: [("a", 64), ("\u{E9}", 32), ("\u{4F8B}", 21)])
	func truncatesLongNamesBetweenCharacters(character: String, count: Int) async throws {
		let store = MockStore()
		let long = String(repeating: character, count: 65)
		_ = try Registration(await makeAuthenticator(store: store).send(Requests.makeCredential(overrides: [3: ["id": .bytes([1]), "name": .text(long), "displayName": .text(long)]])))
		#expect(await store.stored.map(\.userName) == [String(repeating: character, count: count)])
		#expect(await store.stored.map(\.userDisplayName) == [String(repeating: character, count: count)])
	}
}
