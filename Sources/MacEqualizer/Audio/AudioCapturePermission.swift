import AppKit
import Foundation

/// System Audio Recording permission (TCC service `kTCCServiceAudioCapture`).
///
/// macOS has no public API to query this permission. Without it a process tap
/// is still created but delivers silence, and because the tap mutes the
/// original audio the whole Mac would go quiet. So we check first, using the
/// TCC framework's preflight/request calls (the same approach as Apple-adjacent
/// sample code such as AudioCap). If those symbols are unavailable we report
/// `.unknown` and fall back to starting the engine, which shows the system prompt.
enum AudioCapturePermission {
    enum Status { case authorized, denied, notDetermined, unknown }

    private static let service = "kTCCServiceAudioCapture" as CFString

    private typealias PreflightFn = @convention(c) (CFString, CFDictionary?) -> Int
    // The block must be @escaping: TCC keeps it and calls it later, after the
    // prompt is answered. Without @escaping, Swift traps with "non-escaping
    // closure has escaped" as soon as TCC retains it.
    private typealias RequestFn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    private static let tcc: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        let preflight = unsafeBitCast(sym, to: PreflightFn.self)
        switch preflight(service, nil) {
        case 0: return .authorized
        case 1: return .denied
        case 2: return .notDetermined
        default: return .unknown
        }
    }

    /// Shows the system prompt (only works while not yet determined).
    static func request(completion: @escaping (Bool) -> Void) {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else {
            completion(false)
            return
        }
        let request = unsafeBitCast(sym, to: RequestFn.self)
        request(service, nil) { granted in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    /// Opens System Settings › Privacy & Security › Screen & System Audio Recording.
    static func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
        ]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}
