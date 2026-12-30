import Foundation
var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) { checks += 1; if !ok { failures += 1; print("FAIL", name) } }

// DDC: 0x6E^0x51^0x84^0x03^0x10^0x00^0x32
check(DDCPacket.write(code: 0x10, value: 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A], "write packet")
check(DDCPacket.readRequest(code: 0x10) == [0x82, 0x01, 0x10, 0xAC], "read packet")
check(DDCPacket.write(code: 0xF4, value: 0x90, address: 0x50).last == 0x3E ^ 0x84 ^ 0x03 ^ 0xF4 ^ 0x90, "LG packet")
func reply(_ result: UInt8, len: UInt8 = 0x88) -> [UInt8] {
    var b: [UInt8] = [0x6E, 0x88, 0x02, result, 0x10, 0, 0, 100, 0, 42]
    b.append(b.reduce(0x50, ^)); b[1] = len; return b
}
check(DDCPacket.parse(reply(0), code: 0x10) == .value(current: 42, max: 100), "reply")
check(DDCPacket.parse(reply(0, len: 0x51), code: 0x10) == .value(current: 42, max: 100), "LG quirk reply")
check(DDCPacket.parse(reply(1), code: 0x10) == .unsupported, "unsupported")
check(DDCPacket.parse(reply(0), code: 0x12) == .invalid, "wrong code")
var bad = reply(0); bad[9] = 43
check(DDCPacket.parse(bad, code: 0x10) == .invalid, "bad checksum")
check(DDCPacket.parse([], code: 0x10) == .invalid, "empty")

let n = ColorMath.tables(.neutral)
check((0..<256).allSatisfy { abs(n.r[$0] - Float($0) / 255) < 1e-5 && abs(n.b[$0] - Float($0) / 255) < 1e-5 }, "neutral is identity")
let dark = ColorMath.tables(ColorSettings(dimming: 1))
check(dark.r[255] > 0.07 && dark.r[255] < 0.09, "dimming keeps a visible floor")
let warm = ColorMath.tables(ColorSettings(kelvin: 3000))
check(warm.r[255] > warm.g[255] && warm.g[255] > warm.b[255], "warmth order")
check(ColorMath.tables(ColorSettings(red: 1.5)).r.max()! <= 1, "clamped")
check(ColorMath.tables(ColorSettings(boost: 1.5)).r.max()! == 1.5, "boost")
for s in Preset.defaults { let t = ColorMath.tables(s.color); check(zip(t.g, t.g.dropFirst()).allSatisfy { $0 <= $1 }, "monotonic \(s.name)") }

let cube = "TITLE \"x\"\r\n# c\r\nLUT_3D_SIZE 2\r\n" + (0..<8).map { "\($0 & 1) \(($0 >> 1) & 1) \($0 >> 2)" }.joined(separator: "\r\n")
check((try? CubeLUT(text: cube))?.rgba.count == 32, "cube with CRLF")
check((try? CubeLUT(text: "LUT_3D_SIZE 2\n0 0 0")) == nil, "short cube")
check((try? CubeLUT(text: "LUT_1D_SIZE 2\n0 0 0\n1 1 1")) == nil, "1D cube")

let p = UUID()
let sch = [Schedule(minute: 1200, presetID: p), Schedule(minute: 420, presetID: p)]
check(Schedule.active(sch, at: 500)?.minute == 420, "day schedule")
check(Schedule.active(sch, at: 60)?.minute == 1200, "after midnight")
check(Schedule.active([], at: 60) == nil, "none")

check(Command.parse(URL(string: "deskglow://set?brightness=40&volume=-5&preset=Night")!) == [.brightness(40, relative: false), .volume(-5, relative: true), .preset("Night")], "url")
check(Command.parse(URL(string: "deskglow://set?brightness=+10")!) == [.brightness(10, relative: true)], "url plus")
check(Command.parse(URL(string: "deskglow://set?brightness=nan&contrast=900")!) == [.contrast(100, relative: false)], "url clamps")
check(Command.parse(URL(string: "https://set?brightness=4")!).isEmpty, "other scheme")
let z = Scaling.sizes(nativeWidth: 2560, nativeHeight: 1080)
check(z[0] == (2560, 1080) && z.last! == (1280, 540), "scaling ends")
check(z.allSatisfy { abs(Double($0.width) / Double($0.height) - 2560.0 / 1080) < 0.01 }, "scaling shape")
check(!VirtualScreen(name: "", width: 5120, height: 2160, hz: 60, hiDPI: true).isValid, "too large virtual")
var a = AppSettings(); a.displays["x"] = DisplayState(brightness: 5)
check((try? JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(a)))?.displays["x"]?.brightness == 5, "settings round trip")
print("\(checks - failures)/\(checks) checks passed"); exit(failures == 0 ? 0 : 1)
