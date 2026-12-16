import AppKit
import ApplicationServices

/// The macOS side of `AXNode`. Needs Accessibility for the app the process runs from.
public struct AXElement: AXNode {
    public let element: AXUIElement
    public init(_ element: AXUIElement) { self.element = element }
    private func copy(_ attribute: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success ? v : nil
    }
    public func string(_ attribute: String) -> String? { copy(attribute) as? String }
    public func node(_ attribute: String) -> AXNode? {
        guard let v = copy(attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXElement(v as! AXUIElement)
    }
}

/// The longest one call to an app may take. Set on the system-wide element, it holds for the whole process.
public let axCallTimeoutSeconds: Float = 0.5

/// The element at a point of the screen (global top-left points), under `root`: the system-wide element, or one app's.
public func axElement(atX x: Double, y: Double, under root: AXUIElement) -> AXElement? {
    var el: AXUIElement?
    guard AXUIElementCopyElementAtPosition(root, Float(x), Float(y), &el) == .success, let el else { return nil }
    return AXElement(el)
}

public func axTarget(_ e: AXElement, redact: Bool, stop: () -> Bool = { false }) -> Target? {
    var pid: pid_t = 0
    let app = AXUIElementGetPid(e.element, &pid) == .success ? NSRunningApplication(processIdentifier: pid)?.localizedName : nil
    return readTarget(e, app: app, redact: redact, stop: stop)
}

/// The lookup the recorder uses: whatever is frontmost at the point.
public func systemTargetLookup(redact: Bool) -> TargetReader.Lookup {
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, axCallTimeoutSeconds)
    nonisolated(unsafe) let root = system
    return { x, y, stop in axElement(atX: x, y: y, under: root).flatMap { stop() ? nil : axTarget($0, redact: redact, stop: stop) } }
}
