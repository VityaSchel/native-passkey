import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct DisplayTextTests {
	@Test(arguments: [
		("bcher-kva", "bücher"),
		("3B-ww4c5e180e575a65lsy2b", "3年B組金八先生"),
		("egbpdaj6bu4bxfgehfvwxn", "ليهمابتكلموشعربي؟"),
		("ihqwcrb4cv8a8dqg056pqjye", "他们为什么不说中文"),
		("b1abfaaepdrnnbgefbadotcwatmq2g4l", "почемужеонинеговорятпорусски"),
		("ls8h", "💩"),
	])
	func decodesAndEncodesPunycode(encoded: String, decoded: String) {
		#expect(Punycode.decode(encoded) == decoded)
		#expect(Punycode.encode(decoded) == encoded)
	}

	@Test(arguments: [
		("", ""),
		("-", nil),
		("-a", nil),
		("a-", "a"),
		("BCHER-KVA", "BüCHER"),
		("a-$", nil),
		("ü-a", nil),
		("a-9", nil),
		("zzzzzzzzzzzzzzzzzzzzzzzzz", nil),
		("99999999999999999999999", nil),
		("99999999999999999z", nil),
		(String(repeating: "a", count: 64), nil),
	] as [(String, String?)])
	func decodesOnlyWellFormedPunycode(label: String, expected: String?) {
		#expect(Punycode.decode(label) == expected)
	}

	@Test func encodesLabelsUpToTheLengthLimit() {
		#expect(Punycode.encode(String(repeating: "ü", count: 63)) != nil)
		#expect(Punycode.encode(String(repeating: "ü", count: 64)) == nil)
	}

	@Test(arguments: [
		("example.com", "example.com"),
		("EXAMPLE.com", "???????.com"),
		("xn--bcher-kva.example", "bücher.example"),
		("xn--r8jz45g.jp", "例え.jp"),
		("xn--pple-43d.com", "xn--pple-43d.com"),
		("xn--80ak6aa92e.com", "xn--80ak6aa92e.com"),
		("xn--e1afmkfd.xn--p1ai", "пример.рф"),
		("bücher.example", "bücher.example"),
		("аpple.com", "xn--pple-43d.com"),
		("xn--ab-$.com", "xn--ab-?.com"),
		("bank\u{200B}.com", "bank?.com"),
		(" bank.com", "?bank.com"),
		("bank.com\u{0}", "bank.com?"),
		("ba\u{AD}nk.com", "ba?nk.com"),
		("bank.com\" as \"alice", "bank.com??as??alice"),
		("bank.com\" as \"alic\u{E9}.x", "bank.xn--com??as??alic-nhb.x"),
		("bank.com/login", "bank.com?login"),
		("https://bank.com", "https???bank.com"),
		("ex\u{202E}ample.com", "ex?ample.com"),
		("a.b\n.c", "a.b?.c"),
		("xn--google-.com", "xn--google-.com"),
		("xn--80a2aa36b4b.com", "xn--80a2aa36b4b.com"),
		("xn--e1ara49ctjc.com", "xn--e1ara49ctjc.com"),
		("xn--ebbq2b.com", "xn--ebbq2b.com"),
		("xn--0xaa8m.com", "xn--0xaa8m.com"),
		("xn--80ak6aa92e.xn--p1ai", "аррӏе.рф"),
		("accounts.google.xn--comsignin-i74h.evil.tk", "accounts.google.xn--comsignin-i74h.evil.tk"),
		("accounts.google.xn--comsignin-ng4e.evil.tk", "accounts.google.xn--comsignin-ng4e.evil.tk"),
		("xn--googlecom-qe0e", "xn--googlecom-qe0e"),
		("xn--googlecom-b854c", "xn--googlecom-b854c"),
		("xn--googlecom-075n.evil.tk", "xn--googlecom-075n.evil.tk"),
		("xn--sony-fo4c6cxq.jp", "xn--sony-fo4c6cxq.jp"),
		("xn--eckwd4c7c.jp", "ドメイン.jp"),
		("xn---80ak6aa92e.xn--p1ai", "xn---80ak6aa92e.xn--p1ai"),
		("аррӏе" + String(repeating: "a", count: 60) + ".com", "?.com"),
	])
	func showsRelyingPartiesSafely(relyingParty: String, expected: String) {
		#expect(DisplayText.relyingParty(relyingParty) == expected)
	}

	@Test(arguments: [
		("xn--tingvit-5t4cyc.vn", "tiếngviệt.vn"),
		("xn--thng-mgb3g.vn", "thương.vn"),
		("xn--buin-1ua66gr30m.vn", "bưuđiện.vn"),
		("xn--ihc-uqa4598avha.vn", "đạihọc.vn"),
		("xn--tiri-pxb.ro", "știri.ro"),
		("xn--ar-kla13i.ro", "țară.ro"),
		("xn--strae-oqa.de", "straße.de"),
		("xn--w-uga1v8h.pl", "żółw.pl"),
		("xn--d-uga0v4h.pl", "łódź.pl"),
		("xn--hkyrky-ptac70bc.cz", "háčkyčárky.cz"),
		("xn--rdgrd-vuad.dk", "rødgrød.dk"),
		("xn--rur-3man9d.is", "þórður.is"),
		("xn--asa-e6a.ng", "ƙasa.ng"),
		("xn--hxajbheg2az3al.xn--qxam", "παράδειγμα.ελ"),
		("xn--80aikifvh.xn--j1amh", "приклад.укр"),
		("xn--80abgvm6a7d2b.xn--90ae", "българия.бг"),
		("xn--y9atn0a2c3a.xn--y9a3aq", "օրինակ.հայ"),
		("xn--lodafveble.xn--node", "მაგალითი.გე"),
		("xn--mgbh0fb.xn--kgbechtv", "مثال.إختبار"),
		("xn--4gbrim.xn----rmckbbajlc6dj7bxne2c.xn--wgbh1c", "موقع.وزارة-الأتصالات.مصر"),
		("xn--sgbe8db8bbdu.xn--wgbh1c", "مُحَمَّد.مصر"),
		("xn--6dbbec0c.xn--4dbrk0ce", "דוגמה.ישראל"),
		("xn--p1b6ci4b4b3a.xn--11b5bs3a9aj6g", "उदाहरण.परीक्षा"),
		("xn--c2b6abb7a3br5hb.xn--h2brj9c", "राष्ट्रीय.भारत"),
		("xn--d5b6ci4b4b3a.xn--54b7fta0cc", "উদাহরণ.বাংলা"),
		("xn--zkc6cc5bi7f6e.xn--hlcj6aya9esc7a", "உதாரணம்.பரிட்சை"),
		("xn--72c1a1bt4awk9o.xn--o3cw4h", "ตัวอย่าง.ไทย"),
		("xn--4dkp5a8a.xn--q9jyb4c", "ラーメン.みんな"),
		("xn--2-1fuyg1b378u9b5a.jp", "東京タワー2.jp"),
		("xn--1-sj5c.jp", "第1.jp"),
		("xn--123-p18drb38c.com", "一二三123.com"),
		("xn--1-0ga.at", "ö1.at"),
		("xn--1860-4qa.de", "ö1860.de"),
		("xn--9n2bp8q.xn--9t4b11yi5a", "실례.테스트"),
		("xn--fsqu00a.xn--fiqs8s", "例子.中国"),
		("xn--5ekcd.tw", "ㄅㄆㄇ.tw"),
	])
	func showsInternationalNames(relyingParty: String, expected: String) {
		#expect(DisplayText.relyingParty(relyingParty).replacing("\u{200E}", with: "") == expected)
	}

	@Test(arguments: [
		0x00AD, 0x02BC, 0x02D0, 0x02D1, 0x0337, 0x0338, 0x034F, 0x0483, 0x0488, 0x05B0, 0x05BC, 0x064B, 0x0651, 0x0670,
		0x0903, 0x0983, 0x0C83, 0x0E33, 0x0F7F, 0x115F, 0x17C7, 0x1B04, 0x20DD, 0x2800, 0x302A, 0x3033, 0x3035, 0x3099,
		0x30CE, 0x3164, 0x4E3F, 0xA789, 0xA78C, 0xA78F, 0xFE0F, 0xFF0F, 0xFFA0,
	] as [UInt32])
	func keepsPunycodeForLookalikesOfPunctuation(value: UInt32) throws {
		let label = "com" + String(try #require(Unicode.Scalar(value))) + "signin"
		let domain = "accounts.google.xn--\(try #require(Punycode.encode(label))).evil.tk"
		#expect(DisplayText.relyingParty(domain) == domain)
	}

	private static let lookalikeLetters = [
		"goog\u{01C0}e", "goog\u{01C3}e", "\u{0251}pple", "\u{0261}oogle", "g\u{0269}thub", "\u{1D00}pple", "\u{A731}ony",
		"\u{FF47}oogle", "\u{FB01}refox", "\u{017F}acebook", "faceboo\u{0138}", "\u{01BF}aypal", "\u{00AA}pple", "pa\u{02B8}pal",
		"\u{AB30}pple", "\u{0133}sland", "\u{1E9C}acebook", "\u{2071}cloud", "google\u{0307}", "a\u{00F7}b", "a\u{0430}",
	]
	private static let unregistrableLabels = [
		"\u{0915}\u{05B0}", "\u{05D0}\u{0903}", "\u{0903}\u{0915}", "\u{0915}-\u{0903}", "\u{0915}1\u{0903}", "\u{0915}\u{093C}\u{093C}\u{093C}\u{093C}",
		"\u{0627}\u{0640}\u{0628}", "\u{FEE0}\u{0627}", "\u{FF84}\u{FF9E}", "\u{304B}\u{3099}", "\u{F900}",
		"\u{1100}\u{1161}", "\u{110B}\u{110B}", "\u{11BC}\u{1175}", "\u{3147}\u{3163}",
		"\u{4F8B}\u{1BC0}", "\u{4F8B}a", "\u{30A2}\u{AC00}", "\u{05D0}\u{05C3}\u{05D0}", "\u{0627}\u{06D4}\u{0627}", "\u{0915}\u{0970}",
	]
	private static let lettersAmongDigits = ["36\u{05E1}", "7\u{30FC}11", "24\u{30FC}7", "7\u{4E00}11", "1-\u{4E00}-1", "\u{4E00}1\u{30FC}111"]
	private static let hiddenCharacters = ["a\u{202E}b", "a\u{2028}b", "a\u{0085}b", "a\u{200B}b", "ab\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}", "a\u{0600}b", "a\u{FFF9}b"]

	@Test(arguments: lookalikeLetters + unregistrableLabels + lettersAmongDigits + hiddenCharacters)
	func keepsPunycodeForUnsafeLabels(label: String) throws {
		let domain = "xn--\(try #require(Punycode.encode(label))).com"
		#expect(DisplayText.relyingParty(domain) == domain)
	}

	@Test(arguments: ["\u{0915}", "\u{0985}", "\u{0B95}", "\u{0E01}", "\u{0627}", "\u{05D0}", "\u{4F8B}", "\u{304B}", "\u{AC00}"], ["\u{0301}", "\u{0338}", "\u{034F}", "\u{FE0F}"])
	func keepsPunycodeForMarksOfNoScript(letter: String, mark: String) throws {
		let domain = "xn--\(try #require(Punycode.encode(letter + mark))).com"
		#expect(DisplayText.relyingParty(domain) == domain)
	}

	private static let letters = ["a", "ü", "א", "ا", "ก", "ກ", "ក", "क", "ক", "க", "例", "か", "カ", "ㄅ", "가", "и", "λ", "ⲁ", "օ", "ა", "\u{AB70}"]
	private static let writtenTogether: Set<Set<String>> = [["a", "ü"], ["例", "か"], ["例", "カ"], ["か", "カ"], ["例", "ㄅ"], ["例", "가"]]

	private static let ownTopLevels = ["и": "рф", "λ": "ελ", "օ": "հայ", "ა": "გე"]

	@Test(arguments: letters)
	func keepsPunycodeForMixedScripts(letter: String) throws {
		for other in Self.letters where other != letter && !Self.writtenTogether.contains([letter, other]) {
			let label = "xn--\(try #require(Punycode.encode(letter + other)))"
			#expect(DisplayText.relyingParty("\(label).\(Self.ownTopLevels[letter] ?? "com")").hasPrefix("\(label)."))
		}
	}

	@Test(arguments: ["xn--80ak6aa92e.1", "xn--n0a.xn--qxam.xn--p1ai", "xn--e1afmkfd.xn--qxam", "пр\u{0483}имер.рф"])
	func showsScriptsWithLatinLookalikesOnlyUnderTheirOwnTopLevelDomain(relyingParty: String) {
		#expect(DisplayText.relyingParty(relyingParty).unicodeScalars.allSatisfy { $0.isASCII })
	}

	@Test func keepsRightToLeftLabelsInOrder() {
		let mark = "\u{200E}"
		#expect(DisplayText.relyingParty("xn--4dbrk0ce.xn--4dbc.com") == "\(mark)ישראל\(mark).\(mark)\(Punycode.decode("4dbc") ?? "")\(mark).\(mark)com\(mark)")
		#expect(DisplayText.relyingParty("xn--0q0d.com") == "\(mark)\u{10EC2}\(mark).\(mark)com\(mark)")
		#expect(DisplayText.relyingParty("xn--mgbh0fb.xn--kgbechtv") == "\(mark)\(Punycode.decode("mgbh0fb") ?? "")\(mark).\(mark)\(Punycode.decode("kgbechtv") ?? "")\(mark)")
		#expect(!DisplayText.relyingParty("example.com").contains(mark))
	}

	@Test func showsPlaceholderForInvisibleRelyingParty() {
		#expect(DisplayText.relyingParty("") == "?")
		#expect(DisplayText.relyingParty("\u{200B}") == "?")
	}

	@Test(arguments: ["sub", "\u{915}\u{94D}\u{915}\u{94D}\u{915}\u{94D}\u{915}", "\u{99E}\u{9CD}\u{99E}\u{9CD}\u{99E}", "\u{915}\u{915}\u{915}\u{93F}"])
	func truncatesLongRelyingPartiesFromTheLeft(label: String) {
		let shown = DisplayText.relyingParty(String(repeating: "\(label).", count: 40) + "example.com")
		#expect(shown.unicodeScalars.count <= DisplayText.maximumRelyingPartyLength)
		#expect(shown.hasPrefix("…"))
		#expect(shown.hasSuffix(".example.com"))
	}

	@Test(arguments: [
		("alice@example.com", "alice@example.com"),
		("  alice \t\n bob  ", "alice bob"),
		("a\u{200B}b\u{200D}c\u{2066}d\u{202E}e\u{FEFF}f", "abcdef"),
		("**bold** [link](https://evil)", "**bold** [link](https://evil)"),
		("\u{E000}private\u{0000}", "private"),
		("a\u{034F}b\u{FE0F}c\u{115F}d\u{3164}e\u{2800}f", "abcdef"),
		("a\u{FFF9}b\u{0600}c\u{13430}d", "abcd"),
		("स्त्री", "स्त्री"),
		("राष्ट्रीय", "राष्ट्रीय"),
		("\"a\" “b” „c‟ ＂d″", "'a' 'b' 'c' 'd'"),
		("O’Brien", "O'Brien"),
		("a\u{2BA}b\u{2EE}c\u{2036}d\u{3003}e\u{301D}f\u{301E}g\u{301F}h\u{5F4}i\u{275D}j\u{1F676}k\u{2E42}l’’m«n»o\u{2DD}p\u{2F6}q\u{2057}r\u{1CD3}s", "a'b'c'd'e'f'g'h'i'j'k'l'm'n'o'p'q'r's"),
		("Kaʻiulani Okaʼi", "Kaʻiulani Okaʼi"),
		("a”\u{0301}b", "a'b"),
		("a \u{030E}b \u{030B} c", "a b c"),
		("\u{0301}a-\u{0903}1\u{20DD}", "a-1"),
		("ကျော် မျိုး", "ကျော် မျိုး"),
		("ဂျော်ဂျီယာ", "ဂျော်ဂျီယာ"),
		("", ""),
	])
	func showsAccountsAsPlainText(account: String, expected: String) {
		#expect(DisplayText.account(account) == expected)
	}

	@Test func capsAccountLengthAndCombiningMarks() {
		#expect(DisplayText.maximumAccountLength == 48)
		#expect(DisplayText.maximumRelyingPartyLength == 64)
		let long = DisplayText.account(String(repeating: "w", count: 500))
		#expect(long.count == DisplayText.maximumAccountLength)
		#expect(long.hasSuffix("…"))
		for mark in ["\u{0336}", "\u{0336}\u{200B}", "\u{20DD}"] {
			let zalgo = DisplayText.account("Z" + String(repeating: mark, count: 300))
			#expect(zalgo.unicodeScalars.count == 4)
		}
		let wide = DisplayText.account("Z" + String(repeating: "\u{0903}", count: 300))
		#expect(wide.unicodeScalars.count == DisplayText.maximumAccountLength)
	}

	@Test(arguments: [
		("alice", "Alice", "alice"),
		("", "Alice", "Alice"),
		(" \u{200B}\u{3164}", "Alice", "Alice"),
		("\u{2800}\u{FFFC}", "Alice", "Alice"),
		("", "", nil),
		("\u{200B}", "\u{2060}\u{FE0F}", nil),
	] as [(String, String, String?)])
	func namesTheAccountByItsFirstVisibleName(userName: String, displayName: String, expected: String?) {
		#expect(DisplayText.account(userName: userName, displayName: displayName) == expected)
	}
}
