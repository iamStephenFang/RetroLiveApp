import Foundation

/// A pairing payload decoded from a QR code. It carries no credentials: only the camera's
/// IPv4 endpoint, the current six-digit pairing code, and an optional display name.
struct ScannedPairingPayload: Equatable, Sendable {
    let ipv4Address: String
    let port: Int
    let pairingCode: String
    let cameraName: String?
}

/// Foundation-only parser for `retrolive://connect/<ipv4>/<port>/<code>?v=1&n=<name>`.
enum QRPayloadParser {
    static let maximumUTF8Length = 512

    static func parse(_ text: String) -> ScannedPairingPayload? {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumUTF8Length else { return nil }
        guard !bytes.contains(where: { $0 < 0x20 || $0 == 0x7F }) else { return nil }

        let prefix = Array("retrolive://connect/".utf8)
        guard bytes.starts(with: prefix) else { return nil }
        let remainder = bytes.dropFirst(prefix.count)
        guard let queryMark = remainder.firstIndex(of: UInt8(ascii: "?")) else { return nil }
        let pathBytes = Array(remainder[remainder.startIndex..<queryMark])
        let queryBytes = Array(remainder[remainder.index(after: queryMark)...])
        guard !queryBytes.isEmpty else { return nil }

        let segments = split(pathBytes, separator: UInt8(ascii: "/"))
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty }) else { return nil }
        guard let address = validatedIPv4(segments[0]),
              let port = validatedPort(segments[1]),
              let code = validatedCode(segments[2]) else {
            return nil
        }

        var sawVersion = false
        var sawName = false
        var name: String?
        for parameter in split(queryBytes, separator: UInt8(ascii: "&")) {
            guard !parameter.isEmpty,
                  let equals = parameter.firstIndex(of: UInt8(ascii: "=")),
                  equals > parameter.startIndex else {
                return nil
            }
            let keyBytes = Array(parameter[parameter.startIndex..<equals])
            let valueBytes = Array(parameter[parameter.index(after: equals)...])
            let key = String(decoding: keyBytes, as: UTF8.self)
            if key == "v" {
                guard !sawVersion, valueBytes == Array("1".utf8) else { return nil }
                sawVersion = true
            } else if key == "n" {
                guard !sawName, let decoded = percentDecodedName(valueBytes) else { return nil }
                sawName = true
                name = decoded
            }
        }
        guard sawVersion else { return nil }

        return ScannedPairingPayload(
            ipv4Address: address,
            port: port,
            pairingCode: code,
            cameraName: name
        )
    }

    private static func split(_ bytes: [UInt8], separator: UInt8) -> [[UInt8]] {
        var result: [[UInt8]] = []
        var current: [UInt8] = []
        for byte in bytes {
            if byte == separator {
                result.append(current)
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(byte)
            }
        }
        result.append(current)
        return result
    }

    private static func isASCIIDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    private static func validatedIPv4(_ bytes: [UInt8]) -> String? {
        let octets = split(bytes, separator: UInt8(ascii: "."))
        guard octets.count == 4 else { return nil }
        for octet in octets {
            guard (1...3).contains(octet.count) else { return nil }
            if octet.count > 1 && octet[0] == UInt8(ascii: "0") { return nil }
            guard octet.allSatisfy(isASCIIDigit) else { return nil }
            let value = octet.reduce(0) { $0 * 10 + Int($1 - UInt8(ascii: "0")) }
            guard value <= 255 else { return nil }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func validatedPort(_ bytes: [UInt8]) -> Int? {
        guard (1...5).contains(bytes.count) else { return nil }
        if bytes.count > 1 && bytes[0] == UInt8(ascii: "0") { return nil }
        guard bytes.allSatisfy(isASCIIDigit) else { return nil }
        let value = bytes.reduce(0) { $0 * 10 + Int($1 - UInt8(ascii: "0")) }
        guard (1...65535).contains(value) else { return nil }
        return value
    }

    private static func validatedCode(_ bytes: [UInt8]) -> String? {
        guard bytes.count == 6, bytes.allSatisfy(isASCIIDigit) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func percentDecodedName(_ bytes: [UInt8]) -> String? {
        var decoded: [UInt8] = []
        decoded.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "%") {
                guard index + 2 < bytes.count,
                      let high = hexValue(bytes[index + 1]),
                      let low = hexValue(bytes[index + 2]) else {
                    return nil
                }
                let value = (high << 4) | low
                guard value >= 0x20, value != 0x7F else { return nil }
                decoded.append(value)
                index += 3
            } else if byte == UInt8(ascii: "+") {
                decoded.append(byte)
                index += 1
            } else {
                decoded.append(byte)
                index += 1
            }
        }
        guard !decoded.isEmpty, let name = String(bytes: decoded, encoding: .utf8), !name.isEmpty else {
            return nil
        }
        return name
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}