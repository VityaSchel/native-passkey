import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct CTAPHIDTests {
	@Test func fragmentsMessagesIntoReports() {
		let payload = (0..<200).map { UInt8($0) }
		let packets = CTAPHID.packets(channel: 0x0102_0304, command: .cbor, payload: payload)
		#expect(packets.count == 4)
		#expect(packets.allSatisfy { $0.count == 64 })
		#expect(packets[0].prefix(7) == [0x01, 0x02, 0x03, 0x04, 0x90, 0x00, 0xC8])
		#expect(packets[1].prefix(5) == [0x01, 0x02, 0x03, 0x04, 0x00])
		#expect(packets[3].prefix(5) == [0x01, 0x02, 0x03, 0x04, 0x02])
		#expect(CTAPHID.maximumMessageSize == 7609)
	}

	@Test func allocatesDistinctChannels() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let first = try #require(await device.allocateChannel(nonce: [1, 1, 1, 1, 1, 1, 1, 1]))
		let second = try #require(await device.allocateChannel(nonce: [2, 2, 2, 2, 2, 2, 2, 2]))
		#expect(first != second)
		#expect(![0, CTAPHID.broadcastChannel].contains(first))
		let reply = try #require(await device.waitForMessage { $0.payload.prefix(8) == [1, 1, 1, 1, 1, 1, 1, 1] })
		#expect(reply.command == CTAPHID.Command.initialize.rawValue)
		#expect(Array(reply.payload[12...]) == [2, 0, 0, 0, 0x0C])
	}

	@Test func echoesMultiPacketPing() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		let payload = (0..<1000).map { UInt8(truncatingIfNeeded: $0 * 7) }
		await device.send(channel: channel, command: .ping, payload: payload)
		let reply = try #require(await device.response(on: channel))
		#expect(reply == Message(channel: channel, command: CTAPHID.Command.ping.rawValue, payload: payload))
	}

	@Test func passesCBORToHandler() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		#expect(await device.cbor(on: channel, [0x04]) == [0x00, 0x04])
	}

	@Test func rejectsWinkMessageAndLock() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		for command in [CTAPHID.Command.wink, .message, .lock] {
			#expect(await device.exchange(on: channel, command: command, payload: [0x00]) == Message(channel: channel, command: CTAPHID.Command.error.rawValue, payload: [CTAPHID.ErrorCode.invalidCommand.rawValue]))
		}
	}

	@Test(arguments: [UInt32(0), CTAPHID.broadcastChannel, 0x1234_5678])
	func rejectsUnallocatedChannels(channel: UInt32) async {
		let device = TestDevice(handler: ScriptedHandler())
		await device.send(channel: channel, command: .cbor, payload: [0x04])
		let reply = await device.response(on: channel)
		#expect(reply?.command == CTAPHID.Command.error.rawValue)
		#expect(reply?.payload == [CTAPHID.ErrorCode.invalidChannel.rawValue])
	}

	@Test(arguments: [UInt32(0), 0x1234_5678])
	func rejectsInitOnUnallocatedChannels(channel: UInt32) async {
		let device = TestDevice(handler: ScriptedHandler())
		#expect(await device.exchange(on: channel, command: .initialize, payload: [1, 2, 3, 4, 5, 6, 7, 8])?.payload == [CTAPHID.ErrorCode.invalidChannel.rawValue])
	}

	@Test func allowsTimeForMessagesAndKeepalives() {
		let timing = CTAPHIDServer.Timing()
		#expect(timing.keepaliveInterval == .milliseconds(100))
		#expect(timing.messageTimeout == .milliseconds(500))
	}

	@Test(arguments: [7, 9, 17])
	func rejectsInitWithWrongLength(length: Int) async {
		let device = TestDevice(handler: ScriptedHandler())
		await device.send(initializationPacket(channel: CTAPHID.broadcastChannel, command: 0x86, length: length, data: Array(1...UInt8(length))))
		#expect(await device.response(on: CTAPHID.broadcastChannel)?.payload == [CTAPHID.ErrorCode.invalidLength.rawValue])
	}

	@Test func rejectsOversizedMessage() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: CTAPHID.maximumMessageSize + 1))
		#expect(await device.response(on: channel)?.payload == [CTAPHID.ErrorCode.invalidLength.rawValue])
	}

	@Test func answersOtherWhenTheResponseIsTooLarge() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		#expect(await device.exchange(on: channel, command: .cbor, payload: [UInt8](repeating: 0x04, count: CTAPHID.maximumMessageSize)) == Message(channel: channel, command: CTAPHID.Command.error.rawValue, payload: [CTAPHID.ErrorCode.other.rawValue]))
	}

	@Test func rejectsEmptyCBORMessage() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 0))
		#expect(await device.response(on: channel)?.payload == [CTAPHID.ErrorCode.invalidLength.rawValue])
	}

	@Test func rejectsOutOfOrderContinuation() async throws {
		let handler = ScriptedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 100, data: [0x04]))
		await device.send(continuationPacket(channel: channel, sequence: 1))
		#expect(await device.response(on: channel)?.payload == [CTAPHID.ErrorCode.invalidSequence.rawValue])
		await device.send(continuationPacket(channel: channel, sequence: 0))
		try await Task.sleep(for: .milliseconds(50))
		#expect(await handler.requests.isEmpty)
	}

	@Test func dropsARestartedMessage() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 100, data: [0x04]))
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 1, data: [0x04]))
		#expect(await device.response(on: channel)?.payload == [CTAPHID.ErrorCode.invalidSequence.rawValue])
		#expect(await device.cbor(on: channel, [0x04]) == [0x00, 0x04])
	}

	@Test func timesOutIncompleteMessages() async throws {
		let device = TestDevice(handler: ScriptedHandler(), timing: .init(messageTimeout: .milliseconds(20)))
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 100, data: [0x04]))
		#expect(await device.response(on: channel)?.payload == [CTAPHID.ErrorCode.messageTimeout.rawValue])
		#expect(await device.cbor(on: channel, [0x04]) == [0x00, 0x04])
	}

	@Test func ignoresSpuriousContinuationAndReportsOfTheWrongSize() async throws {
		let handler = ScriptedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(continuationPacket(channel: channel, sequence: 0, data: [0x04]))
		for size in [0, 2, 63, 65] {
			await device.send([UInt8](repeating: 0xFF, count: size))
		}
		#expect(await device.cbor(on: channel, [0x04]) == [0x00, 0x04])
		#expect(await handler.requests == [[0x04]])
		#expect(await device.messages().count == 2)
	}

	@Test func answersBusyToOtherChannelsWhileProcessing() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler)
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		await device.send(channel: first, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		#expect(await device.exchange(on: second, command: .cbor, payload: [0x04])?.payload == [CTAPHID.ErrorCode.channelBusy.rawValue])
		#expect(await device.exchange(on: first, command: .ping, payload: [0x01])?.payload == [CTAPHID.ErrorCode.channelBusy.rawValue])
		await handler.release([0x02])
		#expect(await device.waitForMessage { $0.channel == first && $0.command == CTAPHID.Command.cbor.rawValue }?.payload == [0x00, 0x02])
	}

	@Test func answersBusyWhileAnotherChannelIsAssembling() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: first, command: 0x90, length: 100, data: [0x04]))
		await device.send(channel: second, command: .cbor, payload: [0x04])
		#expect(await device.response(on: second)?.payload == [CTAPHID.ErrorCode.channelBusy.rawValue])
	}

	@Test func sendsKeepalivesWithHandlerStatus() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x01])
		let keepalive = Message(channel: channel, command: CTAPHID.Command.keepalive.rawValue, payload: [2])
		#expect(await device.waitForMessage { $0 == keepalive } != nil)
		await handler.release([0x01])
		let response = try #require(await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue })
		#expect(response.payload == [0x00, 0x01])
		let count = await device.messages().count
		try await Task.sleep(for: .milliseconds(50))
		#expect(await device.messages().count == count)
	}

	@Test func cancelStopsPendingRequest() async throws {
		let handler = ScriptedHandler(delay: .seconds(10))
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		await device.send(channel: channel, command: .cancel)
		let response = try #require(await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue })
		#expect(response.payload == [StatusCode.keepaliveCancel.rawValue])
		#expect(await handler.wasCancelled)
	}

	@Test func initOfAnotherClientLeavesTheRunningRequest() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		#expect(await device.allocateChannel() != nil)
		await handler.release([0x02])
		#expect(await device.waitForMessage { $0.channel == channel && $0.command == CTAPHID.Command.cbor.rawValue }?.payload == [0x00, 0x02])
		#expect(await handler.cancelled.isEmpty)
	}

	@Test func initOfAnotherClientLeavesAHalfSentMessage() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		let payload = [UInt8](repeating: 0x0A, count: 100)
		let packets = CTAPHID.packets(channel: channel, command: .ping, payload: payload)
		await device.send(packets[0])
		#expect(await device.allocateChannel() != nil)
		await device.send(packets[1])
		#expect(await device.response(on: channel) == Message(channel: channel, command: CTAPHID.Command.ping.rawValue, payload: payload))
	}

	@Test func cancelFromAnotherChannelIsIgnored() async throws {
		let handler = ScriptedHandler(delay: .milliseconds(200))
		let device = TestDevice(handler: handler)
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		await device.send(channel: first, command: .cbor, payload: [0x02])
		await device.send(channel: second, command: .cancel)
		let response = try #require(await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue })
		#expect(response.payload == [0x00, 0x02])
	}

	@Test func initOnBusyChannelAbortsTransaction() async throws {
		let handler = ScriptedHandler(delay: .seconds(10))
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		let nonce: [UInt8] = [9, 9, 9, 9, 9, 9, 9, 9]
		await device.send(channel: channel, command: .initialize, payload: nonce)
		let reply = try #require(await device.waitForMessage { $0.command == CTAPHID.Command.initialize.rawValue && $0.payload.prefix(8) == nonce[...] })
		#expect(UInt32(bigEndianBytes: reply.payload[8..<12]) == channel)
		#expect(await eventually { await handler.wasCancelled })
		try await Task.sleep(for: .milliseconds(50))
		#expect(await device.messages().contains { $0.command == CTAPHID.Command.cbor.rawValue } == false)
	}

	@Test(arguments: [UInt32(0), CTAPHID.broadcastChannel, 0x1234_5678])
	func neverAnswersCancel(channel: UInt32) async throws {
		let device = TestDevice(handler: ScriptedHandler())
		await device.send(channel: channel, command: .cancel)
		try await Task.sleep(for: .milliseconds(30))
		#expect(await device.messages().isEmpty)
	}

	@Test func cancelsRequestWhenAnyOfItsClientsDisconnects() async throws {
		let handler = ScriptedHandler(delay: .seconds(10))
		let connections = Connections([1, 2])
		let device = TestDevice(handler: handler, connections: connections)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		connections.set([2, 3])
		#expect(await eventually { await handler.wasCancelled })
	}

	@Test func answersCancelOnTheChannelOfAnAbandonedRequest() async throws {
		let handler = GatedHandler()
		let connections = Connections([1, 2])
		let device = TestDevice(handler: handler, connections: connections)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		connections.set([2])
		let cancelled = Message(channel: channel, command: CTAPHID.Command.cbor.rawValue, payload: [StatusCode.keepaliveCancel.rawValue])
		#expect(await device.response(on: channel) == cancelled)
		await device.send(channel: channel, command: .cbor, payload: [0x04])
		await handler.release([0x02])
		#expect(await eventually { await handler.requests == [[0x02], [0x04]] })
		await handler.release([0x04])
		let answered = Message(channel: channel, command: CTAPHID.Command.cbor.rawValue, payload: [0x00, 0x04])
		#expect(await device.waitForMessage { $0 == answered } != nil)
		#expect(await device.messages().filter { $0.command == CTAPHID.Command.cbor.rawValue } == [cancelled, answered])
		#expect(await handler.cancelled == [[0x02]])
	}

	@Test func keepsRequestWhileOtherClientsComeAndGo() async throws {
		let handler = GatedHandler()
		let connections = Connections([1])
		let device = TestDevice(handler: handler, connections: connections)
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		await device.send(channel: first, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		connections.set([1, 2])
		#expect(await device.exchange(on: second, command: .cbor, payload: [0x04])?.payload == [CTAPHID.ErrorCode.channelBusy.rawValue])
		connections.set([1])
		#expect(await device.allocateChannel() != nil)
		await handler.release([0x02])
		#expect(await device.waitForMessage { $0.channel == first && $0.command == CTAPHID.Command.cbor.rawValue }?.payload == [0x00, 0x02])
	}

	@Test(arguments: [nil, []] as [Set<UInt64>?])
	func keepsRequestWhenItsClientIsUnknown(initial: Set<UInt64>?) async throws {
		let connections = Connections(initial)
		let device = TestDevice(handler: ScriptedHandler(delay: .milliseconds(100)), connections: connections)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		connections.set([3])
		#expect(await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue }?.payload == [0x00, 0x02])
	}

	@Test func keepsRequestWhenConnectionsCannotBeRead() async throws {
		let connections = Connections([1])
		let device = TestDevice(handler: ScriptedHandler(delay: .milliseconds(100)), connections: connections)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		connections.set(nil)
		#expect(await device.waitForMessage { $0.command == CTAPHID.Command.cbor.rawValue }?.payload == [0x00, 0x02])
	}

	@Test func boundsRepliesWhenTheHostStopsReading() async throws {
		let server = CTAPHIDServer(handler: ScriptedHandler(), connections: { nil }) { _ in
			try? await Task.sleep(for: .seconds(60))
		}
		let initialize = CTAPHID.packets(channel: CTAPHID.broadcastChannel, command: .initialize, payload: [1, 2, 3, 4, 5, 6, 7, 8])[0]
		for _ in 0..<10_000 {
			await server.receive(initialize)
		}
		#expect(await server.isSaturated)
		#expect(await server.backlogCount == CTAPHIDServer.maximumBacklog)
	}

	@Test func cancelWorksWhileTheHostStopsReading() async throws {
		let handler = GatedHandler()
		let (blockade, gate) = AsyncStream.makeStream(of: Void.self)
		let server = CTAPHIDServer(handler: handler, timing: .init(keepaliveInterval: .milliseconds(1)), connections: { nil }) { _ in
			for await _ in blockade {}
		}
		let initialize = initializationPacket(channel: CTAPHID.broadcastChannel, command: 0x86, length: 8)
		await server.receive(initialize)
		await server.receive(initializationPacket(channel: 1, command: 0x90, length: 1, data: [0x02]))
		#expect(await eventually { await handler.requests == [[0x02]] })
		for _ in 0..<CTAPHIDServer.maximumBacklog {
			await server.receive(initialize)
		}
		try await Task.sleep(for: .milliseconds(50))
		#expect(await server.backlogCount == CTAPHIDServer.maximumBacklog)
		await server.receive(initializationPacket(channel: 1, command: 0x91, length: 0))
		await handler.release([0x02])
		#expect(await eventually { await handler.cancelled == [[0x02]] })
		gate.finish()
	}

	@Test func stopCancelsTheOpenRequestAndSendsNothingMore() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler, timing: .init(keepaliveInterval: .seconds(60)))
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		let sent = await device.log.packets.count
		await device.server.stop()
		await handler.release([0x02])
		#expect(await eventually { await handler.cancelled == [[0x02]] })
		try await Task.sleep(for: .milliseconds(50))
		#expect(await device.log.packets.count == sent)
	}

	@Test func stopDropsQueuedReplies() async throws {
		let log = PacketLog()
		let (blockade, gate) = AsyncStream.makeStream(of: Void.self)
		let server = CTAPHIDServer(handler: ScriptedHandler(), connections: { nil }) { packet in
			await log.append(packet)
			for await _ in blockade {}
		}
		for _ in 0..<10 {
			await server.receive(initializationPacket(channel: CTAPHID.broadcastChannel, command: 0x86, length: 8))
		}
		#expect(await eventually { await log.packets.count == 1 })
		await server.stop()
		gate.finish()
		try await Task.sleep(for: .milliseconds(50))
		#expect(await log.packets.count == 1)
	}

	@Test func ignoresReportsAfterStop() async throws {
		let handler = ScriptedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.server.stop()
		await device.send(channel: channel, command: .cbor, payload: [0x04])
		await device.send(channel: CTAPHID.broadcastChannel, command: .initialize, payload: [2, 2, 2, 2, 2, 2, 2, 2])
		try await Task.sleep(for: .milliseconds(50))
		#expect(await handler.requests.isEmpty)
		#expect(await device.server.backlogCount == 0)
	}

	@Test(arguments: [true, false])
	func releasesTheDeviceWhenStoppedOrDropped(isStopped: Bool) async {
		final class Device: Sendable {}
		var device: Device? = Device()
		weak let released = device
		var server: CTAPHIDServer? = CTAPHIDServer(handler: ScriptedHandler(), connections: { nil }) { [device] _ in _ = device }
		device = nil
		#expect(released != nil)
		if isStopped {
			await server?.stop()
		} else {
			server = nil
		}
		#expect(await eventually { released == nil })
		withExtendedLifetime(server) {}
	}

	@Test func handlesNoAbortedRequestThatWaitedForItsTurn() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler)
		let channel = try #require(await device.allocateChannel())
		await device.send(channel: channel, command: .cbor, payload: [0x02])
		#expect(await eventually { await handler.requests == [[0x02]] })
		for _ in 0..<100 {
			await device.send(channel: channel, command: .initialize, payload: [1, 2, 3, 4, 5, 6, 7, 8])
			await device.send(channel: channel, command: .cbor, payload: [0x03])
		}
		await device.send(channel: channel, command: .initialize, payload: [1, 2, 3, 4, 5, 6, 7, 8])
		await device.send(channel: channel, command: .cbor, payload: [0x04])
		await handler.release([0x02])
		#expect(await eventually { await handler.requests == [[0x02], [0x04]] })
		await handler.release([0x04])
		#expect(await device.waitForMessage { $0.channel == channel && $0.payload == [0x00, 0x04] } != nil)
		#expect(await handler.requests == [[0x02], [0x04]])
	}

	@Test func neverAnswersARequestWithTheResultOfAnAbortedOne() async throws {
		let handler = GatedHandler()
		let device = TestDevice(handler: handler)
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		await device.send(channel: first, command: .cbor, payload: [0x01])
		#expect(await eventually { await handler.requests == [[0x01]] })
		#expect(await device.exchange(on: first, command: .initialize, payload: [3, 3, 3, 3, 3, 3, 3, 3])?.command == CTAPHID.Command.initialize.rawValue)
		await device.send(channel: second, command: .cbor, payload: [0x02])
		try await Task.sleep(for: .milliseconds(50))
		#expect(await handler.requests == [[0x01]])
		await handler.release([0x01])
		#expect(await eventually { await handler.requests == [[0x01], [0x02]] })
		await handler.release([0x02])
		#expect(await device.response(on: second)?.payload == [0x00, 0x02])
		#expect(await device.messages().count { $0.command == CTAPHID.Command.cbor.rawValue } == 1)
	}

	@Test func ignoresContinuationFromAnotherChannel() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let first = try #require(await device.allocateChannel())
		let second = try #require(await device.allocateChannel())
		let payload = [UInt8](repeating: 0x0A, count: 100)
		let packets = CTAPHID.packets(channel: first, command: .ping, payload: payload)
		await device.send(packets[0])
		await device.send(continuationPacket(channel: second, sequence: 0, data: [UInt8](repeating: 0x0B, count: 59)))
		await device.send(packets[1])
		#expect(await device.response(on: first) == Message(channel: first, command: CTAPHID.Command.ping.rawValue, payload: payload))
	}

	@Test func initDropsAHalfSentMessage() async throws {
		let device = TestDevice(handler: ScriptedHandler())
		let channel = try #require(await device.allocateChannel())
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 100, data: [0x01]))
		#expect(await device.exchange(on: channel, command: .initialize, payload: [2, 2, 2, 2, 2, 2, 2, 2])?.command == CTAPHID.Command.initialize.rawValue)
		#expect(await device.cbor(on: channel, [0x04]) == [0x00, 0x04])
	}

	@Test func timeoutOfACompletedMessageDoesNotEndTheNextOne() async throws {
		let messageTimeout = Duration.milliseconds(600)
		let device = TestDevice(handler: ScriptedHandler(), timing: .init(messageTimeout: messageTimeout))
		let channel = try #require(await device.allocateChannel())
		#expect(await device.exchange(on: channel, command: .ping, payload: [UInt8](repeating: 0x0A, count: 100))?.command == CTAPHID.Command.ping.rawValue)
		try await Task.sleep(for: messageTimeout / 2)
		let before = await device.messages().count
		let started = ContinuousClock.now
		await device.send(initializationPacket(channel: channel, command: 0x90, length: 100, data: [0x04]))
		#expect(await device.response(on: channel, after: before)?.payload == [CTAPHID.ErrorCode.messageTimeout.rawValue])
		#expect(ContinuousClock.now - started >= messageTimeout)
	}
}
