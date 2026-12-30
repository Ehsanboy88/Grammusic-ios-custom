import SwiftUI
import UIKit

/// High-contrast driving mode screen for MIXTRAX:
/// - Extra-large touch targets for safe one-tap use
/// - Live BPM, transition status, and Hi-Fi / EQ preset pills
/// - Keeps iPhone screen awake while open (restores idle timer automatically on dismiss)
struct NMixtraxCarModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(PlayerEngine.self) private var player
    @Environment(MixtraxLibraryStore.self) private var library
    @Environment(MixtraxAudioAnalyzer.self) private var analyzer

    private let quickPresets: [EqualizerPreset] = [.flat, .harmanCurve, .pioneerPunch, .jblSignature, .carBass, .vocalBooster]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.black,
                    (player.isMixtraxCrossfading ? Color.cyan : theme.accentColor).opacity(0.28),
                    Color.black
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.45), value: player.isMixtraxCrossfading)

            VStack(spacing: 22) {
                topBar
                Spacer(minLength: 4)
                artworkStage
                trackMeta
                progressSection
                giantControls
                quickEQStrip
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "car.fill")
                    .font(.headline)
                    .foregroundStyle(.cyan)
                Text("CAR MODE")
                    .font(.caption.weight(.black))
                    .tracking(1.4)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.12), in: Capsule())

            Spacer()

            if let track = player.current, let bpm = analyzer.bpm(for: track) {
                Text("\(bpm) BPM")
                    .font(.caption.weight(.black).monospacedDigit())
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.cyan.opacity(0.16), in: Capsule())
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Color.white.opacity(0.15), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private var artworkStage: some View {
        ZStack {
            if let track = player.current {
                TrackArtwork(track: track, size: 220, circle: false)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: (player.isMixtraxCrossfading ? Color.cyan : theme.accentColor).opacity(0.45), radius: 28)
            } else {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 220, height: 220)
                    .overlay {
                        Image(systemName: "waveform")
                            .font(.system(size: 64, weight: .light))
                            .foregroundStyle(.white.opacity(0.4))
                    }
            }
        }
    }

    private var trackMeta: some View {
        VStack(spacing: 6) {
            if let track = player.current {
                Text(library.displayTitle(for: track))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Text(library.displayArtist(for: track))
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                HStack(spacing: 10) {
                    if player.isMixtraxEnabled {
                        Label(player.mixtraxTransitionStyle.label, systemImage: player.mixtraxTransitionStyle.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.cyan)
                    }
                    if player.isHiFiLimiterEnabled {
                        Text("HI-FI")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.cyan, in: Capsule())
                    }
                    if player.isSoundCheckEnabled {
                        Text("SOUND CHECK")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .padding(.top, 2)
            } else {
                Text("No Track Playing")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private var progressSection: some View {
        VStack(spacing: 8) {
            ProgressView(value: min(1, max(0, player.duration > 0 ? player.currentTime / player.duration : 0)))
                .tint(.cyan)
                .scaleEffect(x: 1, y: 1.6, anchor: .center)
            HStack {
                Text(formatTime(player.currentTime))
                Spacer()
                if player.isMixtraxCrossfading {
                    Text("MIXING \(Int(player.mixtraxProgress * 100))%")
                        .foregroundStyle(.cyan)
                } else if let secs = player.mixtraxSecondsToMix {
                    Text("MIX IN \(formatTime(secs))")
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Text(formatTime(player.duration))
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var giantControls: some View {
        VStack(spacing: 18) {
            HStack(spacing: 22) {
                Button {
                    player.previous()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    player.togglePlayPause()
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 100, height: 100)
                        .background(
                            LinearGradient(colors: [.cyan, .white], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Circle()
                        )
                        .shadow(color: .cyan.opacity(0.45), radius: 20)
                }
                .buttonStyle(.plain)

                Button {
                    if player.isMixtraxEnabled { player.mixNow() } else { player.next() }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 78, height: 78)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if let track = player.current {
                HStack(spacing: 16) {
                    let liked = library.isLiked(track)
                    Button {
                        library.toggleLike(track)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Label(liked ? "Liked" : "Like", systemImage: liked ? "heart.fill" : "heart")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(liked ? .pink : .white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white.opacity(liked ? 0.2 : 0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.isShuffle.toggle()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Label(player.isShuffle ? "Shuffle On" : "Shuffle", systemImage: "shuffle")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(player.isShuffle ? .cyan : .white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white.opacity(player.isShuffle ? 0.2 : 0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var quickEQStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(quickPresets, id: \.self) { preset in
                    let active = player.isEqualizerEnabled && player.equalizerPreset == preset
                    Button {
                        player.setEqualizerEnabled(true)
                        player.setEqualizerPreset(preset)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text(preset.rawValue)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(active ? .black : .white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(active ? Color.cyan : Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
