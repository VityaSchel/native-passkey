enum CBOR: Hashable {
	case unsigned(UInt64)
	case negative(UInt64)
	case bytes([UInt8])
	case text(String)
	case array([CBOR])
	case map([CBOR: CBOR])
	case bool(Bool)

	init(_ value: Int) {
		self = value >= 0 ? .unsigned(UInt64(value)) : .negative(UInt64(-1 - value))
	}

	var integer: Int? {
		switch self {
		case let .unsigned(value) where value <= UInt64(Int.max): Int(value)
		case let .negative(value) where value <= UInt64(Int.max): -1 - Int(value)
		default: nil
		}
	}

	var bytes: [UInt8]? {
		guard case let .bytes(value) = self else { return nil }
		return value
	}

	var text: String? {
		guard case let .text(value) = self else { return nil }
		return value
	}

	var array: [CBOR]? {
		guard case let .array(value) = self else { return nil }
		return value
	}

	var map: [CBOR: CBOR]? {
		guard case let .map(value) = self else { return nil }
		return value
	}

	var bool: Bool? {
		guard case let .bool(value) = self else { return nil }
		return value
	}
}

extension CBOR: ExpressibleByIntegerLiteral {
	init(integerLiteral value: Int) {
		self.init(value)
	}
}

extension CBOR: ExpressibleByStringLiteral {
	init(stringLiteral value: String) {
		self = .text(value)
	}
}

extension CBOR: ExpressibleByBooleanLiteral {
	init(booleanLiteral value: Bool) {
		self = .bool(value)
	}
}

extension CBOR: ExpressibleByArrayLiteral {
	init(arrayLiteral elements: CBOR...) {
		self = .array(elements)
	}
}

extension CBOR: ExpressibleByDictionaryLiteral {
	init(dictionaryLiteral elements: (CBOR, CBOR)...) {
		self = .map(Dictionary(uniqueKeysWithValues: elements))
	}
}
