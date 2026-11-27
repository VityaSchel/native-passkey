import AppKit
import SwiftUI

struct SelectionShapes<SortOrder: Equatable>: NSViewRepresentable {
	let sortOrder: SortOrder

	func makeNSView(context: Context) -> NSView {
		NSView()
	}

	func updateNSView(_ view: NSView, context: Context) {
		Task {
			view.window?.contentView?.firstTableView?.updateSelectionShapes()
		}
	}
}

private extension NSView {
	var firstTableView: NSTableView? {
		(self as? NSTableView) ?? subviews.lazy.compactMap(\.firstTableView).first
	}
}

private extension NSTableView {
	func updateSelectionShapes() {
		enumerateAvailableRowViews { row, index in
			row.isPreviousRowSelected = index > 0 && isRowSelected(index - 1)
			row.isNextRowSelected = index + 1 < numberOfRows && isRowSelected(index + 1)
			row.needsDisplay = true
		}
	}
}
