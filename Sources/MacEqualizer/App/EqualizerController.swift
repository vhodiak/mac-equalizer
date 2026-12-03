import EQCore
import Foundation
import os
import ServiceManagement

/// Single source of truth for the UI. Owns the audio engine and persistence.
@MainActor
final class EqualizerController: ObservableObject {
    @Published private(set) var settings: EQSettings
    /// The preset currently being heard (may contain unsaved edits).
    @Published private(set) var current: EQPreset
    @Published private(set) var isModified = false
    @Published private(set) var activeDevice: OutputDevice?
    @Published private(set) var lastError: String?
    @Published private(set) var isRunning = false
    @Published private(set) var permission: AudioCapturePermission.Status = AudioCapturePermission.status
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// "A" or "B" while comparing, nil otherwise.
    @Published private(set) var abSlot: String?

    private let logger = Logger(subsystem: "com.macequalizer.app", category: "Controller")
    private let store = SettingsStore()
    private let processor = EQProcessor()
    private lazy var tap = SystemAudioTap(processor: processor)
    private let deviceMonitor = OutputDeviceMonitor()
    private var saveWorkItem: DispatchWorkItem?
    private var history = EditHistory<EQPreset>()
    private var ab = ABComparison<EQPreset>()
    private var bypassHotKey: GlobalHotKey?

    init() {
        let loaded = store.load()
        settings = loaded
        current = loaded.workingPreset ?? loaded.presetForDevice(uid: OutputDevice.current()?.uid)
        isModified = loaded.workingPreset != nil
        deviceMonitor.onChange = { [weak self] in
            Task { @MainActor in self?.outputDeviceChanged() }
        }
        restartEngine()
        bypassHotKey = GlobalHotKey(keyCode: GlobalHotKey.bypassKeyCode,
                                    modifiers: GlobalHotKey.bypassModifiers) { [weak self] in
            Task { @MainActor in self?.toggleEnabled() }
        }
    }

    // MARK: - Enable / bypass

    var bypassShortcut: String? { bypassHotKey == nil ? nil : GlobalHotKey.bypassDisplay }

    func toggleEnabled() { isEnabled.toggle() }

    var isEnabled: Bool {
        get { settings.isEnabled }
        set {
            settings.isEnabled = newValue
            pushToProcessor()
            scheduleSave()
        }
    }

    // MARK: - Editing

    func setGain(_ gain: Double, forBand id: UUID) {
        mutateBand(id) { $0.gain = gain.clamped(to: EQLimits.gainRange) }
    }

    func setFrequency(_ frequency: Double, forBand id: UUID) {
        mutateBand(id) { $0.frequency = frequency.clamped(to: EQLimits.frequencyRange) }
    }

    func setQ(_ q: Double, forBand id: UUID) {
        mutateBand(id) { $0.q = q.clamped(to: EQLimits.qRange) }
    }

    func setType(_ type: FilterType, forBand id: UUID) {
        mutateBand(id) { $0.type = type }
    }

    func setPreamp(_ preamp: Double) {
        recordUndo()
        current.preamp = preamp.clamped(to: EQLimits.preampRange)
        edited()
    }

    /// Sets preamp so the loudest point of the curve sits at 0 dB (prevents clipping).
    func autoPreamp() {
        setPreamp(min(0, -current.peakGainDB(sampleRate: tap.sampleRate)))
    }

    func resetBands() {
        recordUndo()
        history.breakCoalescing()
        for i in current.bands.indices { current.bands[i].gain = 0 }
        current.preamp = 0
        edited()
    }

    private func mutateBand(_ id: UUID, _ change: (inout EQBand) -> Void) {
        guard let index = current.bands.firstIndex(where: { $0.id == id }) else { return }
        recordUndo()
        change(&current.bands[index])
        edited()
    }

    private func edited() {
        isModified = true
        settings.workingPreset = current
        pushToProcessor()
        scheduleSave()
    }

    // MARK: - Presets

    func apply(_ preset: EQPreset) {
        guard preset != current else { return }
        history.breakCoalescing()
        recordUndo()
        history.breakCoalescing()
        setCurrent(preset)
    }

    /// Replaces what is playing without touching undo history.
    private func setCurrent(_ preset: EQPreset) {
        current = preset
        isModified = false
        settings.workingPreset = nil
        pushToProcessor()
        scheduleSave()
    }

    func saveCurrent(as name: String) {
        let saved = settings.saveUserPreset(current, name: name)
        setCurrent(saved)
    }

