import CryptoKit
import Foundation
import Testing
@testable import PasskeyCore

enum Requests {
	static let clientDataHash = [UInt8](repeating: 0xCD, count: 32)

	static func makeCredential(relyingParty: String = "example.com", userHandle: [UInt8] = [1, 2, 3], userName: String = "alice@example.com", residentKey: Bool? = true, excludeList: [[UInt8]] = [], overrides: [CBOR: CBOR?] = [:]) -> [UInt8] {
		var parameters: [CBOR: CBOR] = [
			1: .bytes(clientDataHash),
			2: ["id": .text(relyingParty), "name": "Example"],
			3: ["id": .bytes(userHandle), "name": .text(userName), "displayName": "Alice"],
			4: [["alg": -8, "type": "public-key"], ["alg": -7, "type": "public-key"]],
			7: ["uv": true],
		]
		if let residentKey {
			parameters[7] = ["uv": true, "rk": .bool(residentKey)]
		}
		if !excludeList.isEmpty {
			parameters[5] = .array(excludeList.map(descriptor))
		}
		for (key, value) in overrides {
			parameters[key] = value
		}
		return [0x01] + CBOR.map(parameters).encoded
	}

	static func getAssertion(relyingParty: String = "example.com", allowList: [[UInt8]]? = nil, userPresence: Bool? = nil, userVerification: Bool? = true, overrides: [CBOR: CBOR?] = [:]) -> [UInt8] {
		var parameters: [CBOR: CBOR] = [
			1: .text(relyingParty),
			2: .bytes(clientDataHash),
		]
		if let allowList {
			parameters[3] = .array(allowList.map(descriptor))
		}
		var options: [CBOR: CBOR] = [:]
		options["up"] = userPresence.map(CBOR.bool)
		options["uv"] = userVerification.map(CBOR.bool)
		parameters[5] = .map(options)
		for (key, value) in overrides {
			parameters[key] = value
		}
		return [0x02] + CBOR.map(parameters).encoded
	}

	static func blink(_ pinUvAuth: [CBOR: CBOR?] = [8: .bytes([])]) -> [UInt8] {
		makeCredential(relyingParty: "make.me.blink", userHandle: [0], userName: "make.me.blink", residentKey: nil, overrides: pinUvAuth)
	}

	static func descriptor(_ id: [UInt8]) -> CBOR {
		["id": .bytes(id), "type": "public-key", "transports": ["usb"]]
	}

	static func hash(_ relyingParty: String) -> [UInt8] {
		Array(SHA256.hash(data: Data(relyingParty.utf8)))
	}
}

struct Response {
	let status: UInt8
	let body: [CBOR: CBOR]

	init(_ bytes: [UInt8]) throws {
		status = try #require(bytes.first)
		body = bytes.count > 1 ? try #require(CBOR(decoding: Array(bytes.dropFirst())).map) : [:]
	}
}

struct Registration {
	let credentialID: [UInt8]
	let publicKey: P256.Signing.PublicKey
	let authenticatorData: [UInt8]

	init(_ response: Response) throws {
		#expect(response.status == 0x00)
		#expect(response.body[1] == "none")
		#expect(response.body[3] == [:])
		authenticatorData = try #require(response.body[2]?.bytes)
		let length = Int(authenticatorData[53]) << 8 | Int(authenticatorData[54])
		credentialID = Array(authenticatorData[55..<55 + length])
		let key = try #require(CBOR(decoding: Array(authenticatorData[(55 + length)...])).map)
		#expect(key[1] == 2)
		#expect(key[3] == -7)
		#expect(key[-1] == 1)
		publicKey = try P256.Signing.PublicKey(rawRepresentation: try #require(key[-2]?.bytes) + (try #require(key[-3]?.bytes)))
	}

	func signed(_ assertion: Response) throws -> Bool {
		let authenticatorData = try #require(assertion.body[2]?.bytes)
		let signature = try P256.Signing.ECDSASignature(derRepresentation: try #require(assertion.body[3]?.bytes))
		return publicKey.isValidSignature(signature, for: authenticatorData + Requests.clientDataHash)
	}
}

func makeAuthenticator(_ approval: MockApproval = MockApproval(), store: MockStore = MockStore(), timing: Authenticator<MockStore, MockApproval>.Timing = .init()) -> Authenticator<MockStore, MockApproval> {
	Authenticator(store: store, approval: approval, timing: timing)
}

extension Authenticator {
	func send(_ request: [UInt8]) async throws -> PasskeyCoreTests.Response {
		try PasskeyCoreTests.Response(await handle(request, keepalive: KeepaliveSignal()))
	}
}
