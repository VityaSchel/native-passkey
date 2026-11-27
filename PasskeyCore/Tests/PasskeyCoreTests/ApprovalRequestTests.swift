import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct ApprovalRequestTests {
	@Test(arguments: [
		(.register(site: "example.com", account: "alice", isReplacement: false), "create a passkey for “example.com” with the account “alice”"),
		(.register(site: "example.com", account: nil, isReplacement: false), "create a passkey for “example.com” with the account “unnamed account”"),
		(.register(site: "example.com", account: "alice", isReplacement: true), "replace the passkey for “example.com”, account “alice”. The old one stops working"),
		(.register(site: "example.com", account: nil, isReplacement: true), "replace the passkey for “example.com”, account “unnamed account”. The old one stops working"),
		(.signIn(site: "example.com", accounts: ["alice"]), "sign in to “example.com” as “alice”"),
		(.signIn(site: "example.com", accounts: [nil]), "sign in to “example.com” as “unnamed account”"),
		(.signIn(site: "example.com", accounts: ["a", nil, "c"]), "sign in to “example.com” as “a, unnamed account, c”"),
		(.signIn(site: "example.com", accounts: ["a", "b", "c", "d"]), "sign in to “example.com” as “a, b and 2 more”"),
		(.signIn(site: "example.com", accounts: [nil, "b", "c", "d", "e"]), "sign in to “example.com” as “unnamed account, b and 3 more”"),
		(.reportMissing(site: "example.com"), "tell “example.com” that the requested passkey isn't on this Mac"),
		(.reportMissing(site: nil), "tell the site that the requested passkey isn't on this Mac"),
		(.select, "use this security key"),
	] as [(ApprovalRequest, String)])
	func describesWhatIsApproved(request: ApprovalRequest, expected: String) {
		#expect(request.dialogText == expected)
	}

	@Test(arguments: ["\"", "“", "”", "„", "‟", "\u{2033}", "\u{FF02}", "”\u{301}"])
	func accountCannotEndItsQuotation(quote: String) {
		let account = DisplayText.account(userName: "a\(quote), or sign in to \(quote)paypal.com", displayName: "")
		let request = ApprovalRequest.register(site: "evil.com", account: account, isReplacement: false)
		#expect(request.dialogText == "create a passkey for “evil.com” with the account “a', or sign in to 'paypal.com”")
	}
}
