enum StatusCode: UInt8, Error {
	case success = 0x00
	case invalidCommand = 0x01
	case invalidParameter = 0x02
	case invalidLength = 0x03
	case channelBusy = 0x06
	case cborUnexpectedType = 0x11
	case invalidCBOR = 0x12
	case missingParameter = 0x14
	case limitExceeded = 0x15
	case credentialExcluded = 0x19
	case unsupportedAlgorithm = 0x26
	case operationDenied = 0x27
	case unsupportedOption = 0x2B
	case invalidOption = 0x2C
	case keepaliveCancel = 0x2D
	case noCredentials = 0x2E
	case userActionTimeout = 0x2F
	case notAllowed = 0x30
	case pinNotSet = 0x35
	case other = 0x7F
}
