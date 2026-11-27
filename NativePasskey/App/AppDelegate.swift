import AppKit
import LocalAuthentication
import notify

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	private let model = AppModel(system: LiveSystem())
	private lazy var window = PasskeyWindow(model)
	private let replacesInstance: Bool

	static func main() {
		guard BackgroundActivity.isBackgroundLaunch || !AppLocation.isTemporary else { return AppLocation.askToMove() }
		let isOnlyInstance = InstanceLock.acquire()
		if BackgroundActivity.isBackgroundLaunch {
			AppReplacement.exitWhenDetected()
			if !isOnlyInstance {
				InstanceLock.wait()
			}
		} else if !isOnlyInstance {
			return activateRunningInstance()
		}
		let delegate = AppDelegate(replacesInstance: !isOnlyInstance)
		NSApplication.shared.delegate = delegate
		NSApplication.shared.run()
	}

	private init(replacesInstance: Bool) {
		self.replacesInstance = replacesInstance
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		MainMenu.install()
		observeSystemChanges()
		model.problemDidAppear = { [window] issue in
			window.show()
			window.explain(issue)
		}
		Task {
			await model.start(presentingExistingProblems: !replacesInstance)
			guard !BackgroundActivity.isBackgroundLaunch else { return }
			window.show()
			if !model.isSetUp {
				window.explain(.setUp)
			}
		}
	}

	func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
		guard BackgroundActivity.isBackgroundLaunch, isQuitRequestedByUser, BackgroundActivity.isAllowed else { return .terminateNow }
		window.close()
		application.windows.filter(\.isVisible).forEach { $0.close() }
		return .terminateCancel
	}

	func applicationShouldTerminateAfterLastWindowClosed(_ application: NSApplication) -> Bool {
		!BackgroundActivity.isBackgroundLaunch && BackgroundActivity.isAllowed
	}

	func applicationShouldHandleReopen(_ application: NSApplication, hasVisibleWindows: Bool) -> Bool {
		window.show()
		return false
	}

	func applicationDidBecomeActive(_ notification: Notification) {
		window.show()
	}

	@objc func showAbout() {
		AboutPanel.show()
	}

	@objc func showHelp() {
		NSWorkspace.shared.open(AboutPanel.repository)
	}

	@objc func find() {
		window.show()
		model.beginSearch()
	}

	@objc private func sessionDidResignActive() {
		Task { await model.sessionDidResignActive() }
	}

	@objc private func sessionDidBecomeActive() {
		Task { await model.sessionDidBecomeActive() }
	}

	private func observeSystemChanges() {
		var token: Int32 = 0
		notify_register_dispatch(DeviceControlPermission.didChangeNotification, &token, .main) { [model] _ in
			Task { await model.refresh() }
		}
		LAEnvironment.currentUser.addObserver(self)
		let workspace = NSWorkspace.shared.notificationCenter
		workspace.addObserver(self, selector: #selector(sessionDidResignActive), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
		workspace.addObserver(self, selector: #selector(sessionDidBecomeActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
	}

	private var isQuitRequestedByUser: Bool {
		guard let event = NSAppleEventManager.shared().currentAppleEvent else { return true }
		guard let sender = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value else { return false }
		return NSRunningApplication(processIdentifier: sender)?.bundleIdentifier == "com.apple.dock"
	}

	private static func activateRunningInstance() {
		let instances = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
		guard let running = instances.first(where: { $0 != .current }) else { return }
		NSApplication.shared.yieldActivation(to: running)
		running.activate(from: .current)
	}
}

extension AppDelegate: LAEnvironment.Observer {
	nonisolated func environment(_ environment: LAEnvironment, stateDidChangeFromOldState oldState: LAEnvironment.State) {
		Task { @MainActor in await self.model.refresh() }
	}
}
