import SwiftUI

/// Interactive 10-Band Hi-Fi Equalizer, Sound Check Normalization & Stereo Width Sheet.
struct NEqualizerSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerEngine.self) private var player

    private let frequencies = EqualizerPreset.defaultFrequencies
    private let labels = EqualizerPreset.bandLabels

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    hiFiAudioCard
                    masterToggleCard
                    presetPicker
                    responseCurveCard
                    slidersCard
                    resetButton
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(ScreenBackground())
            .navigationTitle("Hi-Fi Audio & EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.accentColor)
                }
            }
        }
    }

    // MARK: - Apple-Music-Style Hi-Fi Engine Card

    private var hiFiAudioCard: some View {
        VStack(spacing: 14) {
            HStack {
                Label("Hi-Fi Audio Engine", systemImage: "hifispeaker.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.text)
                Spacer()
                Text("48 kHz · Soft Limiter")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.cyan.opacity(0.14), in: Capsule())
            }

            Toggle(isOn: Binding(
                get: { player.isSoundCheckEnabled },
                set: { player.isSoundCheckEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sound Check (Loudness Match)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                    Text("Levels quiet and loud songs seamlessly (-14 dBFS)")
                        .font(.caption)
                        .foregroundStyle(theme.text2)
                }
            }
            .tint(.cyan)

            Divider().overlay(theme.hairline)

            Toggle(isOn: Binding(
                get: { player.isHiFiLimiterEnabled },
                set: { player.isHiFiLimiterEnabled = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Studio Soft-Knee Limiter")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                    Text("Prevents clipping & bass distortion with automatic headroom")
                        .font(.caption)
                        .foregroundStyle(theme.text2)
                }
            }
            .tint(theme.accentColor)

            Divider().overlay(theme.hairline)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Stereo Width")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                    Spacer()
                    Text(String(format: "%.0f%%", player.stereoWidth * 100))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(theme.accentColor)
                }
                Slider(
                    value: Binding(
                        get: { Double(player.stereoWidth) },
                        set: { player.stereoWidth = Float($0) }
                    ),
                    in: 1.0...1.35,
                    step: 0.05
                )
                .tint(theme.accentColor)
                Text("Subtle spaciousness for headphones & car audio (100% = pure original)")
                    .font(.caption2)
                    .foregroundStyle(theme.text3)
            }
        }
        .padding(16)
        .nocturneGlassCard(theme)
    }

    // MARK: - Master EQ Toggle

    private var masterToggleCard: some View {
        HStack {
            Image(systemName: "slider.vertical.3")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(player.isEqualizerEnabled ? theme.accentColor : theme.text2)
                .frame(width: 34, height: 34)
                .background(Circle().fill(player.isEqualizerEnabled ? theme.accentColor.opacity(0.18) : theme.elev))

            VStack(alignment: .leading, spacing: 2) {
                Text("10-Band Equalizer")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text(player.isEqualizerEnabled ? player.equalizerPreset.rawValue : "Pure Flat Bypass")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { player.isEqualizerEnabled },
                set: { player.setEqualizerEnabled($0) }
            ))
            .labelsHidden()
            .tint(theme.accentColor)
        }
        .padding(16)
        .nocturneGlassCard(theme)
    }

    // MARK: - Presets Carousel

    private var presetPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PRESETS")
                .font(.system(size: 12, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(theme.text2)
                .padding(.leading, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(EqualizerPreset.allCases, id: \.self) { preset in
                        let isSelected = player.equalizerPreset == preset
                        Button {
                            if !player.isEqualizerEnabled { player.setEqualizerEnabled(true) }
                            player.setEqualizerPreset(preset)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            HStack(spacing: 6) {
                                if isSelected && player.isEqualizerEnabled {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                Text(preset.rawValue)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            }
                            .foregroundStyle(isSelected ? theme.accentText : theme.text)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(isSelected ? theme.accentColor : theme.elev))
                            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : theme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    // MARK: - Live Response Curve

    private var responseCurveCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("FREQUENCY RESPONSE")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(theme.text2)
                Spacer()
                Text("±12 dB · Auto Headroom")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.text2.opacity(0.85))
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let midY = h / 2.0
                let gains = player.equalizerGains
                let count = frequencies.count

                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 0))
                        p.addLine(to: CGPoint(x: w, y: 0))
                        p.move(to: CGPoint(x: 0, y: midY))
                        p.addLine(to: CGPoint(x: w, y: midY))
                        p.move(to: CGPoint(x: 0, y: h))
                        p.addLine(to: CGPoint(x: w, y: h))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                    .foregroundStyle(theme.hairline)

                    let points = (0..<count).map { i -> CGPoint in
                        let x = w * (CGFloat(i) + 0.5) / CGFloat(count)
                        let gain = CGFloat(gains.indices.contains(i) ? gains[i] : 0)
                        let y = midY - (gain / 12.0) * (midY - 8)
                        return CGPoint(x: x, y: y)
                    }

                    Path { p in
                        guard !points.isEmpty else { return }
                        p.move(to: CGPoint(x: 0, y: points[0].y))
                        p.addLine(to: points[0])
                        for i in 0..<(points.count - 1) {
                            let p0 = points[i]
                            let p1 = points[i + 1]
                            let c1 = CGPoint(x: (p0.x + p1.x) / 2, y: p0.y)
                            let c2 = CGPoint(x: (p0.x + p1.x) / 2, y: p1.y)
                            p.addCurve(to: p1, control1: c1, control2: c2)
                        }
                        p.addLine(to: CGPoint(x: w, y: points.last?.y ?? midY))
                    }
                    .stroke(
                        player.isEqualizerEnabled ? theme.accentColor : theme.text2.opacity(0.45),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                    )

                    ForEach(0..<points.count, id: \.self) { i in
                        Circle()
                            .fill(player.isEqualizerEnabled ? theme.accentColor : theme.text2)
                            .frame(width: 6, height: 6)
                            .position(points[i])
                    }
                }
            }
            .frame(height: 86)
            .padding(.top, 4)
        }
        .padding(14)
        .nocturneGlassCard(theme)
        .opacity(player.isEqualizerEnabled ? 1.0 : 0.5)
    }

    // MARK: - 10-Band Vertical Sliders

    private var slidersCard: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(0..<frequencies.count, id: \.self) { i in
                    let gain = player.equalizerGains.indices.contains(i) ? player.equalizerGains[i] : 0
                    BandSliderColumn(
                        band: EqualizerBand(id: i, frequency: frequencies[i], label: labels[i], gain: gain),
                        gain: gain,
                        accentColor: theme.accentColor,
                        disabled: !player.isEqualizerEnabled,
                        onChanged: { newGain in
                            player.setEqualizerGain(newGain, at: i)
                        }
                    )
                    .frame(width: 44)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
        }
        .nocturneGlassCard(theme)
        .opacity(player.isEqualizerEnabled ? 1.0 : 0.45)
    }

    // MARK: - Reset Button

    private var resetButton: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                player.resetEqualizer()
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 14, weight: .semibold))
                Text("Reset to Flat")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(theme.text2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(theme.elev)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!player.isEqualizerEnabled || player.equalizerPreset == .flat)
        .opacity(player.isEqualizerEnabled && player.equalizerPreset != .flat ? 1.0 : 0.4)
    }
}

