import CoreGraphics
import Foundation
import PasskeyCore

final class LiveSystem: AppSystem {
	private let store = SecureEnclaveStore()
	private let approval = SystemDialogApproval()

	var isSetUp: Bool {
		get { UserDefaults.standard.bool(forKey: "isSetUp") }
		set { UserDefaults.standard.set(newValue, forKey: "isSetUp") }
	}

	var isSessionOnConsole: Bool {
		(CGSessionCopyCurrentDictionary() as? [String: Any])?[kCGSessionOnConsoleKey as String] as? Bool ?? true
	}

	var permissionAtLaunch: DeviceControlPermission { .atLaunch() }
	var passkeyChanges: AsyncStream<Void> { store.changes }

	func permission() async -> DeviceControlPermission? {
		await .check()
	}

	func requestPermission() async -> DeviceControlPermission? {
		await .check(requesting: true)
	}

	func status() async -> SystemStatus {
		await .current()
	}

	func startKey(ended: @escaping @Sendable () -> Void) async throws -> @Sendable () async -> Void {
		try await VirtualKey(handler: Authenticator(store: store, approval: approval), ended: ended).stop
	}

	func credentials() async throws -> [Credential] {
		try await store.credentials()
	}

	func delete(_ credentials: [Credential]) async throws {
		try await store.delete(credentials)
	}

	func registerBackgroundActivity() throws {
		try BackgroundActivity.register()
	}

	func open(_ settings: SystemSettings) {
		settings.open()
	}
}
