import AppKit

@MainActor
enum MainMenu {
	static func install() {
		let menu = NSMenu()
		for submenu in [application(), edit(), window(), help()] {
			let item = NSMenuItem()
			item.submenu = submenu
			menu.addItem(item)
		}
		NSApp.mainMenu = menu
	}

	private static func application() -> NSMenu {
		let menu = NSMenu()
		menu.addItem(withTitle: String(localized: "About Native Passkey"), action: #selector(AppDelegate.showAbout), keyEquivalent: "")
		menu.addItem(.separator())
		let services = NSMenu(title: String(localized: "Services"))
		menu.addItem(withTitle: services.title, action: nil, keyEquivalent: "").submenu = services
		NSApp.servicesMenu = services
		menu.addItem(.separator())
		menu.addItem(withTitle: String(localized: "Hide Native Passkey"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
		menu.addItem(withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
		menu.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
		menu.addItem(.separator())
		menu.addItem(withTitle: String(localized: "Quit Native Passkey"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
		return menu
	}

	private static func edit() -> NSMenu {
		let menu = NSMenu(title: String(localized: "Edit"))
		menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
		menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
		menu.addItem(.separator())
		menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
		menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
		menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
		menu.addItem(withTitle: String(localized: "Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: "\u{8}").keyEquivalentModifierMask = []
		menu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
		menu.addItem(.separator())
		menu.addItem(withTitle: String(localized: "Find"), action: #selector(AppDelegate.find), keyEquivalent: "f")
		return menu
	}

	private static func window() -> NSMenu {
		let menu = NSMenu(title: String(localized: "Window"))
		menu.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
		menu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
		menu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
		menu.addItem(.separator())
		menu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
		NSApp.windowsMenu = menu
		return menu
	}

	private static func help() -> NSMenu {
		let menu = NSMenu(title: String(localized: "Help"))
		menu.addItem(withTitle: String(localized: "Native Passkey Help"), action: #selector(AppDelegate.showHelp), keyEquivalent: "?")
		NSApp.helpMenu = menu
		return menu
	}
}
