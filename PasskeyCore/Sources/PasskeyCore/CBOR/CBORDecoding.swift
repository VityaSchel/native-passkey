enum CBORError: Error {
	case truncated
	case trailingBytes
	case unsupportedType
	case indefiniteLength
	case invalidUTF8
	case duplicateKey
	case nestingTooDeep
}

extension CBOR {
	static let maximumDepth = 8

	init(decoding bytes: [UInt8]) throws(CBORError) {
		var reader = Reader(bytes: bytes)
		self = try reader.readItem(depth: 0)
		guard reader.position == bytes.count else { throw .trailingBytes }
	}
}

private struct Reader {
	let bytes: [UInt8]
	var position = 0

	var remaining: Int { bytes.count - position }

	mutating func readItem(depth: Int) throws(CBORError) -> CBOR {
		let initial = try readBytes(count: 1)[0]
		let majorType = initial >> 5
		let additionalInformation = initial & 0x1F

		switch majorType {
		case 0: return .unsigned(try readArgument(additionalInformation))
		case 1: return .negative(try readArgument(additionalInformation))
		case 2: return .bytes(try readBytes(count: readArgument(additionalInformation)))
		case 3:
			guard let text = String(validating: try readBytes(count: readArgument(additionalInformation)), as: UTF8.self) else { throw .invalidUTF8 }
			return .text(text)
		case 4:
			let count = try readArgument(additionalInformation)
			guard depth < CBOR.maximumDepth else { throw .nestingTooDeep }
			var items: [CBOR] = []
			for _ in 0..<count {
				items.append(try readItem(depth: depth + 1))
			}
			return .array(items)
		case 5:
			let count = try readArgument(additionalInformation)
			guard depth < CBOR.maximumDepth else { throw .nestingTooDeep }
			var entries: [CBOR: CBOR] = [:]
			for _ in 0..<count {
				let key = try readItem(depth: depth + 1)
				let value = try readItem(depth: depth + 1)
				guard entries.updateValue(value, forKey: key) == nil else { throw .duplicateKey }
			}
			return .map(entries)
		case 7:
			switch additionalInformation {
			case 20: return .bool(false)
			case 21: return .bool(true)
			case 31: throw .indefiniteLength
			default: throw .unsupportedType
			}
		default:
			throw .unsupportedType
		}
	}

	mutating func readArgument(_ additionalInformation: UInt8) throws(CBORError) -> UInt64 {
		switch additionalInformation {
		case 0...23: UInt64(additionalInformation)
		case 24...27: UInt64(bigEndianBytes: try readBytes(count: 1 << (additionalInformation - 24)))
		case 31: throw .indefiniteLength
		default: throw .unsupportedType
		}
	}

	mutating func readBytes(count: UInt64) throws(CBORError) -> [UInt8] {
		guard count <= UInt64(remaining) else { throw .truncated }
		defer { position += Int(count) }
		return Array(bytes[position..<position + Int(count)])
	}
}
