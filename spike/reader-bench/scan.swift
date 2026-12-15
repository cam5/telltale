// Throwaway: count events per type and in a time window, via JSONSerialization-free manual decode of each line.
import Foundation
let path = CommandLine.arguments[1]
let t0 = Date()
let data = try! Data(contentsOf: URL(fileURLWithPath: path))
struct E: Decodable { let t_epoch_ms: Int64; let type: String }
let dec = JSONDecoder()
var counts: [String: Int] = [:]
var inWindow = 0
let lo: Int64 = 1_765_800_000_000 + 1_000_000, hi = lo + 5_000_000
data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
  var start = 0
  let n = p.count
  for i in 0..<n where p[i] == 10 {
    let line = Data(bytes: p.baseAddress! + start, count: i - start)
    start = i + 1
    if let e = try? dec.decode(E.self, from: line) {
      counts[e.type, default: 0] += 1
      if e.t_epoch_ms >= lo && e.t_epoch_ms < hi { inWindow += 1 }
    }
  }
}
print(counts.values.reduce(0,+), inWindow, String(format: "%.1f ms", Date().timeIntervalSince(t0)*1000))
