import Foundation

public enum ApprovalRequest: Sendable, Equatable {
	case register(site: String, account: String?, isReplacement: Bool)
	case signIn(site: String, accounts: [String?])
	case reportMissing(site: String?)
	case select

	public var dialogText: String {
		switch self {
		case let .register(site, account, false): String(localized: "create a passkey for “\(site)” with the account “\(Self.named(account))”")
		case let .register(site, account, true): String(localized: "replace the passkey for “\(site)”, account “\(Self.named(account))”. The old one stops working")
		case let .signIn(site, accounts): String(localized: "sign in to “\(site)” as “\(Self.listed(accounts))”")
		case let .reportMissing(site?): String(localized: "tell “\(site)” that the requested passkey isn't on this Mac")
		case .reportMissing(nil): String(localized: "tell the site that the requested passkey isn't on this Mac")
		case .select: String(localized: "use this security key")
		}
	}

	private static func listed(_ accounts: [String?]) -> String {
		let names = accounts.map(named)
		return names.count > 3 ? String(localized: "\(names.prefix(2).joined(separator: ", ")) and \(names.count - 2) more") : names.joined(separator: ", ")
	}

	private static func named(_ account: String?) -> String {
		account ?? String(localized: "unnamed account")
	}
}

public enum ApprovalResult<Verification: UserVerification>: Sendable {
	case approved(Verification)
	case denied
	case timedOut
}

public protocol Approval: Sendable {
	associatedtype Verification: UserVerification

	func approve(_ request: ApprovalRequest) async -> ApprovalResult<Verification>
}
