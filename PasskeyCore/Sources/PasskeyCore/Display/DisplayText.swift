import Foundation

public enum DisplayText {
	static let maximumAccountLength = 48
	static let maximumRelyingPartyLength = 64
	private static let maximumStackedMarks = 3
	private static let blankSymbols: Set<Unicode.Scalar> = ["\u{2800}", "\u{FFFC}"]
	static let quoteLookalikes: Set<Unicode.Scalar> = ["\u{2BA}", "\u{2DD}", "\u{2EE}", "\u{2F6}", "\u{5F4}", "\u{1CD3}", "\u{2033}", "\u{2034}", "\u{2036}", "\u{2037}", "\u{2057}", "\u{275D}", "\u{275E}", "\u{3003}", "\u{1F676}", "\u{1F677}", "\u{1F678}"]

	static func account(userName: String, displayName: String) -> String? {
		[userName, displayName].map(account).first { !$0.isEmpty }
	}

	static func account(_ value: String) -> String {
		var unquoted = String.UnicodeScalarView()
		for scalar in plain(value).unicodeScalars {
			guard scalar.properties.isQuotationMark || quoteLookalikes.contains(scalar) else {
				unquoted.append(scalar)
				continue
			}
			if unquoted.last != "'" {
				unquoted.append("'")
			}
		}
		return truncatingTail(String(unquoted), limit: maximumAccountLength)
	}

	public static func relyingParty(_ value: String) -> String {
		guard plain(value).lowercased() == value else { return shown(escaped(value)) }
		let labels = value.split(separator: ".", omittingEmptySubsequences: false)
		let decoded = labels.map { $0.hasPrefix("xn--") ? internationalized($0.dropFirst(4)) : String($0) }
		let topLevel = decoded.last ?? nil
		let domain: String = if decoded.allSatisfy({ $0.map { isSafe($0, topLevel: topLevel) } ?? false }) {
			decoded.compactMap(\.self).joined(separator: ".")
		} else {
			escaped(labels.map { label in label.isASCII ? String(label) : Punycode.encode(label).map { "xn--" + $0 } ?? "?" }.joined(separator: "."))
		}
		return shown(domain)
	}

	private static func shown(_ domain: String) -> String {
		let truncated = truncatingHead(domain.isEmpty ? "?" : domain, limit: maximumRelyingPartyLength)
		return truncated.unicodeScalars.contains(where: isRightToLeft) ? leftToRightLabels(truncated) : truncated
	}

	private static func escaped(_ text: some StringProtocol) -> String {
		String(String.UnicodeScalarView(text.unicodeScalars.map { isASCIILabelScalar($0) || $0 == "." ? $0 : "?" }))
	}

	private static func isASCIILabelScalar(_ scalar: Unicode.Scalar) -> Bool {
		("a"..."z").contains(scalar) || isDigit(scalar) || scalar == "-"
	}

	private static func plain(_ value: String) -> String {
		var result = String.UnicodeScalarView()
		var hasPendingSpace = false
		var marksOnLetter: Int?
		for scalar in value.unicodeScalars {
			if scalar.properties.isWhitespace {
				hasPendingSpace = !result.isEmpty
				marksOnLetter = nil
				continue
			}
			guard isVisible(scalar) else { continue }
			switch scalar.properties.generalCategory {
			case .nonspacingMark, .enclosingMark:
				guard let marks = marksOnLetter, marks < maximumStackedMarks else { continue }
				marksOnLetter = marks + 1
			case .spacingMark:
				guard marksOnLetter != nil else { continue }
			default:
				marksOnLetter = scalar.properties.isAlphabetic ? 0 : nil
			}
			if hasPendingSpace {
				result.append(" ")
				hasPendingSpace = false
			}
			result.append(scalar)
		}
		return String(result)
	}

	private static func internationalized(_ punycode: Substring) -> String? {
		guard let label = Punycode.decode(punycode), !label.isASCII, Punycode.encode(label) == String(punycode) else { return nil }
		return label
	}