// MARK: - Vertical Band Slider

private struct BandSliderColumn: View {
    let band: EqualizerBand
    let gain: Float
    let accentColor: Color
    let disabled: Bool
    let onChanged: (Float) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(gain > 0 ? String(format: "+%.0f", gain) : String(format: "%.0f", gain))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(abs(gain) > 0.2 ? accentColor : .secondary)

            GeometryReader { geo in
                let h = geo.size.height
                let midY = h / 2
                let thumbY = midY - CGFloat(gain / 12.0) * (midY - 10)

                ZStack {
                    Capsule()
                        .fill(Color.secondary.opacity(0.22))
                        .frame(width: 4, height: h)

                    let barTop = min(midY, thumbY)
                    let barH = max(2, abs(thumbY - midY))
                    Capsule()
                        .fill(accentColor)
                        .frame(width: 4, height: barH)
                        .position(x: geo.size.width / 2, y: barTop + barH / 2)

                    Circle()
                        .fill(Color.white)
                        .shadow(color: accentColor.opacity(0.4), radius: 3)
                        .frame(width: 18, height: 18)
                        .position(x: geo.size.width / 2, y: thumbY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !disabled else { return }
                            let clampedY = max(10, min(h - 10, value.location.y))
                            let ratio = Float((midY - clampedY) / (midY - 10))
                            let db = max(-12.0, min(12.0, (ratio * 12.0 * 2).rounded() / 2))
                            onChanged(db)
                        }
                )
            }
            .frame(height: 150)

            Text(band.label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}