    // MARK: - Undo / redo

    private func recordUndo() {
        history.willChange(from: current)
        refreshHistoryFlags()
    }

    func undo() {
        guard let previous = history.undo(current: current) else { return }
        restore(previous)
    }

    func redo() {
        guard let next = history.redo(current: current) else { return }
        restore(next)
    }

    /// Restores a snapshot, keeping the "edited" marker accurate.
    private func restore(_ preset: EQPreset) {
        let saved = settings.preset(withID: preset.id)
        current = preset
        isModified = saved != preset
        settings.workingPreset = isModified ? preset : nil
        pushToProcessor()
        scheduleSave()
        refreshHistoryFlags()
    }

    private func refreshHistoryFlags() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    // MARK: - A/B comparison

    /// Flips between two settings. The first press copies the current one into B,
    /// so you can tweak B and flip back to hear the difference.
    func toggleAB() {
        let next = ab.toggle(current: current)
        restore(next)
        abSlot = ab.active.rawValue
    }

    /// Keeps what is playing and leaves A/B mode.
    func endAB() {
        ab.end()
        abSlot = nil
    }

    /// Stores an imported preset (file or AutoEQ), switches to it and optionally
    /// remembers it for the current output device.
    func addImported(_ preset: EQPreset, bindToActiveDevice: Bool = false) {
        let added = settings.addUserPreset(preset)
        apply(added)
        if bindToActiveDevice { bindCurrentPresetToActiveDevice() }
        scheduleSave()
    }

    func deletePreset(_ preset: EQPreset) {
        guard !preset.isBuiltIn else { return }
        settings.deleteUserPreset(id: preset.id)
        if current.id == preset.id { apply(settings.presetForDevice(uid: activeDevice?.uid)) }
        scheduleSave()
    }

    // MARK: - Device profiles

    var followDeviceProfiles: Bool {
        get { settings.followDeviceProfiles }
        set { settings.followDeviceProfiles = newValue; scheduleSave() }
    }

    /// Remembers the current preset for the active output device.
    func bindCurrentPresetToActiveDevice() {
        guard let uid = activeDevice?.uid, !isModified else { return }
        settings.deviceProfiles[uid] = current.id
        scheduleSave()
    }

    func profilePresetName(for device: OutputDevice) -> String? {
        settings.deviceProfiles[device.uid].flatMap { settings.preset(withID: $0)?.name }
    }

    // MARK: - Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                lastError = error.localizedDescription
            }
            objectWillChange.send()
        }
    }

    // MARK: - Engine

    private func outputDeviceChanged() {
        guard let device = OutputDevice.current(), device.uid != activeDevice?.uid else { return }
        if settings.followDeviceProfiles, !isModified, settings.deviceProfiles[device.uid] != nil {
            current = settings.presetForDevice(uid: device.uid)
        }
        restartEngine()
    }

    func restartEngine() {
        guard let device = OutputDevice.current() else {
            lastError = "No output device found"
            return
        }
        activeDevice = device

        // Never start the tap without permission: it would mute all system audio.
        permission = AudioCapturePermission.status
        logger.info("System audio permission: \(String(describing: self.permission), privacy: .public)")
        if permission == .denied || permission == .notDetermined {
            tap.stop()
            isRunning = false
            return
        }

        do {
            try tap.start(on: device)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            logger.error("Failed to start: \(error.localizedDescription, privacy: .public)")
        }
        isRunning = tap.isRunning
        pushToProcessor()
    }

    /// Asks for System Audio Recording access, or opens System Settings if it was denied.
    func requestPermission() {
        switch AudioCapturePermission.status {
        case .notDetermined:
            AudioCapturePermission.request { [weak self] _ in self?.refreshPermission() }
        case .denied:
            AudioCapturePermission.openSystemSettings()
        case .authorized, .unknown:
            refreshPermission()
        }
    }

    /// Re-checks permission (e.g. when the panel opens) and starts audio once granted.
    func refreshPermission() {
        permission = AudioCapturePermission.status
        if (permission == .authorized || permission == .unknown) && !isRunning {
            restartEngine()
        }
    }

    func shutdown() {
        tap.stop()
        saveNow()
    }

    private func pushToProcessor() {
        processor.update(preset: current, sampleRate: tap.sampleRate, bypass: !settings.isEnabled)
    }

    // MARK: - Persistence (debounced)

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.saveNow() }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    private func saveNow() {
        do { try store.save(settings) } catch { logger.error("Save failed: \(error.localizedDescription, privacy: .public)") }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
