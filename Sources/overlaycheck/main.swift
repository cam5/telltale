// M1 test fixture: reads raw rgb24 frames on stdin (the video, rendered by a player with overlay.ass) and prints, per frame,
// whether the white flash is on and how many pure-red overlay pixels are visible.
// usage: ffmpeg ... -f rawvideo -pix_fmt rgb24 - | overlaycheck W H
import Foundation
let w = Int(CommandLine.arguments[1])!, h = Int(CommandLine.arguments[2])!
let n = w * h * 3
var buf = [UInt8](repeating: 0, count: n)
let inp = FileHandle.standardInput
var frame = 0
func readFrame() -> Bool {
    var got = 0
    while got < n {
        let d = inp.readData(ofLength: n - got); if d.isEmpty { return false }
        d.withUnsafeBytes { src in buf.withUnsafeMutableBytes { dst in (dst.baseAddress! + got).copyMemory(from: src.baseAddress!, byteCount: d.count) } }
        got += d.count
    }
    return true
}
while readFrame() {
    // flash: sample a coarse grid; the overlay circles are small so most samples are pure window colour.
    var bright = 0, samples = 0, red = 0
    var y = 0
    while y < h { var x = 0
        while x < w { let i = (y * w + x) * 3; samples += 1; if buf[i] > 200 && buf[i + 1] > 200 && buf[i + 2] > 200 { bright += 1 }; x += 16 }
        y += 16 }
    for i in stride(from: 0, to: n, by: 3 * 4) where buf[i] > 200 && buf[i + 1] < 60 && buf[i + 2] < 60 { red += 1 }
    print("\(frame) \(bright * 100 / max(samples, 1)) \(red)")
    frame += 1
}
