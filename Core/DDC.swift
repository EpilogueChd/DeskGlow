import Foundation

/// Monitor control codes (MCCS "VCP" codes).
enum VCP: UInt8 {
    case brightness = 0x10, contrast = 0x12, input = 0x60, volume = 0x62, mute = 0x8D, lgInput = 0xF4
}

enum DDCReply: Equatable {
    case value(current: Int, max: Int)
    case unsupported
    case invalid
}

/// Builds and checks DDC/CI messages. No hardware access, so it can be tested anywhere.
enum DDCPacket {
    static let standardAddress: UInt8 = 0x51
    static let lgInputAddress: UInt8 = 0x50

    static func write(code: UInt8, value: UInt16, address: UInt8 = standardAddress) -> [UInt8] {
        sealed([0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)], address)
    }

    static func readRequest(code: UInt8, address: UInt8 = standardAddress) -> [UInt8] {
        sealed([0x82, 0x01, code], address)
    }

    private static func sealed(_ body: [UInt8], _ address: UInt8) -> [UInt8] {
        body + [body.reduce(0x6E ^ address, ^)]
    }

    static func parse(_ b: [UInt8], code: UInt8, address: UInt8 = standardAddress) -> DDCReply {
        guard b.count >= 11, b[0] == 0x6E, b[1] == 0x88 || b[1] == address, b[2] == 0x02, b[4] == code else { return .invalid }
        // Some LG monitors put the address where the length belongs; the checksum still uses 0x88.
        let sum = b[2..<10].reduce(UInt8(0x50 ^ 0x6E ^ 0x88), ^)
        guard sum == b[10] else { return .invalid }
        if b[3] == 1 { return .unsupported }
        guard b[3] == 0 else { return .invalid }
        return .value(current: Int(b[8]) << 8 | Int(b[9]), max: Int(b[6]) << 8 | Int(b[7]))
    }
}

enum MonitorInput: String, CaseIterable, Codable, Identifiable {
    case hdmi, displayPort, usbC
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hdmi: return "HDMI"
        case .displayPort: return "DisplayPort"
        case .usbC: return "USB-C"
        }
    }
    func code(lgMethod: Bool) -> UInt16 {
        switch self {
        case .hdmi: return lgMethod ? 0x90 : 0x11
        case .displayPort: return lgMethod ? 0xD0 : 0x0F
        case .usbC: return lgMethod ? 0xD2 : 0x1B
        }
    }
}
