import Synchronization

struct EchoHandler: CTAPHIDHandler {
	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		if !request[0].isMultiple(of: 2) {
			keepalive.status = .userPresenceNeeded
			try? await Task.sleep(for: .milliseconds(2))
		}
		return [Task.isCancelled ? StatusCode.keepaliveCancel.rawValue : StatusCode.success.rawValue] + request
	}
}

final class PacketChecker: Sendable {
	private struct OpenMessage {
		let channel: UInt32
		var missing: Int
		var nextSequence: UInt8 = 0
	}

	private struct State {
		var addressed: Set<UInt32> = []
		var allocated: Set<UInt32> = []
		var open: OpenMessage?
	}

	private let state = Mutex(State())

	func received(_ report: [UInt8]) {
		guard report.count == CTAPHID.reportSize else { return }
		_ = state.withLock { $0.addressed.insert(UInt32(bigEndianBytes: report[0..<4])) }
	}

	func sent(_ packet: [UInt8]) {
		precondition(packet.count == CTAPHID.reportSize)
		state.withLock { state in
			let channel = UInt32(bigEndianBytes: packet[0..<4])
			if let open = state.open {
				precondition(channel == open.channel && packet[4] == open.nextSequence)
				let missing = open.missing - CTAPHID.continuationPayloadSize
				precondition(missing >= 0 || packet.suffix(-missing).allSatisfy { $0 == 0 })
				state.open = missing > 0 ? OpenMessage(channel: channel, missing: missing, nextSequence: open.nextSequence + 1) : nil
			} else {
				precondition(packet[4] & 0x80 != 0)
				let length = Int(packet[5]) << 8 | Int(packet[6])
				precondition(length <= CTAPHID.maximumMessageSize)
				check(CTAPHID.Command(rawValue: packet[4] & 0x7F), channel: channel, length: length, payload: packet[7...], &state)
				let missing = length - CTAPHID.initializationPayloadSize
				precondition(missing >= 0 || packet.suffix(-missing).allSatisfy { $0 == 0 })
				state.open = missing > 0 ? OpenMessage(channel: channel, missing: missing) : nil
			}
		}
	}

	private func check(_ command: CTAPHID.Command?, channel: UInt32, length: Int, payload: ArraySlice<UInt8>, _ state: inout State) {
		switch command {
		case .initialize:
			precondition(length == 17 && state.addressed.contains(channel))
			let assigned = UInt32(bigEndianBytes: payload.dropFirst(8).prefix(4))
			precondition(assigned != 0 && assigned != CTAPHID.broadcastChannel)
			precondition(channel == CTAPHID.broadcastChannel ? state.allocated.insert(assigned).inserted : channel == assigned && state.allocated.contains(channel))
		case .error:
			precondition(length == 1 && state.addressed.contains(channel) && CTAPHID.ErrorCode(rawValue: payload[payload.startIndex]) != nil)
		case .keepalive:
			precondition(length == 1 && state.allocated.contains(channel) && CTAPHID.KeepaliveStatus(rawValue: payload[payload.startIndex]) != nil)
		case .cbor:
			precondition(length > 0 && state.allocated.contains(channel))
		case .ping:
			precondition(state.allocated.contains(channel))
		case .message, .lock, .wink, .cancel, nil:
			preconditionFailure()
		}
	}
}

@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzCTAPHID(_ data: UnsafePointer<UInt8>, _ count: Int) -> CInt {
	let bytes = Array(UnsafeBufferPointer(start: data, count: count))
	runBlocking {
		let checker = PacketChecker()
		let connection = Mutex<UInt8>(0)
		let server = CTAPHIDServer(handler: EchoHandler(), timing: .init(keepaliveInterval: .milliseconds(1), messageTimeout: .milliseconds(1)), connections: { [UInt64(connection.withLock { $0 })] }, send: checker.sent)
		var pauses = 2
		for start in stride(from: 0, to: bytes.count, by: CTAPHID.reportSize) {
			let report = Array(bytes[start..<min(start + CTAPHID.reportSize, bytes.count)])
			checker.received(report)
			connection.withLock { $0 = report[report.count - 1] & 0x7F }
			await server.receive(report)
			if report[report.count - 1] & 0x80 != 0, pauses > 0 {
				pauses -= 1
				try? await Task.sleep(for: .milliseconds(3))
			}
		}
		while await server.backlogCount > 0 {
			await Task.yield()
		}
		await server.stop()
	}
	return 0
}
