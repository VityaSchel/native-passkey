import Dispatch

func runBlocking(_ operation: @escaping @Sendable () async -> Void) {
	let done = DispatchSemaphore(value: 0)
	Task {
		await operation()
		done.signal()
	}
	done.wait()
}
