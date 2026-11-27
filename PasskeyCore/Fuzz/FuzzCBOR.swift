@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzCBOR(_ data: UnsafePointer<UInt8>, _ count: Int) -> CInt {
	let bytes = Array(UnsafeBufferPointer(start: data, count: count))
	guard let value = try? CBOR(decoding: bytes) else { return 0 }
	let reencoded = value.encoded
	guard let again = try? CBOR(decoding: reencoded), again == value, again.encoded == reencoded else {
		fatalError("CBOR round trip mismatch")
	}
	return 0
}
