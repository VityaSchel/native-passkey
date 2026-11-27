import AppKit

@MainActor
enum AboutPanel {
	static let repository = URL(string: "https://git.hloth.dev/hloth/native-passkey")!
	private static let links = [
		(String(localized: "Source Code"), repository),
		(String(localized: "MIT License"), repository.appending(path: "src/branch/main/LICENSE")),
	]

	static func show() {
		NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
	}

	private static var credits: NSAttributedString {
		let paragraph = NSMutableParagraphStyle()
		paragraph.alignment = .center
		let text = NSMutableAttributedString(string: links.map(\.0).joined(separator: "  ·  "), attributes: [
			.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
			.foregroundColor: NSColor.secondaryLabelColor,
			.paragraphStyle: paragraph,
		])
		for (title, url) in links {
			text.addAttribute(.link, value: url, range: (text.string as NSString).range(of: title))
		}
		return text
	}
}
