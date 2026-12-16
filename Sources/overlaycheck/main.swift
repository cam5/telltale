// M1 test fixture: reads raw rgb24 frames on stdin (the video, or a player's rendering of it with overlay.ass) and prints,
// per frame, the share of white pixels (the flash) and, per region, how many ring-coloured pixels are in it.
// usage: ffmpeg ... -f rawvideo -pix_fmt rgb24 - | overlaycheck W H REGIONS
//        overlaycheck tracks FILE    "video|audio start end" seconds of each track as presented (edit list applied)
// REGIONS: one per line, "x y rmin rmax red|orange ax ay". A non-zero (ax, ay) keeps only that half of the annulus.
import AVFoundation
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "tracks" {
    let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[2]))
    for t in try await asset.load(.tracks) {
        let r = try await t.load(.timeRange)
        print(t.mediaType == .video ? "video" : "audio", r.start.seconds, r.end.seconds)
    }
    exit(0)
}
let w = Int(CommandLine.arguments[1])!, h = Int(CommandLine.arguments[2])!
struct Region { var pixels: [Int] = []; var orange: Bool }
let regions: [Region] = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8).split(separator: "\n").map { line in
    let f = line.split(separator: " ").map(String.init)
    let cx = Int(f[0])!, cy = Int(f[1])!, lo = Int(f[2])!, hi = Int(f[3])!, ax = Int(f[5])!, ay = Int(f[6])!
    var r = Region(orange: f[4] == "orange")
    for y in max(0, cy - hi)..<max(0, min(h, cy + hi + 1)) { for x in max(0, cx - hi)..<max(0, min(w, cx + hi + 1)) {
        let dx = x - cx, dy = y - cy, d2 = dx * dx + dy * dy
        if d2 >= lo * lo && d2 <= hi * hi && (ax == 0 && ay == 0 || dx * ax + dy * ay > 0) { r.pixels.append((y * w + x) * 3) }
    } }
    return r
}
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
    // flash: a coarse grid is enough; the overlay marks are small.
    var bright = 0, samples = 0
    var y = 0
    while y < h { var x = 0
        while x < w { let i = (y * w + x) * 3; samples += 1; if buf[i] > 200 && buf[i + 1] > 200 && buf[i + 2] > 200 { bright += 1 }; x += 16 }
        y += 16 }
    var out = "\(frame) \(bright * 100 / max(samples, 1))"
    for r in regions {
        var c = 0
        for i in r.pixels where buf[i] > 170 && buf[i + 2] < 100 && (r.orange ? buf[i + 1] > 100 && buf[i + 1] < 210 : buf[i + 1] < 90) { c += 1 }
        out += " \(c)"
    }
    print(out)
    frame += 1
}
