import CryptoKit
import Foundation
import Synchronization
@testable import PasskeyCore

actor ScriptedHandler: CTAPHIDHandler {
	private let delay: Duration
	private(set) var requests: [[UInt8]] = []
	private(set) var wasCancelled = false

	init(delay: Duration = .zero) {
		self.delay = delay
	}

	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		requests.append(request)
		if delay > .zero {
			try? await Task.sleep(for: delay)
		}
		if Task.isCancelled {
			wasCancelled = true
			return [StatusCode.keepaliveCancel.rawValue]
		}
		return [0x00] + request
	}
}

actor GatedHandler: CTAPHIDHandler {
	private(set) var requests: [[UInt8]] = []
	private(set) var cancelled: [[UInt8]] = []
	private var gates: [[UInt8]: CheckedContinuation<Void, Never>] = [:]

	func handle(_ request: [UInt8], keepalive: KeepaliveSignal) async -> [UInt8] {
		requests.append(request)
		keepalive.status = .userPresenceNeeded
		await withCheckedContinuation { gates[request] = $0 }
		if Task.isCancelled {
			cancelled.append(request)
		}
		return [0x00] + request
	}

	func release(_ request: [UInt8]) {
		gates.removeValue(forKey: request)?.resume()
	}
}
