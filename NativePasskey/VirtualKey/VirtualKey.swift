import CoreHID
import Foundation
import IOKit
import os
import PasskeyCore
import Synchronization

final class VirtualKey: Sendable {
	enum StartError: Error {
		case deviceUnavailable
	}

	private static let reportDescriptor = Data([
		0x06, 0xD0, 0xF1,
		0x09, 0x01,
		0xA1, 0x01,
		0x09, 0x20, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x40, 0x81, 0x02,
		0x09, 0x21, 0x15, 0x00, 0x26, 0xFF, 0x00, 0x75, 0x08, 0x95, 0x40, 0x91, 0x02,
		0xC0,
	])

	private static let logger = Logger(subsystem: "dev.hloth.nativepasskey", category: "VirtualKey")

	private let device: HIDVirtualDevice
	private let server: CTAPHIDServer
	private let termination: TerminationObserver?

	init(handler: any CTAPHIDHandler, ended: @escaping @Sendable () -> Void) async throws {
		let properties = HIDVirtualDevice.Properties(descriptor: Self.reportDescriptor, vendorID: 0, productID: 0, product: "Security Key")
		guard let device = HIDVirtualDevice(properties: properties) else { throw StartError.deviceUnavailable }
		let deviceID = device.deviceReference.deviceID
		let server = CTAPHIDServer(handler: handler, connections: { Self.connections(of: deviceID) }) { report in
			do {
				try await device.dispatchInputReport(data: Data(report), timestamp: .now)
			} catch {
				Self.logger.error("Sending a report failed: \(error, privacy: .public)")
			}
		}
		await device.activate(delegate: Delegate(server: server))
		self.device = device
		self.server = server
		termination = TerminationObserver(deviceID: deviceID, ended: ended)
		if termination == nil {
			Self.logger.error("Watching the virtual security key for its end failed")
		}
		Self.logger.notice("Virtual security key active")
	}

	func stop() async {
		termination?.cancel()
		await server.stop()
		Self.logger.notice("Virtual security key stopped")
	}

	private static func connections(of deviceID: UInt64) -> Set<UInt64>? {
		let device = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(deviceID))
		guard device != IO_OBJECT_NULL else { return nil }
		defer { IOObjectRelease(device) }

		var iterator = io_iterator_t()
		guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
		defer { IOObjectRelease(iterator) }

		var identifiers: Set<UInt64> = []
		while case let child = IOIteratorNext(iterator), child != IO_OBJECT_NULL {
			defer { IOObjectRelease(child) }
			guard IOObjectConformsTo(child, "IOUserClient") != 0 else { continue }
			var identifier: UInt64 = 0
			guard IORegistryEntryGetRegistryEntryID(child, &identifier) == KERN_SUCCESS else { return nil }
			identifiers.insert(identifier)
		}
		return IOIteratorIsValid(iterator) != 0 ? identifiers : nil
	}

	private final class TerminationObserver: Sendable {
		private struct Registration: @unchecked Sendable {
			let port: IONotificationPortRef
			let notification: io_object_t
		}

		private static let serviceIsTerminated: UInt32 = 0xE000_0010

		private let queue = DispatchQueue(label: "dev.hloth.nativepasskey.termination")
		private let registration = Mutex<Registration?>(nil)
		private let ended: @Sendable () -> Void

		init?(deviceID: UInt64, ended: @escaping @Sendable () -> Void) {
			self.ended = ended
			let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(deviceID))
			guard service != IO_OBJECT_NULL else { return nil }
			defer { IOObjectRelease(service) }
			guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
			IONotificationPortSetDispatchQueue(port, queue)
			let context = Unmanaged.passRetained(self)
			var notification = io_object_t()
			let result = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, { context, _, message, _ in
				guard message == TerminationObserver.serviceIsTerminated, let context else { return }
				Unmanaged<TerminationObserver>.fromOpaque(context).takeUnretainedValue().terminated()
			}, context.toOpaque(), &notification)
			guard result == KERN_SUCCESS else {
				IONotificationPortDestroy(port)
				context.release()
				return nil
			}
			registration.withLock { $0 = Registration(port: port, notification: notification) }
		}

		func cancel() {
			_ = end()
		}

		private func terminated() {
			if end() {
				ended()
			}
		}

		private func end() -> Bool {
			guard let current = registration.withLock({ current in defer { current = nil }; return current }) else { return false }
			let context = Unmanaged.passUnretained(self)
			queue.async {
				IOObjectRelease(current.notification)
				IONotificationPortDestroy(current.port)
				context.release()
			}
			return true
		}
	}

	private struct Delegate: HIDVirtualDeviceDelegate {
		let server: CTAPHIDServer

		func hidVirtualDevice(_ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType, id: HIDReportID?, data: Data) async throws {
			guard type == .output else { return }
			await server.receive(Array(data))
		}

		func hidVirtualDevice(_ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType, id: HIDReportID?, maxSize: Int) async throws -> Data {
			Data()
		}
	}
}