	private static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.properties.generalCategory {
		case .control, .format, .privateUse, .unassigned: false
		default: !scalar.properties.isDefaultIgnorableCodePoint && !blankSymbols.contains(scalar)
		}
	}

	private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.value {
		case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
		default: false
		}
	}

	private static func leftToRightLabels(_ domain: String) -> String {
		let mark = "\u{200E}"
		return mark + domain.replacing(".", with: mark + "." + mark) + mark
	}

	private static func isSafe(_ label: String, topLevel: String?) -> Bool {
		guard !label.isASCII else { return label.unicodeScalars.allSatisfy(isASCIILabelScalar) }
		guard isNormalized(label), label.unicodeScalars.allSatisfy(isDomainScalar) else { return false }
		if matches(label, latin) {
			return true
		}
		guard label.unicodeScalars.count(where: isDigit) <= label.count(where: \.isLetter) else { return false }
		if scripts.contains(where: { matches(label, $0) }) {
			return true
		}
		guard let topLevel, !topLevel.isASCII else { return false }
		return latinLookalikeScripts.contains { matches(label, $0) && matches(topLevel, $0) }
	}

	private static func isNormalized(_ label: String) -> Bool {
		plain(label).precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars.elementsEqual(label.unicodeScalars)
	}

	private static func isDomainScalar(_ scalar: Unicode.Scalar) -> Bool {
		switch scalar.properties.generalCategory {
		case .lowercaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark: true
		default: scalar == "-" || isDigit(scalar)
		}
	}

	private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
		("0"..."9").contains(scalar)
	}

	private static func matches(_ label: String, _ script: Regex<Substring>) -> Bool {
		label.wholeMatch(of: script.matchingSemantics(.unicodeScalar)) != nil
	}

	private static var latin: Regex<Substring> {
		/[0-9\-a-z\u{DF}-\u{F6}\u{F8}-\u{137}\u{13A}-\u{17E}\u{188}\u{192}\u{199}\u{1A1}\u{1A5}\u{1AD}\u{1B0}\u{1B4}\u{1CE}-\u{1F0}\u{1F5}\u{1F9}-\u{21B}\u{21F}\u{227}-\u{233}\u{1E00}-\u{1E99}\u{1EA0}-\u{1EF9}]+/
	}

	private static var scripts: [Regex<Substring>] {
		[
			/[0-9\-\p{Script=Hebrew}]+/,
			/[\u{64B}-\u{655}\p{Script=Arabic}\u{670}0-9\-]+/,
			/[0-9\-\p{Script=Thai}]+/,
			/[0-9\-\p{Script=Devanagari}]+/,
			/[0-9\-\p{Script=Bengali}]+/,
			/[0-9\-\p{Script=Tamil}]+/,
			/[0-9\-\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー&&\P{M}]+/,
			/[0-9\-\p{Script=Han}\p{Script=Bopomofo}&&\P{M}]+/,
			/[0-9\-\p{Script=Han}\u{AC00}-\u{D7A3}&&\P{M}]+/,
		]
	}

	private static var latinLookalikeScripts: [Regex<Substring>] {
		[
			/[0-9\-\p{Script=Cyrillic}&&\P{M}]+/,
			/[0-9\-\p{Script=Greek}&&\P{M}]+/,
			/[0-9\-\p{Script=Armenian}&&\P{M}]+/,
			/[0-9\-\p{Script=Georgian}&&\P{M}]+/,
		]
	}

	private static func truncatingTail(_ value: String, limit: Int) -> String {
		value.unicodeScalars.count > limit ? String(value.unicodeScalars.prefix(limit - 1)) + "…" : value
	}

	private static func truncatingHead(_ value: String, limit: Int) -> String {
		guard value.unicodeScalars.count > limit else { return value }
		return "…" + String(value.unicodeScalars.suffix(limit - 1).drop { [.nonspacingMark, .spacingMark, .enclosingMark].contains($0.properties.generalCategory) })
	}
}

private extension StringProtocol {
	var isASCII: Bool { unicodeScalars.allSatisfy(\.isASCII) }
}
