import MusicvisCore
import SwiftUI

struct SettingsPanelView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                toggleRow("Show album", isOn: binding(\.showAlbum))
                toggleRow("Show source text", isOn: binding(\.showNothingPlaying))

                HStack(spacing: 12) {
                    colorField("Color A", hex: binding(\.waveformColorStart))
                    colorField("Color B", hex: binding(\.waveformColorEnd))
                }

                sliderRow("Width \(Int(model.settings.waveformWidthPercent.rounded()))%", value: binding(\.waveformWidthPercent), range: 35...100, step: 1)
                sliderRow("Height \(Int(model.settings.waveformHeight.rounded()))px", value: binding(\.waveformHeight), range: 40...320, step: 5)
                sliderRow("Bands \(Int(model.settings.spectrumBucketCount.rounded()))", value: binding(\.spectrumBucketCount), range: 12...384, step: 1)
                sliderRow("Bass \(Int((model.settings.bassLevel * 100).rounded()))%", value: binding(\.bassLevel), range: 0.25...1.2, step: 0.01)
                sliderRow("Autoscale \(Int((model.settings.autoScaleStrength * 100).rounded()))%", value: binding(\.autoScaleStrength), range: 0...1, step: 0.01)
                sliderRow(String(format: "Autoscale cap %.2fx", model.settings.autoScaleMaxGain), value: binding(\.autoScaleMaxGain), range: 1...2.2, step: 0.05)
                sliderRow("Line \(Int(model.settings.lineWidth.rounded()))px", value: binding(\.lineWidth), range: 1...12, step: 1)
                sliderRow("Fill \(Int((model.settings.waveformFillOpacity * 100).rounded()))%", value: binding(\.waveformFillOpacity), range: 0...0.8, step: 0.02)
                sliderRow("Glow \(Int(model.settings.waveformGlow.rounded()))px", value: binding(\.waveformGlow), range: 0...44, step: 1)
                sliderRow(String(format: "Sensitivity %.1f", model.settings.sensitivity), value: binding(\.sensitivity), range: 0.2...4, step: 0.1)
                sliderRow("Smoothing \(Int((model.settings.smoothing * 100).rounded()))%", value: binding(\.smoothing), range: 0...0.95, step: 0.01)
                sliderRow(String(format: "Idle %.3f", model.settings.idleAmplitude), value: binding(\.idleAmplitude), range: 0...0.05, step: 0.001)
                sliderRow("Blur \(Int(model.settings.artworkBlur.rounded()))px", value: binding(\.artworkBlur), range: 0...90, step: 1)
                sliderRow("Backdrop \(Int((model.settings.artworkBrightness * 100).rounded()))%", value: binding(\.artworkBrightness), range: 0.15...1, step: 0.01)
                sliderRow("Overlay \(Int((model.settings.overlayOpacity * 100).rounded()))%", value: binding(\.overlayOpacity), range: 0...0.85, step: 0.01)

                VStack(spacing: 10) {
                    actionButton("Toggle Fullscreen (F)") { model.toggleFullscreen() }
                    actionButton(model.settings.alwaysOnTop ? "Always on Top: On" : "Toggle Always on Top") {
                        model.toggleAlwaysOnTop()
                    }
                    actionButton(model.settings.clickThrough ? "Click-through: On" : "Toggle Click-through") {
                        model.toggleClickThrough()
                    }
                    actionButton("Reload Audio") { model.restartAudioCapture() }
                    actionButton("Open System Audio Recording Settings") { model.openAudioCaptureSettings() }
                }
                .padding(.top, 2)
            }
            .padding(16)
        }
        .frame(width: 340)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255).opacity(0.88))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 24, x: 0, y: 12)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Text("Visual")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Button {
                model.isSettingsOpen = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("Close settings")
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in
                model.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.white)
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func colorField(_ label: String, hex: Binding<String>) -> some View {
        let colorBinding = Binding<Color>(
            get: { Color(hex: hex.wrappedValue) },
            set: { hex.wrappedValue = $0.toHexString() }
        )
        return VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.white)
            ColorPicker("", selection: colorBinding, supportsOpacity: false)
                .labelsHidden()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.92))
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }

    private func actionButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}
