import Foundation

enum AppReplacement {
	private static let sources = [Bundle.main.bundleURL, Bundle.main.executableURL].compactMap(\.self).compactMap(makeSource)

	static func exitWhenDetected() {
		sources.forEach { $0.activate() }
	}

	private static func makeSource(_ url: URL) -> (any DispatchSourceFileSystemObject)? {
		let descriptor = open(url.path(percentEncoded: false), O_EVTONLY | O_CLOEXEC)
		guard descriptor >= 0 else { return nil }
		let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.delete, .rename], queue: .global())
		source.setEventHandler { exit(EXIT_SUCCESS) }
		return source
	}
}
