import EQCore
import SwiftUI

/// One vertical gain slider. Double-click resets to 0 dB, clicking the
/// frequency label opens the parametric editor (frequency, Q, filter type).
struct BandSliderView: View {
    @EnvironmentObject private var eq: EqualizerController
    let band: EQBand
    @State private var editing = false

    var body: some View {
        VStack(spacing: 4) {
            Text(band.type.usesGain ? String(format: "%+.0f", band.gain) : "–")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

            VerticalSlider(value: Binding(get: { band.gain }, set: { eq.setGain($0, forBand: band.id) }),
                           range: EQLimits.gainRange)
                .disabled(!band.type.usesGain)
                .onTapGesture(count: 2) { eq.setGain(0, forBand: band.id) }

            Button(Self.formatFrequency(band.frequency)) { editing = true }
                .buttonStyle(.borderless)
                .font(.caption2.monospacedDigit())
                .popover(isPresented: $editing, arrowEdge: .bottom) {
                    BandEditor(band: band).environmentObject(eq).padding()
                }
                .help("Edit frequency, Q and filter type")
        }
    }

    static func formatFrequency(_ f: Double) -> String {
        f >= 1000 ? String(format: f.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0fk" : "%.1fk", f / 1000)
                  : String(format: "%.0f", f)
    }
}

/// Native-looking vertical slider (SwiftUI on macOS has no vertical Slider).
struct VerticalSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let y = height * (1 - fraction)
            ZStack(alignment: .top) {
                Capsule().fill(.quaternary).frame(width: 4)
                // Fill from the 0 dB line to the thumb.
                let zeroY = height * (1 - (0 - range.lowerBound) / (range.upperBound - range.lowerBound))
                Capsule().fill(Color.accentColor)
                    .frame(width: 4, height: abs(zeroY - y))
                    .offset(y: min(zeroY, y))
                Circle()
                    .fill(.white)
                    .shadow(radius: 1)
                    .frame(width: 14, height: 14)
                    .offset(y: y - 7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let f = 1 - min(max(drag.location.y / height, 0), 1)
                let raw = range.lowerBound + f * (range.upperBound - range.lowerBound)
                value = (raw * 2).rounded() / 2   // 0.5 dB steps
            })
        }
    }
}

/// Parametric controls for one band.
struct BandEditor: View {
    @EnvironmentObject private var eq: EqualizerController
    let band: EQBand

    var body: some View {
        // Read the live band so the editor stays in sync while dragging.
        let live = eq.current.bands.first { $0.id == band.id } ?? band
        Form {
            Picker("Type", selection: Binding(get: { live.type }, set: { eq.setType($0, forBand: band.id) })) {
                ForEach(FilterType.allCases) { Text($0.displayName).tag($0) }
            }
            LabeledContent("Frequency") {
                HStack {
                    Slider(value: Binding(get: { log10(live.frequency) },
                                          set: { eq.setFrequency(pow(10, $0), forBand: band.id) }),
                           in: log10(EQLimits.frequencyRange.lowerBound)...log10(EQLimits.frequencyRange.upperBound))
                    Text("\(Int(live.frequency)) Hz").monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
            LabeledContent("Q") {
                HStack {
                    Slider(value: Binding(get: { live.q }, set: { eq.setQ($0, forBand: band.id) }),
                           in: EQLimits.qRange)
                    Text(String(format: "%.2f", live.q)).monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
            if live.type.usesGain {
                LabeledContent("Gain") {
                    HStack {
                        Slider(value: Binding(get: { live.gain }, set: { eq.setGain($0, forBand: band.id) }),
                               in: EQLimits.gainRange)
                        Text(String(format: "%+.1f dB", live.gain)).monospacedDigit().frame(width: 70, alignment: .trailing)
                    }
                }
            }
        }
        .frame(width: 320)
    }
}
