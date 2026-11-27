import AppKit
import SwiftUI

struct SearchBar: View {
	@Binding var text: String
	let focusRequests: Int
	let close: () -> Void

	var body: some View {
		HStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			SearchField(text: $text, focusRequests: focusRequests, close: close)
				.frame(maxWidth: .infinity)
			Button("Close Search", systemImage: "xmark.circle.fill", action: close)
				.labelStyle(.iconOnly)
				.help("Close Search")
				.buttonStyle(.plain)
				.foregroundStyle(.secondary)
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 7)
		.modifier(CapsuleBackground())
		.padding(.horizontal, 12)
		.padding(.vertical, 6)
	}
}

private struct CapsuleBackground: ViewModifier {
	func body(content: Content) -> some View {
		if #available(macOS 26, *) {
			content.glassEffect(.regular, in: .capsule)
		} else {
			content.background(.regularMaterial, in: .capsule)
		}
	}
}

private struct SearchField: NSViewRepresentable {
	@Binding var text: String
	let focusRequests: Int
	let close: () -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}

	func makeNSView(context: Context) -> NSTextField {
		let field = NSTextField()
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.usesSingleLineMode = true
		field.cell?.isScrollable = true
		field.placeholderString = String(localized: "Search")
		field.setAccessibilitySubrole(.searchField)
		field.setAccessibilityLabel(String(localized: "Search"))
		field.delegate = context.coordinator
		return field
	}

	func updateNSView(_ field: NSTextField, context: Context) {
		context.coordinator.parent = self
		guard context.coordinator.handledFocusRequests != focusRequests else { return }
		context.coordinator.handledFocusRequests = focusRequests
		Task { field.window?.makeFirstResponder(field) }
	}

	@MainActor
	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: SearchField
		var handledFocusRequests = 0

		init(_ parent: SearchField) {
			self.parent = parent
		}

		func controlTextDidChange(_ notification: Notification) {
			guard let field = notification.object as? NSTextField else { return }
			parent.text = field.stringValue
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
			guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
			parent.close()
			return true
		}
	}
}
