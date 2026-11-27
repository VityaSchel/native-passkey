extension CBOR {
	var encoded: [UInt8] {
		var output: [UInt8] = []
		encode(into: &output)
		return output
	}

	private func encode(into output: inout [UInt8]) {
		switch self {
		case let .unsigned(value):
			Self.appendHeader(majorType: 0, argument: value, to: &output)
		case let .negative(value):
			Self.appendHeader(majorType: 1, argument: value, to: &output)
		case let .bytes(value):
			Self.appendHeader(majorType: 2, argument: UInt64(value.count), to: &output)
			output += value
		case let .text(value):
			Self.appendHeader(majorType: 3, argument: UInt64(value.utf8.count), to: &output)
			output += value.utf8
		case let .array(items):
			Self.appendHeader(majorType: 4, argument: UInt64(items.count), to: &output)
			for item in items {
				item.encode(into: &output)
			}
		case let .map(entries):
			Self.appendHeader(majorType: 5, argument: UInt64(entries.count), to: &output)
			for (key, value) in entries.map({ ($0.key.encoded, $0.value) }).sorted(by: { Self.canonicallyPrecedes($0.0, $1.0) }) {
				output += key
				value.encode(into: &output)
			}
		case let .bool(value):
			output.append(value ? 0xF5 : 0xF4)
		}
	}

	private static func canonicallyPrecedes(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
		let (lhsMajorType, rhsMajorType) = (lhs[0] >> 5, rhs[0] >> 5)
		if lhsMajorType != rhsMajorType { return lhsMajorType < rhsMajorType }
		if lhs.count != rhs.count { return lhs.count < rhs.count }
		return lhs.lexicographicallyPrecedes(rhs)
	}

	private static func appendHeader(majorType: UInt8, argument: UInt64, to output: inout [UInt8]) {
		let type = majorType << 5
		switch argument {
		case 0..<24:
			output.append(type | UInt8(argument))
		case 24...0xFF:
			output += [type | 24, UInt8(argument)]
		case 0x100...0xFFFF:
			output += [type | 25] + UInt16(argument).bigEndianBytes
		case 0x1_0000...0xFFFF_FFFF:
			output += [type | 26] + UInt32(argument).bigEndianBytes
		default:
			output += [type | 27] + argument.bigEndianBytes
		}
	}
}
