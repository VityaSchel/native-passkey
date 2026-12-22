@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzDisplay(_ data: UnsafePointer<UInt8>, _ count: Int) -> CInt {
	let text = String(decoding: UnsafeBufferPointer(start: data, count: count), as: UTF8.self)

	let site = DisplayText.relyingParty(text).replacing("\u{200E}", with: "")
	precondition((1...DisplayText.maximumRelyingPartyLength).contains(site.unicodeScalars.count))
	precondition(!site.unicodeScalars.contains(where: isHidden))
	precondition(site.unicodeScalars.allSatisfy { !$0.isASCII || ("a"..."z").contains($0) || ("0"..."9").contains($0) || "-.?".unicodeScalars.contains($0) })

	let account = DisplayText.account(text)
	precondition(account.unicodeScalars.count <= DisplayText.maximumAccountLength)
	precondition(!account.unicodeScalars.contains(where: isHidden))
	precondition(!account.unicodeScalars.contains { $0 != "'" && ($0.properties.isQuotationMark || DisplayText.quoteLookalikes.contains($0)) })

	if let encoded = Punycode.encode(text), let decoded = Punycode.decode(encoded) {
		precondition(decoded.unicodeScalars.elementsEqual(text.unicodeScalars))
	}
	if let decoded = Punycode.decode(text), let encoded = Punycode.encode(decoded) {
		precondition(Punycode.decode(encoded).map { $0.unicodeScalars.elementsEqual(decoded.unicodeScalars) } ?? true)
	}
	precondition(text.truncated(toUTF8Count: 64).utf8.count <= 64)
	return 0
}

private func isHidden(_ scalar: Unicode.Scalar) -> Bool {
	switch scalar.properties.generalCategory {
	case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: true
	default: scalar.properties.isDefaultIgnorableCodePoint
	}
}
