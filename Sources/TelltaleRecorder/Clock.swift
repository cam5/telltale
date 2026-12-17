import Foundation

nonisolated(unsafe) let tb: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()
public func machToNs(_ m: UInt64) -> UInt64 { m &* UInt64(tb.numer) / UInt64(tb.denom) }
public func nowNs() -> UInt64 { machToNs(mach_absolute_time()) }
public func warn(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

/// The only wall-clock read of a session. Everything after is `ns - anchorNs`, monotonic.
struct Anchor {
    let epochMs: Int64 = Int64((Date().timeIntervalSince1970 * 1000).rounded())
    let ns: UInt64 = nowNs()
    func ms(_ hostNs: UInt64) -> Double { (Double(hostNs) - Double(ns)) / 1e6 }
}
