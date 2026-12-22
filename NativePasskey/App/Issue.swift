import Foundation

enum Issue: CaseIterable {
	case setUp
	case permission
	case virtualKey
	case touchID
	case background

	var stopsPasskeys: Bool {
		self == .permission || self == .virtualKey
	}

	var label: String {
		switch self {
		case .setUp: String(localized: "Set up Native Passkey")
		case .permission: String(localized: "Permission needed")
		case .virtualKey: String(localized: "Virtual key not active")
		case .touchID: String(localized: "Touch ID unavailable")
		case .background: String(localized: "Background activity off")
		}
	}

	var title: String {
		switch self {
		case .setUp: String(localized: "Set Up Native Passkey")
		case .permission: String(localized: "Allow \(Self.permissionPane)")
		case .virtualKey: String(localized: "The Virtual Key Isn't Active")
		case .touchID: String(localized: "Touch ID Is Unavailable")
		case .background: String(localized: "Native Passkey Doesn't Run in the Background")
		}
	}

	var explanation: String {
		switch self {
		case .setUp: String(localized: "Native Passkey adds a virtual security key to your Mac. For that, it:\n\n• starts when you log in and keeps running in the background\n• needs “\(Self.permissionPane)”, which macOS requires for every app that adds a virtual device, even one that can't type or click\n\nYou can change both at any time in System Settings.")
		case .permission: String(localized: "macOS requires this permission for every app that adds a virtual device, even one that can't type or click. Native Passkey uses it only to appear as a security key.\n\nTurn on Native Passkey in System Settings, under Privacy & Security, \(Self.permissionPane).")
		case .virtualKey: String(localized: "macOS couldn't create the virtual security key or keep it running, so passkeys don't work right now. Check that Native Passkey is still on in System Settings, under Privacy & Security, \(Self.permissionPane).")
		case .touchID: String(localized: "Passkeys ask for your login password instead. Touch ID needs a fingerprint and an open lid, and it locks after too many failed attempts until you enter your password.")
		case .background: String(localized: "Passkeys stop working when you quit Native Passkey or restart your Mac. Background activity is off for Native Passkey. You can change it in System Settings, under \(Self.backgroundSetting).")
		}
	}

	private static var permissionPane: String {
		if #available(macOS 27, *) {
			return String(localized: "Device Control and Data Access")
		}
		return String(localized: "Accessibility")
	}

	private static var backgroundSetting: String {
		if #available(macOS 27, *) {
			return String(localized: "General, Login Items & Extensions, Background App Activity")
		}
		return String(localized: "General, Login Items & Extensions")
	}

	var solution: String {
		switch self {
		case .setUp: String(localized: "Continue")
		case .permission, .background: String(localized: "Turn On…")
		case .virtualKey: String(localized: "Try Again")
		case .touchID: String(localized: "Open Touch ID Settings")
		}
	}
}
