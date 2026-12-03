import CoreAudio
import Foundation

struct CoreAudioError: LocalizedError {
    let message: String
    let status: OSStatus

    init(_ message: String, _ status: OSStatus) {
        self.message = message
        self.status = status
    }

    var errorDescription: String? { "\(message) (OSStatus \(status))" }
}

@inline(__always)
func check(_ status: OSStatus, _ message: @autoclosure () -> String) throws {
    guard status == noErr else { throw CoreAudioError(message(), status) }
}

extension AudioObjectPropertyAddress {
    init(_ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        self.init(mSelector: selector, mScope: scope, mElement: element)
    }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknownObject = AudioObjectID(kAudioObjectUnknown)

    var isValid: Bool { self != .unknownObject }

    func read<T>(_ address: AudioObjectPropertyAddress, default value: T) throws -> T {
        var address = address
        var size = UInt32(MemoryLayout<T>.size)
        var result = value
        let status = withUnsafeMutablePointer(to: &result) { ptr in
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, ptr)
        }
        try check(status, "Failed to read property \(address.mSelector) of object \(self)")
        return result
    }

    func readString(_ address: AudioObjectPropertyAddress) throws -> String {
        var address = address
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, ptr)
        }
        try check(status, "Failed to read string property \(address.mSelector)")
        guard let value else { throw CoreAudioError("Property \(address.mSelector) is empty", -1) }
        return value.takeRetainedValue() as String
    }

    func readArray<T>(_ address: AudioObjectPropertyAddress, of _: T.Type) throws -> [T] {
        var address = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size),
                  "Failed to read size of property \(address.mSelector)")
        let count = Int(size) / MemoryLayout<T>.stride
        guard count > 0 else { return [] }
        let buffer = UnsafeMutablePointer<T>.allocate(capacity: count)
        defer { buffer.deallocate() }
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, buffer),
                  "Failed to read property \(address.mSelector)")
        return Array(UnsafeBufferPointer(start: buffer, count: count))
    }

    // MARK: - System

    static func defaultOutputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(AudioObjectPropertyAddress(kAudioHardwarePropertyDefaultOutputDevice),
                                      default: AudioDeviceID.unknownObject)
    }

    static func allDevices() throws -> [AudioDeviceID] {
        try AudioObjectID.system.readArray(AudioObjectPropertyAddress(kAudioHardwarePropertyDevices),
                                           of: AudioDeviceID.self)
    }

    /// Converts a Unix PID into the Core Audio process object (needed to exclude ourselves from the tap).
    static func processObject(for pid: pid_t) throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var result = AudioObjectID.unknownObject
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(.system, &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid,
                                                &size, &result)
        try check(status, "Failed to translate PID \(pid) to a process object")
        return result
    }

    // MARK: - Device

    func deviceUID() throws -> String {
        try readString(AudioObjectPropertyAddress(kAudioDevicePropertyDeviceUID))
    }

    func deviceName() throws -> String {
        try readString(AudioObjectPropertyAddress(kAudioObjectPropertyName))
    }

    func nominalSampleRate() throws -> Double {
        try read(AudioObjectPropertyAddress(kAudioDevicePropertyNominalSampleRate), default: Float64(0))
    }

    func transportType() -> UInt32 {
        (try? read(AudioObjectPropertyAddress(kAudioDevicePropertyTransportType), default: UInt32(0))) ?? 0
    }

    func outputChannelCount() -> Int {
        var address = AudioObjectPropertyAddress(kAudioDevicePropertyStreamConfiguration,
                                                 kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(self, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                   alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(self, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    var isAggregate: Bool { transportType() == kAudioDeviceTransportTypeAggregate }
}

/// A user-visible output device.
struct OutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    static func current() -> OutputDevice? {
        guard let id = try? AudioObjectID.defaultOutputDevice(), id.isValid,
              let uid = try? id.deviceUID() else { return nil }
        return OutputDevice(id: id, uid: uid, name: (try? id.deviceName()) ?? uid)
    }

    static func allOutputs() -> [OutputDevice] {
        let ids = (try? AudioObjectID.allDevices()) ?? []
        return ids.compactMap { id in
            guard id.outputChannelCount() > 0, !id.isAggregate,
                  let uid = try? id.deviceUID() else { return nil }
            return OutputDevice(id: id, uid: uid, name: (try? id.deviceName()) ?? uid)
        }
    }
}
