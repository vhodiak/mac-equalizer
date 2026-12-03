import AppKit
import EQCore
import SwiftUI
import UniformTypeIdentifiers

/// The whole UI: one compact popover from the menu bar.
///
/// Layout, top to bottom:
///   header   – on/off switch, current output device
///   presets  – one menu to pick / save / delete
///   curve    – live frequency response behind the sliders
///   sliders  – 10 vertical gain sliders (click a label for frequency/Q/type)
///   footer   – preamp, reset, more options
struct EqualizerPanel: View {
    @EnvironmentObject private var eq: EqualizerController
    @State private var showingSave = false
    @State private var newPresetName = ""
    @State private var showingMore = false
    @State private var showingAutoEQ = false
    @State private var importError: String?

    var body: some View {
        // Dialogs are shown inline instead of as sheets. A sheet on the
        // menu bar window is a separate window: clicking inside it makes the
        // menu bar window lose focus and close, taking the sheet with it.
        Group {
            if showingAutoEQ {
                AutoEQBrowser { showingAutoEQ = false }
            } else if showingSave {
                savePresetSheet
            } else {
                mainContent
            }
        }
        .padding(14)
        .frame(width: 460)
        .onAppear { eq.refreshPermission() }
        .alert("Import failed", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private var mainContent: some View {
        VStack(spacing: 12) {
            header
            if eq.permission == .denied || eq.permission == .notDetermined {
                PermissionOnboardingView()
            } else if let error = eq.lastError {
                errorBanner(error)
            }
            presetRow
            ZStack {
                ResponseCurveView(preset: eq.current)
                    .opacity(eq.isEnabled ? 1 : 0.3)
                bandSliders
            }
            .frame(height: 190)
            footer
            if showingMore { moreOptions }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Equalizer").font(.headline)
                HStack(spacing: 8) {
                    Label(eq.activeDevice?.name ?? "No output", systemImage: "hifispeaker")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    devicePinButton
                }
            }
            Spacer()
            Toggle("", isOn: Binding(get: { eq.isEnabled }, set: { eq.isEnabled = $0 }))
                .toggleStyle(.switch)
                .labelsHidden()
                .help((eq.isEnabled ? "Turn equalizer off (bypass)" : "Turn equalizer on") + (eq.bypassShortcut.map { " – \($0)" } ?? ""))
        }
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Retry") { eq.restartEngine() }.controlSize(.small)
        }
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Presets

    private var presetRow: some View {
        HStack {
            Menu {
                Section("Built-in") {
                    ForEach(EQPreset.builtIns) { preset in
                        Button(preset.name) { eq.apply(preset) }
                    }
                }
                if !eq.settings.userPresets.isEmpty {
                    Section("My presets") {
                        ForEach(eq.settings.userPresets) { preset in
                            Button(preset.name) { eq.apply(preset) }
                        }
                    }
                }
                Divider()
                Button("Headphone profiles (AutoEQ)…") { showingAutoEQ = true }
                Button("Import preset…") { importPreset() }
                Button("Export current…") { exportPreset() }
                Divider()
                Button("Save current as…") {
                    newPresetName = eq.current.isBuiltIn ? "" : eq.current.name
                    showingSave = true
                }
                if !eq.current.isBuiltIn, !eq.isModified,
                   let preset = eq.settings.userPresets.first(where: { $0.id == eq.current.id }) {
                    Button("Delete “\(preset.name)”", role: .destructive) { eq.deletePreset(preset) }
                }
            } label: {
                Text(eq.isModified ? "\(eq.current.name) (edited)" : eq.current.name)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            HStack(spacing: 10) {
                Button { eq.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!eq.canUndo)
                    .help("Undo (⌘Z)")
                Button { eq.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!eq.canRedo)
                    .help("Redo (⇧⌘Z)")
                abButton
            }
            .buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var devicePinButton: some View {
        if let device = eq.activeDevice {
            let bound = eq.profilePresetName(for: device) == eq.current.name && !eq.isModified
            Button {
                eq.bindCurrentPresetToActiveDevice()
            } label: {
                Label(bound ? "Saved for this device" : "Use for this device",
                      systemImage: bound ? "checkmark.circle.fill" : "pin")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(eq.isModified)
            .fixedSize()
            .help(eq.isModified ? "Save the preset first" : "Auto-apply this preset when \(device.name) is the output")
        }
    }

    // MARK: Sliders

    private var bandSliders: some View {
        HStack(spacing: 0) {
            ForEach(eq.current.bands) { band in
                BandSliderView(band: band)
                    .frame(maxWidth: .infinity)
            }
        }
        .disabled(!eq.isEnabled)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Preamp").font(.caption).fixedSize()
            Slider(value: Binding(get: { eq.current.preamp }, set: { eq.setPreamp($0) }),
                   in: EQLimits.preampRange)
                .frame(width: 140)
            Text(String(format: "%+.1f dB", eq.current.preamp))
                .font(.caption.monospacedDigit())
                .frame(width: 56, alignment: .leading)
            Button("Auto") { eq.autoPreamp() }
                .controlSize(.small)
                .fixedSize()
                .help("Lower the preamp just enough to prevent clipping")
            Spacer()
            Button { eq.resetBands() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless)
                .help("Reset all bands to 0 dB")
            Button { withAnimation { showingMore.toggle() } } label: {
                Image(systemName: showingMore ? "chevron.up" : "ellipsis.circle")
            }
            .buttonStyle(.borderless)
            .help("More options")
        }
    }

    /// "A/B" when idle. While comparing: an A|B switch showing what you hear, and ✓ to keep it.
    @ViewBuilder private var abButton: some View {
        if let slot = eq.abSlot {
            HStack(spacing: 4) {
                Picker("Compare", selection: Binding(get: { slot }, set: { if $0 != slot { eq.toggleAB() } })) {
                    Text("A").tag("A")
                    Text("B").tag("B")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("Hearing \(slot). Switch to compare (⌘B)")
                Button { eq.endAB() } label: { Image(systemName: "checkmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Keep \(slot) and stop comparing")
            }
            // Hidden button keeps ⌘B working while comparing.
            .background(Button("") { eq.toggleAB() }.keyboardShortcut("b", modifiers: .command).hidden())
        } else {
            Button("A/B") { eq.toggleAB() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut("b", modifiers: .command)
                .help("Compare: copy the current setting to B, tweak it, then switch back and forth (⌘B)")
        }
    }

    private var moreOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Toggle("Switch presets automatically with output device",
                   isOn: Binding(get: { eq.followDeviceProfiles }, set: { eq.followDeviceProfiles = $0 }))
            if let shortcut = eq.bypassShortcut {
                Text("Turn the equalizer on/off from anywhere: \(shortcut)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle("Launch at login",
                   isOn: Binding(get: { eq.launchAtLogin }, set: { eq.launchAtLogin = $0 }))
            HStack {
                Spacer()
                Button("Quit Equalizer") { NSApp.terminate(nil) }
            }
        }
        .font(.callout)
    }

    private var savePresetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save preset").font(.headline)
            TextField("Name", text: $newPresetName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel") { showingSave = false }
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: Import / export

    private func importPreset() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Import preset"
        panel.message = "Choose an .eqpreset file or an AutoEQ ParametricEQ.txt"
        panel.allowedContentTypes = [UTType(filenameExtension: PresetFile.fileExtension) ?? .json, .json, .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                let name = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: " ParametricEQ", with: "")
                eq.addImported(try PresetFile.importPreset(from: data, suggestedName: name))
            } catch {
                importError = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func exportPreset() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "Export preset"
        panel.nameFieldStringValue = "\(eq.current.name).\(PresetFile.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: PresetFile.fileExtension) ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PresetFile.export(eq.current).write(to: url, options: .atomic)
        } catch {
            importError = error.localizedDescription
        }
    }

    private func save() {
        guard !newPresetName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        eq.saveCurrent(as: newPresetName)
        showingSave = false
    }
}
