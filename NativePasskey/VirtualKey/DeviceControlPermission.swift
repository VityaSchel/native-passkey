import Foundation
import IOKit.hidsystem
import LightweightCodeRequirements

enum DeviceControlPermission {
	case granted
	case denied
	case notAsked

	static let didChangeNotification = "com.apple.tcc.access.changed"

	init(_ access: IOHIDAccessType) {
		self = switch access {
		case kIOHIDAccessTypeGranted: .granted
		case kIOHIDAccessTypeDenied: .denied
		default: .notAsked
		}
	}

	static func atLaunch() -> Self {
		Self(IOHIDCheckAccess(kIOHIDRequestTypePostEvent))
	}

	@concurrent static func check(requesting: Bool = false) async -> Self? {
		let helper = Process()
		helper.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/PermissionCheck")
		helper.arguments = requesting ? ["--request"] : []
		guard let requirement = try? LaunchCodeRequirement.allOf(requirement: {
			SigningIdentifier("dev.hloth.nativepasskey.permission-check")
			TeamIdentifier("L3W5ZXTBAF")
		}) else { return nil }
		helper.launchRequirement = requirement
		let status: Int32? = await withCheckedContinuation { continuation in
			helper.terminationHandler = { process in
				continuation.resume(returning: process.terminationReason == .exit ? process.terminationStatus : nil)
			}
			do {
				try helper.run()
			} catch {
				helper.terminationHandler = nil
				continuation.resume(returning: nil)
			}
		}
		return status.flatMap(UInt32.init(exactly:)).map { Self(IOHIDAccessType($0)) }
	}
}
