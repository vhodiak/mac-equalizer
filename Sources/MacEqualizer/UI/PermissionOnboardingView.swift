import SwiftUI

/// Shown instead of a silent Mac when System Audio Recording isn't allowed yet.
struct PermissionOnboardingView: View {
    @EnvironmentObject private var eq: EqualizerController

    private var denied: Bool { eq.permission == .denied }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(denied ? "Allow access to system audio" : "One step to start",
                  systemImage: "waveform.badge.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text(denied
                 ? "Equalizer needs “System Audio Recording” to process sound. Turn on Equalizer in System Settings › Privacy & Security › Screen & System Audio Recording, then come back here."
                 : "To equalize everything you hear, macOS will ask to let Equalizer access system audio. Sound is processed locally and never recorded or sent anywhere.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if denied {
                    Button("Check again") { eq.refreshPermission() }
                }
                Button(denied ? "Open System Settings" : "Allow access") { eq.requestPermission() }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}
