import CryptoKit
import Foundation

typealias Parameters = [CBOR: CBOR]

extension Dictionary where Key == CBOR, Value == CBOR {
	func required<Field>(_ key: CBOR, _ extract: (CBOR) -> Field?) throws(StatusCode) -> Field {
		guard let value = try optional(key, extract) else { throw .missingParameter }
		return value
	}

	func optional<Field>(_ key: CBOR, _ extract: (CBOR) -> Field?) throws(StatusCode) -> Field? {
		guard let raw = self[key] else { return nil }
		guard let value = extract(raw) else { throw .cborUnexpectedType }
		return value
	}

	func credentialIDs(_ key: CBOR) throws(StatusCode) -> [[UInt8]]? {
		guard let descriptors = try optional(key, \.array), !descriptors.isEmpty else { return nil }
		guard descriptors.count <= AuthenticatorInfo.maximumCredentialCountInList else { throw .limitExceeded }
		var ids: [[UInt8]] = []
		for descriptor in descriptors {
			guard let fields = descriptor.map else { throw .cborUnexpectedType }
			let type = try fields.required("type", \.text)
			let id = try fields.required("id", \.bytes)
			_ = try fields.optional("transports", \.array)
			if type == "public-key" {
				ids.append(id)
			}
		}
		return ids
	}

	func rejectPinUvAuthentication(_ parameterKey: CBOR, protocol protocolKey: CBOR) throws(StatusCode) {
		guard try optional(parameterKey, \.bytes) != nil else { return }
		guard try optional(protocolKey, \.integer) != nil else { throw .missingParameter }
		throw .invalidParameter
	}
}

struct RequestOptions {
	var residentKey: Bool?
	var userPresence: Bool?
	var userVerification: Bool?

	init(_ parameters: Parameters, key: CBOR) throws(StatusCode) {
		guard let options = try parameters.optional(key, \.map) else { return }
		residentKey = try options.optional("rk", \.bool)
		userPresence = try options.optional("up", \.bool)
		userVerification = try options.optional("uv", \.bool)
	}
}

struct MakeCredentialRequest {
	enum TouchRequest {
		case selection
		case missingCredential
	}

	let relyingPartyID: String
	let userHandle: [UInt8]
	let userName: String
	let userDisplayName: String
	let excludeList: [[UInt8]]
	let residentKey: Bool
	let touchRequest: TouchRequest?

	init(_ parameters: Parameters) throws(StatusCode) {
		let clientDataHash = try parameters.required(1, \.bytes)
		let relyingParty = try parameters.required(2, \.map)
		let user = try parameters.required(3, \.map)
		let credentialParameters = try parameters.required(4, \.array)
		excludeList = try parameters.credentialIDs(5) ?? []
		_ = try parameters.optional(6, \.map)
		let options = try RequestOptions(parameters, key: 7)
		let hasEmptyPinUvAuthParam = try parameters.optional(8, \.bytes)?.isEmpty ?? false
		if !hasEmptyPinUvAuthParam {
			try parameters.rejectPinUvAuthentication(8, protocol: 9)
		}

		guard clientDataHash.count == 32 else { throw .invalidLength }
		relyingPartyID = try relyingParty.required("id", \.text)
		_ = try relyingParty.optional("name", \.text)
		guard (1...AuthenticatorInfo.maximumRelyingPartyIDLength).contains(relyingPartyID.utf8.count) else { throw .invalidLength }
		userHandle = try user.required("id", \.bytes)
		guard userHandle.count <= 64 else { throw .invalidLength }
		let name = try user.optional("name", \.text) ?? ""
		let displayName = try user.optional("displayName", \.text) ?? ""
		userName = name.truncated(toUTF8Count: 64)
		userDisplayName = displayName.truncated(toUTF8Count: 64)

		var supportsES256 = false
		for parameter in credentialParameters {
			guard let fields = parameter.map else { throw .cborUnexpectedType }
			let algorithm = try fields.required("alg", \.integer)
			let type = try fields.required("type", \.text)
			supportsES256 = supportsES256 || (type == "public-key" && algorithm == AuthenticatorInfo.es256)
		}
		guard supportsES256 else { throw .unsupportedAlgorithm }
		guard options.userPresence != false else { throw .invalidOption }
		guard parameters[0x0A] == nil else { throw .invalidParameter }
		residentKey = options.residentKey ?? false
		let isDummy = userName == "dummy" && userHandle == [0x01] && clientDataHash == Array(SHA256.hash(data: Data()))
		touchRequest = switch relyingPartyID {
		case _ where hasEmptyPinUvAuthParam: .missingCredential
		case "localhost" where isDummy: .selection
		case ".dummy" where isDummy: .missingCredential
		default: nil
		}
	}
}

struct GetAssertionRequest {
	let relyingPartyID: String
	let clientDataHash: [UInt8]
	let allowList: [[UInt8]]?
	let userPresence: Bool
	let userVerification: Bool

	init(_ parameters: Parameters) throws(StatusCode) {
		relyingPartyID = try parameters.required(1, \.text)
		clientDataHash = try parameters.required(2, \.bytes)
		allowList = try parameters.credentialIDs(3)
		_ = try parameters.optional(4, \.map)
		let options = try RequestOptions(parameters, key: 5)
		try parameters.rejectPinUvAuthentication(6, protocol: 7)

		guard clientDataHash.count == 32 else { throw .invalidLength }
		guard (1...AuthenticatorInfo.maximumRelyingPartyIDLength).contains(relyingPartyID.utf8.count) else { throw .invalidLength }
		guard options.residentKey == nil else { throw .unsupportedOption }
		userPresence = options.userPresence ?? true
		userVerification = options.userVerification ?? false
	}
}

extension String {
	func truncated(toUTF8Count limit: Int) -> String {
		guard utf8.count > limit else { return self }
		var result = ""
		for character in self {
			guard result.utf8.count + character.utf8.count <= limit else { break }
			result.append(character)
		}
		return result
	}
}
