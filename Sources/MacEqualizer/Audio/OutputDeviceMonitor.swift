import CoreAudio
import Foundation

/// Notifies when the default output device changes or devices are plugged/unplugged.
final class OutputDeviceMonitor {
    var onChange: (() -> Void)?

    private let queue = DispatchQueue.main
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init() {
        observe(kAudioHardwarePropertyDefaultOutputDevice)
        observe(kAudioHardwarePropertyDevices)
    }

    deinit {
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(.system, &address, queue, block)
        }
    }

    private func observe(_ selector: AudioObjectPropertySelector) {
        var address = AudioObjectPropertyAddress(selector)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.onChange?()
        }
        if AudioObjectAddPropertyListenerBlock(.system, &address, queue, block) == noErr {
            listeners.append((address, block))
        }
    }
}
