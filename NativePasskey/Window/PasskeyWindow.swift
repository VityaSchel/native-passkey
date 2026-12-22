import AppKit
import SwiftUI

@MainActor
final class PasskeyWindow: NSObject, NSWindowDelegate {
	private let model: AppModel
	private lazy var window = makeWindow()
	private var explanation: (issue: Issue, alert: NSAlert)?

	init(_ model: AppModel) {
		self.model = model
		super.init()
		model.issuesDidChange = { [weak self] issues in
			self?.closeExplanation(unlessIn: issues)
		}
	}

	func show() {
		NSApp.setActivationPolicy(.regular)
		NSApp.activate(ignoringOtherApps: true)
		window.makeKeyAndOrderFront(nil)
		window.orderFrontRegardless()
	}

	func close() {
		window.close()
	}

	func explain(_ issue: Issue) {
		guard explanation?.issue != issue else { return }
		closeExplanation(unlessIn: [issue])
		let alert = NSAlert()
		alert.messageText = issue.title
		alert.informativeText = issue.explanation
		alert.addButton(withTitle: issue.solution)
		alert.addButton(withTitle: String(localized: "Not Now")).keyEquivalent = "\u{1B}"
		alert.window.preventsApplicationTerminationWhenModal = false
		explanation = (issue, alert)
		Task {
			let response = await alert.beginSheetModal(for: window)
			if explanation?.alert === alert {
				explanation = nil
			}
			if response == .alertFirstButtonReturn {
				await model.resolve(issue)
				if issue == .virtualKey, model.issues.contains(issue) {
					explain(issue)
				}
			}
		}
	}

	private func confirmDeletion(of passkeys: [Passkey]) {
		guard !passkeys.isEmpty, window.attachedSheet == nil else { return }
		let alert = NSAlert()
		alert.alertStyle = .warning
		if passkeys.count == 1, let passkey = passkeys.first {
			alert.messageText = String(localized: "Delete the passkey for “\(passkey.site)”?")
			alert.informativeText = String(localized: "Account: \(passkey.account)\nCreated: \(passkey.created.formatted(.calendarDateAndTime))\n\nYou won't be able to sign in with it anymore. This can't be undone.")
		} else {
			let listed = passkeys.prefix(5).map { String(localized: "\($0.site), account “\($0.account)”") }
			let remaining = passkeys.count - listed.count
			let summary = (listed + (remaining > 0 ? [String(localized: "and \(remaining) more")] : [])).joined(separator: "\n")
			alert.messageText = String(localized: "Delete \(passkeys.count) passkeys?")
			alert.informativeText = String(localized: "\(summary)\n\nYou won't be able to sign in with them anymore. This can't be undone.")
		}
		let delete = alert.addButton(withTitle: String(localized: "Delete"))
		delete.hasDestructiveAction = true
		delete.keyEquivalent = ""
		alert.addButton(withTitle: String(localized: "Cancel"))
		Task {
			guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
			if await !model.delete(passkeys) {
				reportFailedDeletion(of: passkeys.count)
			}
		}
	}

	func windowDidBecomeMain(_ notification: Notification) {
		Task {
			await model.refresh()
			await model.loadPasskeys()
		}
	}

	func windowWillClose(_ notification: Notification) {
		if BackgroundActivity.isBackgroundLaunch {
			NSApp.setActivationPolicy(.accessory)
		}
	}

	private func closeExplanation(unlessIn issues: [Issue]) {
		guard let explanation, !issues.contains(explanation.issue) else { return }
		self.explanation = nil
		window.endSheet(explanation.alert.window, returnCode: .cancel)
	}

	private func reportFailedDeletion(of count: Int) {
		let alert = NSAlert()
		alert.messageText = count == 1 ? String(localized: "The Passkey Couldn't Be Deleted") : String(localized: "Some Passkeys Couldn't Be Deleted")
		alert.informativeText = String(localized: "The list shows what is still on this Mac. Try again.")
		alert.beginSheetModal(for: window)
	}

	private func makeWindow() -> NSWindow {
		let list = PasskeyListView(
			model: model,
			explain: { [weak self] in self?.explain($0) },
			delete: { [weak self] in self?.confirmDeletion(of: $0) }
		)
		let window = NSWindow(contentViewController: NSHostingController(rootView: list))
		window.title = String(localized: "Native Passkey")
		window.tabbingMode = .disallowed
		window.delegate = self
		window.setContentSize(NSSize(width: 600, height: 380))
		window.center()
		window.setFrameAutosaveName("Passkeys")
		return window
	}
}
