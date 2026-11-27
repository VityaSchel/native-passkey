import Foundation

enum InstanceLock {
	static func acquire() -> Bool {
		lock(O_NONBLOCK) != EWOULDBLOCK
	}

	static func wait() {
		_ = lock(0)
	}

	private static func lock(_ flags: Int32) -> Int32 {
		let folder = URL.applicationSupportDirectory
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let path = folder.path(percentEncoded: false)
		var error: Int32
		repeat {
			error = open(path, O_RDONLY | O_EXLOCK | O_CLOEXEC | flags) < 0 ? errno : 0
		} while error == EINTR
		return error
	}
}
