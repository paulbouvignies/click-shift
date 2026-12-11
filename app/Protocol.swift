// What the Zwift Click v2 controllers send and expect.
//
// The notes come from OpenBikeControl/bikecontrol (lib/bluetooth/devices/zwift):
// - controllers advertise manufacturer id 0x094A, first byte 0x0A = right, 0x0B = left
// - write "RideOn" to the sync RX characteristic to start the session
// - button frames arrive with opcode 0x23 followed by a protobuf message whose
//   field 1 is a bitmap; a cleared bit means the button is pressed
// - the left controller is locked by Zwift. Workaround from the GPL-era BikeControl
//   code (tag gpl3): after RideOn send FF 04 00; when it answers "ff 05 00 .."
//   (stopped) send RESET (opcode 0x18) so it reboots, then connect again
import Foundation

enum Side: String, CaseIterable {
    case left, right

    init?(manufacturerData data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x4A, bytes[1] == 0x09 else { return nil }
        switch bytes[2] {
        case 0x0A: self = .right
        case 0x0B: self = .left
        default: return nil
        }
    }

    /// The left controller also relays the buttons of the right one: keep each side to its
    /// own buttons, or every press on the right would count twice.
    var buttons: [UInt64: String] {
        switch self {
        case .left: return [0x1: "left", 0x2: "up", 0x4: "right", 0x8: "down", 0x100: "minus"]
        case .right: return [0x10: "a", 0x20: "b", 0x40: "y", 0x80: "z", 0x1000: "plus"]
        }
    }

    /// Frames to send once connected.
    var greeting: [Data] {
        let rideOn = Data("RideOn".utf8)
        return self == .left ? [rideOn + [0x02, 0x03], Data([0xFF, 0x04, 0x00])] : [rideOn]
    }
}

enum Frame: Equatable {
    case buttons(Set<String>)  // all the buttons held down
    case battery(Int)
    case stopped  // locked by Zwift

    static let reset = Data([0x18])

    init?(_ data: Data, from side: Side) {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xFF, 0x05, 0x00]) {
            self = .stopped
        } else if bytes.first == 0x23 {
            guard let map = Self.field(1, in: bytes.dropFirst()) else { return nil }
            self = .buttons(Set(side.buttons.filter { map & $0.key == 0 }.values))
        } else if bytes.first == 0x19 {
            guard let level = Self.field(2, in: bytes.dropFirst()), level <= 100 else { return nil }
            self = .battery(Int(level))
        } else {
            return nil
        }
    }

    /// Value of a number field in a protobuf message.
    private static func field(_ wanted: UInt64, in bytes: ArraySlice<UInt8>) -> UInt64? {
        var rest = bytes
        func number() -> UInt64? {
            var result: UInt64 = 0, shift: UInt64 = 0
            while let byte = rest.popFirst(), shift < 64 {
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        while let tag = number() {
            switch tag & 7 {
            case 0:
                guard let value = number() else { return nil }
                if tag >> 3 == wanted { return value }
            case 2:
                guard let length = number(), length <= UInt64(rest.count) else { return nil }
                rest = rest.dropFirst(Int(length))
            default:
                return nil
            }
        }
        return nil
    }
}
