import Foundation
import ServiceManagement

enum BackgroundActivity {
	static let isBackgroundLaunch = CommandLine.arguments.contains("--background")

	static var isAllowed: Bool {
		service.status == .enabled
	}

	static func register() throws {
		guard !isAllowed else { return }
		try service.register()
	}

	private static var service: SMAppService {
		.agent(plistName: "dev.hloth.nativepasskey.background.plist")
	}
}
