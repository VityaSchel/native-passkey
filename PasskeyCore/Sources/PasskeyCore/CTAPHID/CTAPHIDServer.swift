import os
import Synchronization

public protocol CTAPHIDHandler: Sendable {
	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8]
}

public final class KeepaliveSignal: Sendable {
	private let state = Mutex(CTAPHID.KeepaliveStatus.processing)

	var status: CTAPHID.KeepaliveStatus {
		get { state.withLock { $0 } }
		set { state.withLock { $0 = newValue } }
	}
}

private final class Backlog: Sendable {
	let messages = Mutex(0)
}

public actor CTAPHIDServer {
	struct Timing {
		var keepaliveInterval = Duration.milliseconds(100)
		var messageTimeout = Duration.milliseconds(500)
	}

	private struct Assembly {
		let id: Int
		let channel: UInt32
		let command: UInt8
		let length: Int
		var payload: [UInt8]
		var nextSequence: UInt8 = 0

		var isComplete: Bool { payload.count == length }
	}

	private struct Transaction {
		let id: Int
		let channel: UInt32
		let connections: Set<UInt64>?
		let work: Task<Void, Never>
		let keepalive: Task<Void, any Error>
	}

	private static let signposter = OSSignposter(subsystem: "dev.hloth.nativepasskey", category: "CTAPHID")
	static let maximumBacklog = 1024

	private let handler: any CTAPHIDHandler
	private let timing: Timing
	private let connections: @Sendable () -> Set<UInt64>?
	private let outbox: AsyncStream<[[UInt8]]>.Continuation
	private let backlog = Backlog()
	private let writer: Task<Void, Never>
	private var allocatedChannels: UInt64 = 0
	private var nextIdentifier = 0
	private var assembly: Assembly?
	private var transaction: Transaction?
	private var unwinding: Task<Void, Never>?
	private var isStopped = false

	public init(handler: any CTAPHIDHandler, connections: @escaping @Sendable () -> Set<UInt64>?, send: @escaping @Sendable ([UInt8]) async -> Void) {
		self.init(handler: handler, timing: Timing(), connections: connections, send: send)
	}

	init(handler: any CTAPHIDHandler, timing: Timing, connections: @escaping @Sendable () -> Set<UInt64>?, send: @escaping @Sendable ([UInt8]) async -> Void) {
		self.handler = handler
		self.timing = timing
		self.connections = connections
		let (messages, outbox) = AsyncStream.makeStream(of: [[UInt8]].self)
		self.outbox = outbox
		writer = Task { [backlog] in
			for await packets in messages {
				for packet in packets {
					guard !Task.isCancelled else { return }
					await send(packet)
				}
				backlog.messages.withLock { $0 -= 1 }
			}
		}
	}

	deinit {
		outbox.finish()
	}

	public func stop() {
		isStopped = true
		assembly = nil
		abortTransaction()
		outbox.finish()
		writer.cancel()
	}

	public func receive(_ report: [UInt8]) {
		guard !isStopped, report.count == CTAPHID.reportSize else { return }
		let channel = UInt32(bigEndianBytes: report[0..<4])
		guard !isSaturated || report[4] == CTAPHID.Command.cancel.rawValue | 0x80 else { return }
		if report[4] & 0x80 != 0 {
			receiveInitialization(channel: channel, command: report[4] & 0x7F, length: Int(report[5]) << 8 | Int(report[6]), data: report[7...])
		} else {
			receiveContinuation(channel: channel, sequence: report[4], data: report[5...])
		}
	}

	private func receiveInitialization(channel: UInt32, command: UInt8, length: Int, data: ArraySlice<UInt8>) {
		if let current = transaction, current.channel != channel {
			abortAbandonedTransaction()
		}
		switch CTAPHID.Command(rawValue: command) {
		case .initialize:
			initialize(channel: channel, length: length, nonce: data.prefix(8))
		case .cancel:
			if transaction?.channel == channel {
				transaction?.work.cancel()
			}
		case _ where !isAllocated(channel):
			sendError(.invalidChannel, on: channel)
		case _ where assembly?.channel == channel:
			assembly = nil
			sendError(.invalidSequence, on: channel)
		case _ where assembly != nil || transaction != nil:
			sendError(.channelBusy, on: channel)
		case _ where length > CTAPHID.maximumMessageSize:
			sendError(.invalidLength, on: channel)
		default:
			let started = Assembly(id: makeIdentifier(), channel: channel, command: command, length: length, payload: Array(data.prefix(length)))
			if started.isComplete {
				dispatch(started)
			} else {
				assembly = started
				expireAssembly(started.id)
			}
		}
	}

	private func receiveContinuation(channel: UInt32, sequence: UInt8, data: ArraySlice<UInt8>) {
		guard var current = assembly, current.channel == channel else { return }
		guard sequence == current.nextSequence else {
			assembly = nil
			return sendError(.invalidSequence, on: channel)
		}
		current.payload += data.prefix(current.length - current.payload.count)
		current.nextSequence += 1
		if current.isComplete {
			assembly = nil
			dispatch(current)
		} else {
			assembly = current
		}
	}

	private func initialize(channel: UInt32, length: Int, nonce: ArraySlice<UInt8>) {
		guard channel == CTAPHID.broadcastChannel || isAllocated(channel) else { return sendError(.invalidChannel, on: channel) }
		guard length == 8 else { return sendError(.invalidLength, on: channel) }
		if assembly?.channel == channel {
			assembly = nil
		}
		if transaction?.channel == channel {
			abortTransaction()
		}
		let assigned = channel == CTAPHID.broadcastChannel ? allocateChannel() : channel
		let capabilities: CTAPHID.Capabilities = [.cbor, .noMessage]
		send(.initialize, Array(nonce) + assigned.bigEndianBytes + [CTAPHID.protocolVersion] + CTAPHID.deviceVersion + [capabilities.rawValue], on: channel)
	}

	private func dispatch(_ message: Assembly) {
		switch CTAPHID.Command(rawValue: message.command) {
		case .ping:
			send(.ping, message.payload, on: message.channel)
		case .cbor where message.payload.isEmpty:
			sendError(.invalidLength, on: message.channel)
		case .cbor:
			begin(message)
		default:
			sendError(.invalidCommand, on: message.channel)
		}
	}

	private func begin(_ message: Assembly) {
		Self.signposter.emitEvent("Request received", "command \(message.payload[0])")
		let signal = KeepaliveSignal()
		let work = Task { [handler, unwinding] in
			await unwinding?.value
			let response = Task.isCancelled ? [StatusCode.keepaliveCancel.rawValue] : await handler.handle(message.payload, keepalive: signal)
			self.complete(message.id, response: response)
		}
		let keepalive = Task {
			while true {
				try await Task.sleep(for: self.timing.keepaliveInterval)
				self.abortAbandonedTransaction()
				guard self.transaction?.id == message.id else { return }
				if !self.isSaturated {
					self.send(.keepalive, [signal.status.rawValue], on: message.channel)
				}
			}
		}
		transaction = Transaction(id: message.id, channel: message.channel, connections: connections(), work: work, keepalive: keepalive)
	}

	private func abortTransaction() {
		guard let current = transaction else { return }
		current.work.cancel()
		current.keepalive.cancel()
		unwinding = current.work
		transaction = nil
	}

	private func abortAbandonedTransaction() {
		guard let current = transaction, let requesters = current.connections, let open = connections(), !requesters.isSubset(of: open) else { return }
		abortTransaction()
		send(.cbor, [StatusCode.keepaliveCancel.rawValue], on: current.channel)
	}

	private func complete(_ id: Int, response: [UInt8]) {
		guard let current = transaction, current.id == id else { return }
		transaction = nil
		current.keepalive.cancel()
		guard response.count <= CTAPHID.maximumMessageSize else { return sendError(.other, on: current.channel) }
		send(.cbor, response, on: current.channel)
		Self.signposter.emitEvent("Response sent", "status \(response.first ?? 0xFF)")
	}

	private func expireAssembly(_ id: Int) {
		Task {
			try? await Task.sleep(for: self.timing.messageTimeout)
			guard let current = self.assembly, current.id == id else { return }
			self.assembly = nil
			self.sendError(.messageTimeout, on: current.channel)
		}
	}

	private func isAllocated(_ channel: UInt32) -> Bool {
		channel != 0 && channel != CTAPHID.broadcastChannel && UInt64(channel) <= allocatedChannels
	}

	private func allocateChannel() -> UInt32 {
		defer { allocatedChannels += 1 }
		return UInt32(allocatedChannels % UInt64(CTAPHID.broadcastChannel - 1) + 1)
	}

	private func makeIdentifier() -> Int {
		nextIdentifier &+= 1
		return nextIdentifier
	}

	var backlogCount: Int { backlog.messages.withLock { $0 } }

	var isSaturated: Bool { backlogCount >= Self.maximumBacklog }

	private func send(_ command: CTAPHID.Command, _ payload: [UInt8], on channel: UInt32) {
		backlog.messages.withLock { $0 += 1 }
		outbox.yield(CTAPHID.packets(channel: channel, command: command, payload: payload))
	}

	private func sendError(_ code: CTAPHID.ErrorCode, on channel: UInt32) {
		send(.error, [code.rawValue], on: channel)
	}
}
