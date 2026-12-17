// Audio inputs: listing, choosing one, and what to do about the chosen one mid-session. No capture and no permission.
import CoreAudio

public struct AudioInputDevice: Equatable, Sendable {
    public var id: AudioDeviceID      // valid while the device stays connected
    public var uid: String            // stable across reconnects and reboots
    public var name: String
    public var isDefault: Bool
    public init(id: AudioDeviceID, uid: String, name: String, isDefault: Bool) {
        self.id = id; self.uid = uid; self.name = name; self.isDefault = isDefault
    }
}

public struct AudioInputError: Error, Equatable, CustomStringConvertible {
    public let description: String
}

/// The input `--input` names: an exact UID first, then an exact name. nil = none asked for, so the system default.
public func chooseInput(_ wanted: String?, mic: Bool, from devices: [AudioInputDevice]) throws -> AudioInputDevice? {
    guard let wanted else { return nil }
    guard mic else { throw AudioInputError(description: "--input cannot be used with --no-mic") }
    if let d = devices.first(where: { $0.uid == wanted }) { return d }
    let named = devices.filter { $0.name == wanted }
    if named.count == 1 { return named[0] }
    guard named.isEmpty else {
        throw AudioInputError(description: "\(named.count) audio inputs are named \"\(wanted)\"; use one of these UIDs: \(named.map(\.uid).joined(separator: ", "))")
    }
    throw AudioInputError(description: "no audio input has the UID or name \"\(wanted)\"; `telltale devices` lists them")
}

public enum ChosenInput: Equatable, Sendable {
    case inUse      // connected, and the engine reads from it
    case moved      // connected, but the engine is on another device (a restart can fall back to the default)
    case lost       // gone: the audio ends; never go on with another mic
}

/// `engineDevice` is the device the engine's input unit is set to. A device that left and came back has a new id and
/// counts as lost: the audio between the two was not from it.
public func chosenInput(_ chosen: AudioInputDevice, engineDevice: AudioDeviceID, connected: [AudioInputDevice]) -> ChosenInput {
    guard connected.contains(where: { $0.uid == chosen.uid && $0.id == chosen.id }) else { return .lost }
    return engineDevice == chosen.id ? .inUse : .moved
}

/// Every connected input, in CoreAudio's order.
public func audioInputs() -> [AudioInputDevice] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var list = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
    let standard = number(system, kAudioHardwarePropertyDefaultInputDevice)
    return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size).compactMap { id in
        var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0,
              number(id, kAudioDevicePropertyIsHidden) != 1, number(id, kAudioDevicePropertyDeviceIsAlive) != 0,
              let uid = text(id, kAudioDevicePropertyDeviceUID),
              // AVAudioEngine's own private device, which the process that made it can see.
              !uid.hasPrefix("CADefaultDeviceAggregate") else { return nil }
        return AudioInputDevice(id: id, uid: uid, name: text(id, kAudioObjectPropertyName) ?? uid, isDefault: id == standard)
    }
}

private func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
private func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
    var a = address(selector), v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
}
private func text(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var a = address(selector), v: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return nil }
    return v?.takeRetainedValue() as String?
}

/// Whether an open menu must be rebuilt: it is open and the connected inputs differ from what it shows.
public func shouldRefreshInputs(menuOpen: Bool, shown: [AudioInputDevice], now: [AudioInputDevice]) -> Bool {
    menuOpen && shown != now
}

/// Calls `onChange` on the main queue whenever CoreAudio's device list or default input changes. Stops when released.
public final class InputListWatcher: @unchecked Sendable {
    private var addresses = [address(kAudioHardwarePropertyDevices), address(kAudioHardwarePropertyDefaultInputDevice)]
    private let block: AudioObjectPropertyListenerBlock
    public init(onChange: @escaping @Sendable () -> Void) {
        block = { _, _ in onChange() }
        for i in addresses.indices {
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addresses[i], .main, block)
        }
    }
    deinit {
        for i in addresses.indices {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addresses[i], .main, block)
        }
    }
}
