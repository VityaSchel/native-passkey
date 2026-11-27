import LocalAuthentication

struct SystemStatus {
	let isTouchIDUnusable: Bool
	let isBackgroundAllowed: Bool

	@concurrent static func current() async -> Self {
		Self(isTouchIDUnusable: isTouchIDUnusable(LAEnvironment.currentUser.state), isBackgroundAllowed: BackgroundActivity.isAllowed)
	}

	private static func isTouchIDUnusable(_ state: LAEnvironment.State) -> Bool {
		guard let biometry = state.biometry else { return false }
		return !biometry.isUsable && !state.companions.contains { $0.isUsable }
	}
}
