import AppKit
import ServiceManagement

@MainActor
enum SystemSettings {
	case deviceControl
	case touchID
	case background

	func open() {
		switch self {
		case .deviceControl: open("com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
		case .touchID: open("com.apple.Touch-ID-Settings.extension")
		case .background: SMAppService.openSystemSettingsLoginItems()
		}
	}

	private func open(_ pane: String) {
		guard let url = URL(string: "x-apple.systempreferences:\(pane)") else { return }
		NSWorkspace.shared.open(url)
	}
}
