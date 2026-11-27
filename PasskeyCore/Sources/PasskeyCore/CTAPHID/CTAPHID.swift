enum CTAPHID {
	static let reportSize = 64
	static let initializationPayloadSize = reportSize - 7
	static let continuationPayloadSize = reportSize - 5
	static let maximumSequence: UInt8 = 0x7F
	static let maximumMessageSize = initializationPayloadSize + Int(maximumSequence + 1) * continuationPayloadSize
	static let broadcastChannel: UInt32 = 0xFFFF_FFFF
	static let protocolVersion: UInt8 = 2
	static let deviceVersion: [UInt8] = [0, 0, 0]

	struct Capabilities: OptionSet {
		let rawValue: UInt8
		static let cbor = Capabilities(rawValue: 0x04)
		static let noMessage = Capabilities(rawValue: 0x08)
	}

	enum Command: UInt8 {
		case ping = 0x01
		case message = 0x03
		case lock = 0x04
		case initialize = 0x06
		case wink = 0x08
		case cbor = 0x10
		case cancel = 0x11
		case keepalive = 0x3B
		case error = 0x3F
	}

	enum ErrorCode: UInt8 {
		case invalidCommand = 0x01
		case invalidLength = 0x03
		case invalidSequence = 0x04
		case messageTimeout = 0x05
		case channelBusy = 0x06
		case invalidChannel = 0x0B
		case other = 0x7F
	}

	enum KeepaliveStatus: UInt8 {
		case processing = 1
		case userPresenceNeeded = 2
	}

	static func packets(channel: UInt32, command: Command, payload: [UInt8]) -> [[UInt8]] {
		precondition(payload.count <= maximumMessageSize)
		let channelBytes = channel.bigEndianBytes
		var packets = [pad(channelBytes + [0x80 | command.rawValue] + UInt16(payload.count).bigEndianBytes + payload.prefix(initializationPayloadSize))]
		var remaining = payload.dropFirst(initializationPayloadSize)
		var sequence: UInt8 = 0
		while !remaining.isEmpty {
			packets.append(pad(channelBytes + [sequence] + remaining.prefix(continuationPayloadSize)))
			remaining = remaining.dropFirst(continuationPayloadSize)
			sequence += 1
		}
		return packets
	}

	private static func pad(_ packet: [UInt8]) -> [UInt8] {
		packet + [UInt8](repeating: 0, count: reportSize - packet.count)
	}
}

extension FixedWidthInteger {
	var bigEndianBytes: [UInt8] { withUnsafeBytes(of: bigEndian, Array.init) }

	init(bigEndianBytes bytes: some Collection<UInt8>) {
		self = bytes.reduce(0) { $0 << 8 | Self($1) }
	}
}
