import PasskeyCore

@MainActor
protocol AppSystem: AnyObject {
	var isSetUp: Bool { get set }
	var isSessionOnConsole: Bool { get }
	var permissionAtLaunch: DeviceControlPermission { get }
	var passkeyChanges: AsyncStream<Void> { get }

	func permission() async -> DeviceControlPermission?
	func requestPermission() async -> DeviceControlPermission?
	func status() async -> SystemStatus
	func startKey(ended: @escaping @Sendable () -> Void) async throws -> @Sendable () async -> Void
	func credentials() async throws -> [Credential]
	func delete(_ credentials: [Credential]) async throws
	func registerBackgroundActivity() throws
	func open(_ settings: SystemSettings)
}
