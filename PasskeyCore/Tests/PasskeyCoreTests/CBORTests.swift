import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct CBORTests {
	@Test(arguments: [
		(CBOR(0), [0x00]),
		(CBOR(23), [0x17]),
		(CBOR(24), [0x18, 0x18]),
		(CBOR(255), [0x18, 0xFF]),
		(CBOR(256), [0x19, 0x01, 0x00]),
		(CBOR(65_536), [0x1A, 0x00, 0x01, 0x00, 0x00]),
		(CBOR(Int.max), [0x1B, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
		(CBOR(-1), [0x20]),
		(CBOR(-7), [0x26]),
		(CBOR(-25), [0x38, 0x18]),
		(CBOR.bytes([1, 2]), [0x42, 0x01, 0x02]),
		(CBOR("rk"), [0x62, 0x72, 0x6B]),
		(CBOR(true), [0xF5]),
		(CBOR(false), [0xF4]),
		(CBOR.array([1, "a"]), [0x82, 0x01, 0x61, 0x61]),
	] as [(CBOR, [UInt8])])
	func encodesMinimally(value: CBOR, expected: [UInt8]) throws {
		#expect(value.encoded == expected)
		#expect(try CBOR(decoding: expected) == value)
	}

	@Test func sortsMapKeysCanonically() {
		let map: CBOR = [-3: 0, "displayName": 0, 1: 0, "id": 0, 3: 0, -1: 0, 256: 0, "name": 0, -2: 0]
		let keys: [CBOR] = [1, 3, 256, -1, -2, -3, "id", "name", "displayName"]
		#expect(map.encoded == [0xA9] + Array(keys.map { $0.encoded + [0x00] }.joined()))
	}

	@Test func decodesNestedStructures() throws {
		let value: CBOR = [1: [["alg": -7, "type": "public-key"]], 2: ["id": .bytes([0xAA]), "name": "ünïcødé"], 3: [true, false]]
		#expect(try CBOR(decoding: value.encoded) == value)
	}

	@Test(arguments: [
		([], CBORError.truncated),
		([0x18], .truncated),
		([0x19, 0x01], .truncated),
		([0x43, 0x01, 0x02], .truncated),
		([0x5B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], .truncated),
		([0x9B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], .truncated),
		([0xBB, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], .truncated),
		([0xA2, 0x01, 0x02], .truncated),
		([0x5F, 0x41, 0x00, 0xFF], .indefiniteLength),
		([0x7F, 0x61, 0x61, 0xFF], .indefiniteLength),
		([0x9F, 0x01, 0xFF], .indefiniteLength),
		([0xBF, 0x01, 0x02, 0xFF], .indefiniteLength),
		([0xFF], .indefiniteLength),
		([0xC0, 0x61, 0x61], .unsupportedType),
		([0xD8, 0x20, 0x61, 0x61], .unsupportedType),
		([0xF6], .unsupportedType),
		([0xF7], .unsupportedType),
		([0xF8, 0x20], .unsupportedType),
		([0xF9, 0x3C, 0x00], .unsupportedType),
		([0xFA, 0x47, 0xC3, 0x50, 0x00], .unsupportedType),
		([0xFB, 0, 0, 0, 0, 0, 0, 0, 0], .unsupportedType),
		([0x1C], .unsupportedType),
		([0x5D], .unsupportedType),
		([0x62, 0xC3, 0x28], .invalidUTF8),
		([0x61, 0xFF], .invalidUTF8),
		([0x63, 0xED, 0xA0, 0x80], .invalidUTF8),
		([0xA2, 0x01, 0x00, 0x01, 0x00], .duplicateKey),
		([0xA2, 0x61, 0x61, 0x00, 0x61, 0x61, 0x01], .duplicateKey),
		([0x01, 0x00], .trailingBytes),
	] as [([UInt8], CBORError)])
	func rejectsMalformedInput(bytes: [UInt8], expected: CBORError) {
		#expect(throws: expected) { try CBOR(decoding: bytes) }
	}

	@Test func limitsNestingDepth() throws {
		let allowed = [UInt8](repeating: 0x81, count: CBOR.maximumDepth) + [0x00]
		#expect(throws: Never.self) { try CBOR(decoding: allowed) }
		let tooDeep = [UInt8](repeating: 0x81, count: CBOR.maximumDepth + 1) + [0x00]
		#expect(throws: CBORError.nestingTooDeep) { try CBOR(decoding: tooDeep) }
		let deepMaps = Array([[UInt8]](repeating: [0xA1, 0x00], count: 10_000).joined())
		#expect(throws: CBORError.nestingTooDeep) { try CBOR(decoding: deepMaps) }
	}

	@Test func readsIntegerBoundaries() throws {
		#expect(try CBOR(decoding: [0x1B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]) == .unsigned(.max))
		#expect(try CBOR(decoding: [0x3B, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]) == .negative(.max))
		#expect(CBOR.unsigned(.max).integer == nil)
		#expect(CBOR.negative(.max).integer == nil)
		#expect(CBOR.negative(UInt64(Int.max)).integer == Int.min)
	}
}
