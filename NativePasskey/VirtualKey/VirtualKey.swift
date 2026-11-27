import CoreHID
import Foundation
import IOKit
import os
import PasskeyCore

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

	init(handler: any CTAPHIDHandler) async throws {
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
		Self.logger.notice("Virtual security key active")
	}

	func stop() async {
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
