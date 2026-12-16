/// Why the test fixture must not record or post input at a point; nil when its window is what the user would see there.
/// Being the active app is not enough: on 2026-12-15 `synth` was active while its window was not on the recorded
/// display, and two minutes of input went to another app.
public func fixtureBlocked(active: Bool, onActiveSpace: Bool, topWindow: Int, ownWindow: Int) -> String? {
    if !onActiveSpace { return "window is not on the visible Space" }
    if topWindow != ownWindow { return "another window is in front" }
    if !active { return "another app is active" }
    return nil
}
