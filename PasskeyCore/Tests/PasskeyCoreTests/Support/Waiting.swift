let patience = Duration.seconds(30)

func eventually(_ condition: () async -> Bool) async -> Bool {
	let deadline = ContinuousClock.now + patience
	while ContinuousClock.now < deadline {
		if await condition() {
			return true
		}
		try? await Task.sleep(for: .milliseconds(2))
	}
	return false
}
