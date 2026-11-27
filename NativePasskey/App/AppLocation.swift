import AppKit

@MainActor
enum AppLocation {
	static var isTemporary: Bool {
		let bundle = Bundle.main.bundleURL
		let isReadOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
		return isReadOnly || bundle.pathComponents.contains("AppTranslocation")
	}

	static func askToMove() {
		let alert = NSAlert()
		alert.messageText = String(localized: "Move Native Passkey to the Applications Folder")
		alert.informativeText = String(localized: "macOS opened it from a temporary location, so it can't keep running in the background. Move it in Finder, then open it again.")
		alert.addButton(withTitle: String(localized: "Quit"))
		NSApplication.shared.setActivationPolicy(.regular)
		NSApplication.shared.activate(ignoringOtherApps: true)
		alert.runModal()
	}
}
