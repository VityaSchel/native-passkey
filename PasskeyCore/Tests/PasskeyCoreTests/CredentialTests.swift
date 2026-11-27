import Foundation
import Testing
@testable import PasskeyCore

struct CredentialTests {
	private static let record = #"{"created":785692800.25,"id":[1,255],"isDiscoverable":true,"relyingPartyHash":[2,3],"relyingPartyID":"example.com","userDisplayName":"Alice","userHandle":[4],"userName":"alice@example.com"}"#

	private static let credential = Credential(id: [1, 255], relyingPartyID: "example.com", relyingPartyHash: [2, 3], userHandle: [4], userName: "alice@example.com", userDisplayName: "Alice", isDiscoverable: true, created: Date(timeIntervalSinceReferenceDate: 785_692_800.25))

	@Test func readsRecordsOfReleasedVersions() throws {
		#expect(try JSONDecoder().decode(Credential.self, from: Data(Self.record.utf8)) == Self.credential)
	}

	@Test func writesRecordsThatReleasedVersionsRead() throws {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .sortedKeys
		#expect(String(decoding: try encoder.encode(Self.credential), as: UTF8.self) == Self.record)
	}
}
