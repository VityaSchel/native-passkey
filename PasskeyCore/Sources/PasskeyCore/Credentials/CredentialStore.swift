import Foundation

public struct Credential: Sendable, Equatable, Codable {
	public let id: [UInt8]
	public let relyingPartyID: String
	let relyingPartyHash: [UInt8]
	let userHandle: [UInt8]
	let userName: String
	let userDisplayName: String
	let isDiscoverable: Bool
	public let created: Date

	public var accountName: String? {
		DisplayText.account(userName: userName, displayName: userDisplayName)
	}
}

public protocol UserVerification: Sendable {
	func invalidate()
}

public protocol CredentialStore: Sendable {
	associatedtype Verification: UserVerification

	func credentials() async throws -> [Credential]
	func create(_ credential: Credential) async throws -> [UInt8]
	func signature(for message: [UInt8], credential: Credential, verification: Verification) async throws -> [UInt8]
	func delete(_ credentials: [Credential]) async throws
}
