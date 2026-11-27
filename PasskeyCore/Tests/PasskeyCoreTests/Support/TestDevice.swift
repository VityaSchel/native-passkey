import Synchronization
@testable import PasskeyCore

actor PacketLog {
	private(set) var packets: [[UInt8]] = []

	func append(_ packet: [UInt8]) {
		packets.append(packet)
	}
}

final class Connections: Sendable {
	private let open: Mutex<Set<UInt64>?>

	init(_ open: Set<UInt64>?) {
		self.open = Mutex(open)
	}

	func set(_ open: Set<UInt64>?) {
		self.open.withLock { $0 = open }
	}

	func identifiers() -> Set<UInt64>? {
		open.withLock { $0 }
	}
}

struct Message: Equatable {
	let channel: UInt32
	let command: UInt8
	let payload: [UInt8]
}

struct TestDevice {
	static let fastTiming = CTAPHIDServer.Timing(keepaliveInterval: .milliseconds(10), messageTimeout: .seconds(10))

	let server: CTAPHIDServer
	let log = PacketLog()

	init(handler: any CTAPHIDHandler, timing: CTAPHIDServer.Timing = fastTiming, connections: Connections = Connections(nil)) {
		let log = log
		server = CTAPHIDServer(handler: handler, timing: timing, connections: connections.identifiers) { await log.append($0) }
	}

	func send(_ report: [UInt8]) async {
		await server.receive(report)
	}

	func send(channel: UInt32, command: CTAPHID.Command, payload: [UInt8] = []) async {
		for packet in CTAPHID.packets(channel: channel, command: command, payload: payload) {
			await server.receive(packet)
		}
	}

	func messages() async -> [Message] {
		var messages: [Message] = []
		var current: (channel: UInt32, command: UInt8, length: Int, payload: [UInt8])?
		for packet in await log.packets {
			let channel = UInt32(bigEndianBytes: packet[0..<4])
			if packet[4] & 0x80 != 0 {
				let length = Int(packet[5]) << 8 | Int(packet[6])
				current = (channel, packet[4] & 0x7F, length, Array(packet[7...].prefix(length)))
			} else if var assembling = current {
				assembling.payload += packet[5...].prefix(assembling.length - assembling.payload.count)
				current = assembling
			}
			if let complete = current, complete.payload.count == complete.length {
				messages.append(Message(channel: complete.channel, command: complete.command, payload: complete.payload))
				current = nil
			}
		}
		return messages
	}

	func waitForMessage(after skipped: Int = 0, where predicate: (Message) -> Bool) async -> Message? {
		var match: Message?
		_ = await eventually {
			match = await messages().dropFirst(skipped).first(where: predicate)
			return match != nil
		}
		return match
	}

	func response(on channel: UInt32, after skipped: Int = 0) async -> Message? {
		await waitForMessage(after: skipped) { $0.channel == channel && $0.command != CTAPHID.Command.keepalive.rawValue }
	}

	func allocateChannel(nonce: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]) async -> UInt32? {
		let before = await messages().count
		await send(channel: CTAPHID.broadcastChannel, command: .initialize, payload: nonce)
		let reply = await waitForMessage(after: before) { $0.channel == CTAPHID.broadcastChannel && Array($0.payload.prefix(8)) == nonce }
		return reply.map { UInt32(bigEndianBytes: $0.payload[8..<12]) }
	}

	func exchange(on channel: UInt32, command: CTAPHID.Command, payload: [UInt8] = []) async -> Message? {
		let before = await messages().count
		await send(channel: channel, command: command, payload: payload)
		return await response(on: channel, after: before)
	}

	func cbor(on channel: UInt32, _ request: [UInt8]) async -> [UInt8]? {
		guard let reply = await exchange(on: channel, command: .cbor, payload: request), reply.command == CTAPHID.Command.cbor.rawValue else { return nil }
		return reply.payload
	}
}

func initializationPacket(channel: UInt32, command: UInt8, length: Int, data: [UInt8] = []) -> [UInt8] {
	let header = channel.bigEndianBytes + [command, UInt8(length >> 8), UInt8(length & 0xFF)]
	return Array((header + data + [UInt8](repeating: 0, count: 64)).prefix(64))
}

func continuationPacket(channel: UInt32, sequence: UInt8, data: [UInt8] = []) -> [UInt8] {
	Array((channel.bigEndianBytes + [sequence] + data + [UInt8](repeating: 0, count: 64)).prefix(64))
}
