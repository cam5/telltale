import Foundation

/// Runs `handler` `seconds` from now with no timer leeway. `asyncAfter` and `Task.sleep` let the system fire late to
/// batch wakeups (measured in docs/m1-report.md). Keep the returned timer alive until it has fired.
public func exactTimer(after seconds: Double, queue: DispatchQueue, _ handler: @escaping () -> Void) -> DispatchSourceTimer {
    let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
    t.schedule(deadline: .now() + seconds, leeway: .nanoseconds(0))
    t.setEventHandler(handler: handler)
    t.resume()
    return t
}

/// Runs `handler` on `queue` every `seconds`. Not a `Timer`: the recorder starts its watchdog from an async method,
/// on a thread with no run loop, where `Timer.scheduledTimer` never fires. Keep the returned timer alive.
public func repeatingTimer(every seconds: Double, queue: DispatchQueue, _ handler: @escaping () -> Void) -> DispatchSourceTimer {
    let t = DispatchSource.makeTimerSource(queue: queue)
    t.schedule(deadline: .now() + seconds, repeating: seconds)
    t.setEventHandler(handler: handler)
    t.resume()
    return t
}

/// What to record when macOS says the event tap was disabled. nil while finishing: `stop()` disables the tap itself,
/// and re-enabling it or logging that as lost events would both be wrong.
public func tapDisabledIncident(byTimeout: Bool, finishing: Bool, atMs: Int) -> String? {
    finishing ? nil : "tap disabled (\(byTimeout ? "timeout" : "user input")) at \(atMs) ms; events may be missing"
}
