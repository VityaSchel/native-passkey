import Foundation
import IOKit.hidsystem

if CommandLine.arguments.contains("--request") {
	_ = IOHIDRequestAccess(kIOHIDRequestTypePostEvent)
}
exit(Int32(IOHIDCheckAccess(kIOHIDRequestTypePostEvent).rawValue))
