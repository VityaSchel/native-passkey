enum Punycode {
	private static let base = 36
	private static let tMin = 1
	private static let tMax = 26
	private static let skew = 38
	private static let damp = 700
	private static let initialBias = 72
	private static let initialN = 0x80
	private static let maximumLabelLength = 63

	static func decode<Label: StringProtocol>(_ input: Label) -> String? {
		let scalars = Array(input.unicodeScalars)
		guard scalars.count <= maximumLabelLength, scalars.allSatisfy(\.isASCII) else { return nil }
		let basicCount = scalars.lastIndex(of: "-") ?? 0
		var output = Array(scalars[..<basicCount])
		var position = basicCount > 0 ? basicCount + 1 : 0
		var n = initialN
		var i = 0
		var bias = initialBias

		while position < scalars.count {
			let previousI = i
			var weight = 1
			var k = base
			while true {
				guard position < scalars.count, let digit = digitValue(scalars[position]) else { return nil }
				position += 1
				let (product, productOverflow) = digit.multipliedReportingOverflow(by: weight)
				let (sum, sumOverflow) = i.addingReportingOverflow(product)
				guard !productOverflow, !sumOverflow else { return nil }
				i = sum
				let threshold = self.threshold(k: k, bias: bias)
				if digit < threshold { break }
				let (nextWeight, weightOverflow) = weight.multipliedReportingOverflow(by: base - threshold)
				guard !weightOverflow else { return nil }
				weight = nextWeight
				k += base
			}
			let length = output.count + 1
			bias = adapt(delta: i - previousI, points: length, first: previousI == 0)
			let (codePoint, codePointOverflow) = n.addingReportingOverflow(i / length)
			guard !codePointOverflow, codePoint <= 0x10FFFF, let scalar = Unicode.Scalar(UInt32(codePoint)) else { return nil }
			n = codePoint
			i %= length
			output.insert(scalar, at: i)
			i += 1
		}
		var result = ""
		result.unicodeScalars.append(contentsOf: output)
		return result
	}

	static func encode<Label: StringProtocol>(_ input: Label) -> String? {
		let codePoints = input.unicodeScalars.map { Int($0.value) }
		guard codePoints.count <= maximumLabelLength else { return nil }
		var output = codePoints.filter { $0 < initialN }.map { Character(Unicode.Scalar(UInt8($0))) }
		let basicCount = output.count
		var handled = basicCount
		if basicCount > 0 { output.append("-") }
		var n = initialN
		var delta = 0
		var bias = initialBias

		while handled < codePoints.count {
			guard let next = codePoints.filter({ $0 >= n }).min() else { return nil }
			delta += (next - n) * (handled + 1)
			n = next
			for codePoint in codePoints {
				if codePoint < n { delta += 1 }
				guard codePoint == n else { continue }
				var q = delta
				var k = base
				while true {
					let threshold = self.threshold(k: k, bias: bias)
					if q < threshold { break }
					output.append(digitCharacter(threshold + (q - threshold) % (base - threshold)))
					q = (q - threshold) / (base - threshold)
					k += base
				}
				output.append(digitCharacter(q))
				bias = adapt(delta: delta, points: handled + 1, first: handled == basicCount)
				delta = 0
				handled += 1
			}
			delta += 1
			n += 1
		}
		return String(output)
	}

	private static func threshold(k: Int, bias: Int) -> Int {
		min(max(k - bias, tMin), tMax)
	}

	private static func adapt(delta: Int, points: Int, first: Bool) -> Int {
		var delta = first ? delta / damp : delta / 2
		delta += delta / points
		var k = 0
		while delta > ((base - tMin) * tMax) / 2 {
			delta /= base - tMin
			k += base
		}
		return k + (base - tMin + 1) * delta / (delta + skew)
	}

	private static func digitValue(_ scalar: Unicode.Scalar) -> Int? {
		switch scalar {
		case "a"..."z": Int(scalar.value - 0x61)
		case "A"..."Z": Int(scalar.value - 0x41)
		case "0"..."9": Int(scalar.value - 0x30) + 26
		default: nil
		}
	}

	private static func digitCharacter(_ digit: Int) -> Character {
		Character(Unicode.Scalar(UInt8(digit < 26 ? 0x61 + digit : 0x30 + digit - 26)))
	}
}
