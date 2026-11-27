import Foundation
import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct CorpusTests {
	static func corpus(_ directory: String) -> [URL] {
		guard let root = Bundle.module.url(forResource: "Corpus", withExtension: nil) else { return [] }
		let files = (try? FileManager.default.contentsOfDirectory(at: root.appending(path: directory), includingPropertiesForKeys: nil)) ?? []
		return files.sorted { $0.lastPathComponent < $1.lastPathComponent }
	}

	@Test func corpusIsPresent() {
		#expect(Self.corpus("cbor").count >= 20)
		#expect(Self.corpus("ctaphid").count >= 20)
		#expect(Self.corpus("ctap").count >= 20)
		#expect(Self.corpus("display").count >= 20)
	}

	@Test(arguments: corpus("cbor"))
	func malformedCBORIsRejectedWithoutCrashing(file: URL) async throws {
		let bytes = try [UInt8](Data(contentsOf: file))
		let approval = MockApproval()
		let authenticator = makeAuthenticator(approval)
		for command: UInt8 in [0x01, 0x02, 0x08] {
			let response = await authenticator.handle([command] + bytes, keepalive: KeepaliveSignal())
			#expect(response.count == 1)
			#expect(response.first != StatusCode.success.rawValue)
		}
		#expect(approval.requests.isEmpty)
	}

	@Test(arguments: corpus("ctaphid"))
	func framesNeverCrash(file: URL) async throws {
		let bytes = try [UInt8](Data(contentsOf: file))
		let approval = MockApproval(.deny)
		let device = TestDevice(handler: makeAuthenticator(approval), timing: .init(messageTimeout: .milliseconds(20)))
		for start in stride(from: 0, to: bytes.count, by: CTAPHID.reportSize) {
			await device.send(Array(bytes[start..<min(start + CTAPHID.reportSize, bytes.count)]))
		}
		let channel = try #require(await device.allocateChannel(nonce: [7, 7, 7, 7, 7, 7, 7, 7]))
		#expect(await eventually { await device.cbor(on: channel, [0x04])?.first == StatusCode.success.rawValue })
	}

	@Test(arguments: [
		("make-credential", [.success]),
		("punycode", [.success, .success, .success, .noCredentials]),
		("register-sign-next", [.success, .success, .success, .success, .success, .success, .notAllowed]),
		("replace", [.success, .success, .success, .success]),
	] as [(String, [StatusCode])])
	func requestsReachTheirCommands(seed: String, expected: [StatusCode]) async throws {
		let file = try #require(Self.corpus("ctap").first { $0.deletingPathExtension().lastPathComponent == seed })
		var input = try [UInt8](Data(contentsOf: file))[...]
		let authenticator = makeAuthenticator()
		var statuses: [UInt8] = []
		while input.count >= 3 {
			let header = Array(input.prefix(3))
			let request = Array(input.dropFirst(3).prefix(Int(header[1]) << 8 | Int(header[2])))
			statuses.append(try await authenticator.send(request).status)
			input = input.dropFirst(3 + request.count)
		}
		#expect(statuses == expected.map(\.rawValue))
	}
}
