import Synchronization

public final class PromptPacing: Sendable {
	public struct Prompt: Sendable {
		fileprivate let pacing: PromptPacing
		fileprivate let part: Int

		public func openDialog() -> Dialog {
			Dialog(pacing: pacing, part: pacing.state.withLock { $0.openPart() })
		}

		public func end<Verification>(_ request: ApprovalRequest, _ result: ApprovalResult<Verification>) {
			if case .approved = result, request == .select {
				pacing.close(part, pause: .zero)
			} else {
				pacing.close(part, pause: pacing.pause)
			}
		}
	}

	public struct Dialog: Sendable {
		fileprivate let pacing: PromptPacing
		fileprivate let part: Int

		public func close() {
			pacing.close(part)
		}
	}

	private struct State {
		var openParts: Set<Int> = []
		var waiters: [Int: AsyncStream<Void>.Continuation] = [:]
		var pause = Duration.zero
		var earliestStart = ContinuousClock.now
		private var lastIdentifier = 0

		mutating func openPart() -> Int {
			let part = makeIdentifier()
			openParts.insert(part)
			return part
		}

		mutating func makeIdentifier() -> Int {
			lastIdentifier += 1
			return lastIdentifier
		}
	}

	private enum Turn {
		case now(Prompt)
		case later(ContinuousClock.Instant)
		case afterOpenPrompt(waiter: Int, AsyncStream<Void>)
	}

	private let pause: Duration
	private let state = Mutex(State())

	public convenience init() {
		self.init(pause: .seconds(1))
	}

	init(pause: Duration) {
		self.pause = pause
	}

	public func begin() async -> Prompt? {
		while !Task.isCancelled {
			switch nextTurn() {
			case let .now(prompt):
				return prompt
			case let .later(start):
				try? await Task.sleep(until: start)
			case let .afterOpenPrompt(waiter, end):
				for await _ in end {}
				state.withLock { $0.waiters[waiter] = nil }
			}
		}
		return nil
	}

	private func nextTurn() -> Turn {
		state.withLock { state in
			guard state.openParts.isEmpty else {
				let (end, waiting) = AsyncStream.makeStream(of: Void.self)
				let waiter = state.makeIdentifier()
				state.waiters[waiter] = waiting
				return .afterOpenPrompt(waiter: waiter, end)
			}
			guard state.earliestStart <= .now else { return .later(state.earliestStart) }
			return .now(Prompt(pacing: self, part: state.openPart()))
		}
	}

	private func close(_ part: Int, pause: Duration? = nil) {
		let released: [AsyncStream<Void>.Continuation] = state.withLock { state in
			guard state.openParts.remove(part) != nil else { return [] }
			state.pause = pause ?? state.pause
			guard state.openParts.isEmpty else { return [] }
			state.earliestStart = .now + state.pause
			return Array(state.waiters.values)
		}
		for waiter in released {
			waiter.finish()
		}
	}
}
