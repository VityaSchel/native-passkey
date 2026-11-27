import Foundation
import LocalAuthentication
import os
import PasskeyCore
import Security

struct AuthenticationContext: UserVerification, @unchecked Sendable {
	let context: LAContext

	func invalidate() {
		context.invalidate()
	}
}

actor SecureEnclaveStore: CredentialStore {
	enum StoreError: Error {
		case publicKey
		case record
		case keychain(OSStatus)
	}

	private static let recordService = "dev.hloth.nativepasskey.credential"

	nonisolated let changes: AsyncStream<Void>
	private let changed: AsyncStream<Void>.Continuation
	private let logger = Logger(subsystem: "dev.hloth.nativepasskey", category: "Store")

	init() {
		(changes, changed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
	}

	func credentials() throws -> [Credential] {
		let tags = try keyTags()
		return try records().filter { tags.contains(Data($0.id)) }
	}

	func create(_ credential: Credential) throws -> [UInt8] {
		let record = try JSONEncoder().encode(credential)
		guard try JSONDecoder().decode(Credential.self, from: record) == credential else { throw StoreError.record }

		do {
			let publicKey = try createKey(tag: Data(credential.id))
			try addRecord(record, for: credential)
			changed.yield()
			logger.notice("Created credential")
			return publicKey
		} catch {
			do {
				try Self.deleteItem(Self.keyQuery(tag: Data(credential.id)))
			} catch let cleanup {
				logger.error("Removing the key of a failed registration failed: \(cleanup, privacy: .public)")
			}
			throw error
		}
	}

	func signature(for message: [UInt8], credential: Credential, verification: AuthenticationContext) throws -> [UInt8] {
		var query = Self.keyQuery(tag: Data(credential.id))
		query[kSecUseAuthenticationContext] = verification.context
		query[kSecReturnRef] = true
		var item: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &item)
		guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else { throw StoreError.keychain(status) }
		var error: Unmanaged<CFError>?
		guard let signature = SecKeyCreateSignature(item as! SecKey, .ecdsaSignatureMessageX962SHA256, Data(message) as CFData, &error) as Data? else {
			throw Self.failure(error)
		}
		return Array(signature)
	}

	func delete(_ credentials: [Credential]) throws {
		defer { changed.yield() }
		var failure: (any Error)?
		for credential in credentials {
			do {
				try deleteItems(of: credential)
			} catch {
				logger.error("Deleting a credential failed: \(error, privacy: .public)")
				failure = error
			}
		}
		if let failure {
			throw failure
		}
	}

	private func deleteItems(of credential: Credential) throws {
		try Self.deleteItem(Self.keyQuery(tag: Data(credential.id)))
		do {
			try Self.deleteItem(Self.recordQuery(credential))
		} catch {
			logger.error("Deleting the record of a deleted key failed: \(error, privacy: .public)")
		}
		logger.notice("Deleted credential")
	}

	private func createKey(tag: Data) throws -> [UInt8] {
		var error: Unmanaged<CFError>?
		guard let accessControl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryAny, .or, .companion, .devicePasscode], &error) else {
			throw Self.failure(error)
		}
		let attributes: [CFString: Any] = [
			kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
			kSecAttrKeySizeInBits: 256,
			kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
			kSecUseDataProtectionKeychain: true,
			kSecPrivateKeyAttrs: [
				kSecAttrIsPermanent: true,
				kSecAttrApplicationTag: tag,
				kSecAttrAccessControl: accessControl,
			] as [CFString: Any],
		]
		guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
			throw Self.failure(error)
		}
		guard let publicKey = SecKeyCopyPublicKey(key), let x963 = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
			throw StoreError.publicKey
		}
		return Array(x963)
	}

	private func addRecord(_ record: Data, for credential: Credential) throws {
		var attributes = Self.recordQuery(credential)
		attributes[kSecValueData] = record
		attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
		let status = SecItemAdd(attributes as CFDictionary, nil)
		guard status == errSecSuccess else { throw StoreError.keychain(status) }
	}

	private func records() throws -> [Credential] {
		var query = Self.recordQuery()
		query[kSecReturnData] = true
		let found: [Data] = try Self.allItems(query)
		let decoder = JSONDecoder()
		let decoded = found.compactMap { try? decoder.decode(Credential.self, from: $0) }
		if decoded.count < found.count {
			logger.error("\(found.count - decoded.count) credential records could not be decoded")
		}
		return decoded
	}

	private func keyTags() throws -> Set<Data> {
		let context = LAContext()
		context.interactionNotAllowed = true
		var query = Self.keyQuery()
		query[kSecUseAuthenticationContext] = context
		query[kSecReturnAttributes] = true
		let found: [[CFString: Any]] = try Self.allItems(query)
		return Set(found.compactMap { $0[kSecAttrApplicationTag] as? Data })
	}

	private static func allItems<Item>(_ query: [CFString: Any]) throws -> [Item] {
		var query = query
		query[kSecMatchLimit] = kSecMatchLimitAll
		var result: CFTypeRef?
		switch SecItemCopyMatching(query as CFDictionary, &result) {
		case errSecSuccess: return result as? [Item] ?? []
		case errSecItemNotFound: return []
		case let status: throw StoreError.keychain(status)
		}
	}

	private static func deleteItem(_ query: [CFString: Any]) throws {
		let status = SecItemDelete(query as CFDictionary)
		guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain(status) }
	}

	private static func keyQuery(tag: Data? = nil) -> [CFString: Any] {
		var query: [CFString: Any] = [
			kSecClass: kSecClassKey,
			kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
			kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
			kSecUseDataProtectionKeychain: true,
		]
		query[kSecAttrApplicationTag] = tag
		return query
	}

	private static func recordQuery(_ credential: Credential? = nil) -> [CFString: Any] {
		var query: [CFString: Any] = [
			kSecClass: kSecClassGenericPassword,
			kSecAttrService: recordService,
			kSecUseDataProtectionKeychain: true,
		]
		query[kSecAttrAccount] = credential.map { Data($0.id).base64EncodedString() }
		return query
	}

	private static func failure(_ error: Unmanaged<CFError>?) -> any Error {
		error?.takeRetainedValue() ?? StoreError.keychain(errSecInternalError)
	}
}
