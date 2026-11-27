enum AuthenticatorInfo {
	static let aaguid = [UInt8](repeating: 0, count: 16)
	static let maximumCredentialCountInList = 16
	static let credentialIDLength = 32
	static let maximumRelyingPartyIDLength = 253
	static let es256 = -7

	static let response: CBOR = [
		0x01: ["FIDO_2_0", "FIDO_2_1"],
		0x03: .bytes(aaguid),
		0x04: ["rk": true, "up": true, "uv": true, "plat": false, "alwaysUv": true],
		0x05: CBOR(CTAPHID.maximumMessageSize),
		0x07: CBOR(maximumCredentialCountInList),
		0x08: CBOR(credentialIDLength),
		0x09: ["usb"],
		0x0A: [["alg": CBOR(es256), "type": "public-key"]],
	]
}

enum AuthenticatorData {
	struct Flags: OptionSet {
		let rawValue: UInt8
		static let userPresent = Flags(rawValue: 0x01)
		static let userVerified = Flags(rawValue: 0x04)
		static let attestedCredentialData = Flags(rawValue: 0x40)
	}

	static func make(relyingPartyHash: [UInt8], flags: Flags) -> [UInt8] {
		relyingPartyHash + [flags.rawValue, 0, 0, 0, 0]
	}

	static func attested(relyingPartyHash: [UInt8], credentialID id: [UInt8], x963 key: [UInt8]) throws(StatusCode) -> [UInt8] {
		guard key.count == 65, key[0] == 0x04 else { throw .other }
		let coseKey: CBOR = [1: 2, 3: CBOR(AuthenticatorInfo.es256), -1: 1, -2: .bytes(Array(key[1...32])), -3: .bytes(Array(key[33...64]))]
		return make(relyingPartyHash: relyingPartyHash, flags: [.userPresent, .userVerified, .attestedCredentialData]) + AuthenticatorInfo.aaguid + UInt16(id.count).bigEndianBytes + id + coseKey.encoded
	}
}
