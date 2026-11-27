import SwiftUI

struct PasskeyListView: View {
	let model: AppModel
	let explain: (Issue) -> Void
	let delete: ([Passkey]) -> Void
	@State private var selection: Set<Passkey.ID> = []
	@State private var sortOrder = [KeyPathComparator(\Passkey.created, order: .reverse)]
	@State private var columns = TableColumnCustomization<Passkey>()
	@State private var search = ""
	@FocusState private var isTableFocused: Bool

	var body: some View {
		let shown = shown
		VStack(spacing: 0) {
			if model.isSearching {
				SearchBar(text: $search, focusRequests: model.searchRequests, close: endSearch)
			}
			table(shown)
				.overlay { placeholder(isEmpty: shown.isEmpty) }
		}
		.safeAreaInset(edge: .bottom, spacing: 0) {
			if !model.issues.isEmpty {
				IssueBar(issues: model.issues, explain: explain)
			}
		}
		.frame(minWidth: 460, minHeight: 260)
	}

	private func table(_ shown: [Passkey]) -> some View {
		Table(shown, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
			TableColumn("Site", value: \.site, comparator: .localizedStandard) { Text(verbatim: $0.site).truncationMode(.head) }
				.customizationID("site")
				.disabledCustomizationBehavior(.all)
			TableColumn("Account", value: \.account, comparator: .localizedStandard) { Text(verbatim: $0.account).foregroundStyle(.secondary) }
				.customizationID("account")
				.disabledCustomizationBehavior(.all)
			TableColumn("Created", sortUsing: KeyPathComparator(\.created, order: .reverse)) { Text($0.created, format: .calendarDate).foregroundStyle(.secondary).monospacedDigit() }
				.width(96)
				.customizationID("created")
				.disabledCustomizationBehavior(.all)
		}
		.alternatingRowBackgrounds(shown.isEmpty ? .disabled : .enabled)
		.focused($isTableFocused)
		.contextMenu(forSelectionType: Passkey.ID.self) { identifiers in
			if !identifiers.isEmpty {
				Button("Delete…", role: .destructive) { delete(shown.filter { identifiers.contains($0.id) }) }
			}
		}
		.onDeleteCommand(perform: selection.isEmpty ? nil : { delete(shown.filter { selection.contains($0.id) }) })
		.onChange(of: shown.map(\.id)) { selection.formIntersection(shown.map(\.id)) }
		.background(SelectionShapes(sortOrder: sortOrder))
	}

	@ViewBuilder private func placeholder(isEmpty: Bool) -> some View {
		switch model.passkeys {
		case .loading:
			EmptyView()
		case .failed:
			ContentUnavailableView {
				Label("Passkeys Couldn't Be Loaded", systemImage: "exclamationmark.triangle")
			} description: {
				Text("They're still stored on this Mac.")
			} actions: {
				Button("Try Again") { Task { await model.loadPasskeys() } }
			}
		case let .loaded(passkeys) where passkeys.isEmpty:
			ContentUnavailableView("No Passkeys", systemImage: "person.badge.key", description: Text("Passkeys you create appear here."))
		case .loaded where isEmpty:
			ContentUnavailableView.search(text: search)
		case .loaded:
			EmptyView()
		}
	}

	private var shown: [Passkey] {
		guard case let .loaded(passkeys) = model.passkeys else { return [] }
		let query = search.trimmingCharacters(in: .whitespaces)
		let matching = query.isEmpty ? passkeys : passkeys.filter { $0.site.localizedStandardContains(query) || $0.account.localizedStandardContains(query) }
		return matching.sorted(using: sortOrder)
	}

	private func endSearch() {
		search = ""
		model.endSearch()
		isTableFocused = true
	}
}

private struct IssueBar: View {
	let issues: [Issue]
	let explain: (Issue) -> Void

	var body: some View {
		ViewThatFits(in: .horizontal) {
			row
			row.labelStyle(.iconOnly)
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 5)
		.background(.bar)
		.overlay(alignment: .top) { Divider() }
	}

	private var row: some View {
		HStack(spacing: 8) {
			ForEach(issues, id: \.self) { issue in
				Button { explain(issue) } label: {
					Label {
						Text(verbatim: issue.label)
					} icon: {
						Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
					}
				}
				.buttonStyle(.accessoryBar)
				.help(issue.title)
			}
			Spacer()
		}
	}
}

extension FormatStyle where Self == Date.ISO8601FormatStyle {
	static var calendarDate: Self { Date.ISO8601FormatStyle(timeZone: .autoupdatingCurrent).year().month().day() }
	static var calendarDateAndTime: Self { Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .autoupdatingCurrent).year().month().day().time(includingFractionalSeconds: false) }
}
