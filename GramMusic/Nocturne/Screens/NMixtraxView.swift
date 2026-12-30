import SwiftUI

/// Screen 2: Pioneer MIXTRAX-style non-stop seamless mix deck & transition console.
/// Blends tracks continuously with an equal-power dual-deck crossfade, optional short-mix
/// highlight windows (60s / 90s / Full), intro trimming, and live countdown cueing.
struct NMixtraxView: View {
    @Environment(\.theme) private var theme
    @Environment(PlayerEngine.self) private var player
    @Environment(BotSyncService.self) private var botSync
    @Environment(TelegramService.self) private var telegram

    var onOpenChannels: () -> Void = {}

    private var isDeviceOffline: Bool {
        botSync.isConnected ? botSync.isOffline : telegram.isOfflineStable
    }

    private func isTrackSavedOffline(_ track: AudioTrack) -> Bool {
        if track.isBotTrack { return botSync.isDownloaded(track) }
        return telegram.isAvailableOffline(track)
    }

    private var pendingBotQueueTracks: [AudioTrack] {
        player.entries.map(\.track).filter { $0.isBotTrack && !botSync.isDownloaded($0) }
    }

    private let fadeChoices: [Double] = [4, 8, 12, 16]
    private let sleepChoices: [Int] = [0, 15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            ZStack {
                ambientBackdrop

                ScrollView {
                    VStack(spacing: 20) {
                        headerRow
                        deckStage
                        transportRow
                        consoleCard

                        if !player.entries.isEmpty {
                            queueSection
                        } else {
                            emptyDeckCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("MIXTRAX")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Ambient Pioneer Glow

    private var ambientBackdrop: some View {
        ZStack {
            ScreenBackground()
            RadialGradient(
                colors: [
                    (player.isMixtraxCrossfading ? Color.cyan : theme.accentColor).opacity(player.isMixtraxEnabled ? 0.24 : 0.08),
                    Color.clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: player.isMixtraxCrossfading)
            .animation(.easeInOut(duration: 0.4), value: player.isMixtraxEnabled)
        }
    }

    // MARK: - Header Status

    private var headerRow: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 9, height: 9)
                Text(statusBadgeText)
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(player.isMixtraxEnabled ? theme.text : theme.text2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(theme.elev, in: Capsule())
            .overlay(Capsule().stroke(statusDotColor.opacity(0.45), lineWidth: 1))

            Spacer()

            Toggle(isOn: Binding(
                get: { player.isMixtraxEnabled },
                set: { player.isMixtraxEnabled = $0 }
            )) {
                Text("Non-Stop")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.text)
            }
            .toggleStyle(.switch)
            .tint(.cyan)
            .fixedSize()
        }
    }

    private var statusDotColor: Color {
        if !player.isMixtraxEnabled { return theme.text3 }
        if player.isMixtraxCrossfading { return .cyan }
        if isDeviceOffline { return .orange }
        return .green
    }

    private var statusBadgeText: String {
        if !player.isMixtraxEnabled { return "MIXTRAX OFF" }
        if player.isMixtraxCrossfading {
            return "CROSSFADING \(Int(player.mixtraxProgress * 100))%"
        }
        if let secs = player.mixtraxSecondsToMix, player.current != nil {
            return (isDeviceOffline ? "OFFLINE · MIX IN " : "NEXT MIX IN ") + formatTime(secs)
        }
        if isDeviceOffline {
            return "OFFLINE READY"
        }
        return "NON-STOP READY"
    }

    // MARK: - Dual-Deck Visual Stage

    private var deckStage: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(theme.hairline.opacity(0.6), lineWidth: 8)
                    .frame(width: 242, height: 242)

                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(1, ringProgress))))
                    .stroke(
                        AngularGradient(
                            colors: [.cyan, theme.accentColor, .purple, .cyan],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 8, lineCap: .round)
                    )
                    .frame(width: 242, height: 242)
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.15), value: ringProgress)

                if let track = player.current {
                    TrackArtwork(track: track, size: 210, circle: true)
                        .shadow(color: (player.isMixtraxCrossfading ? Color.cyan : theme.accentColor).opacity(0.35), radius: 22)
                } else {
                    Circle()
                        .fill(theme.elev2)
                        .frame(width: 210, height: 210)
                        .overlay {
                            Image(systemName: "waveform")
                                .font(.system(size: 56, weight: .light))
                                .foregroundStyle(theme.text3)
                        }
                }
            }
            .padding(.top, 4)

            VStack(spacing: 4) {
                Text(player.current?.displayTitle ?? "Ready for Non-Stop Mix")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                Text(player.current?.displaySubtitle ?? "Pick channels in the first tab to start MIXTRAX")
                    .font(.subheadline)
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }

            if player.current != nil {
                VStack(spacing: 6) {
                    ProgressView(value: min(1, max(0, player.duration > 0 ? player.currentTime / player.duration : 0)))
                        .tint(player.isMixtraxCrossfading ? .cyan : theme.accentColor)
                    HStack {
                        Text(formatTime(player.currentTime))
                        Spacer()
                        Text(player.contextName ?? player.mixtraxLength.label)
                            .fontWeight(.medium)
                        Spacer()
                        Text(formatTime(player.duration))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.text2)
                }
                .padding(.horizontal, 4)
            }

            if let incoming = player.mixtraxIncomingTrack ?? player.mixtraxNextTrack {
                upNextCueCard(incoming, blending: player.isMixtraxCrossfading)
            }
        }
        .padding(18)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(player.isMixtraxCrossfading ? Color.cyan.opacity(0.6) : theme.hairline, lineWidth: 1)
        )
    }

    private var ringProgress: Double {
        if player.isMixtraxCrossfading { return player.mixtraxProgress }
        guard player.duration > 0 else { return 0 }
        return player.currentTime / player.duration
    }

    private func upNextCueCard(_ track: AudioTrack, blending: Bool) -> some View {
        HStack(spacing: 12) {
            TrackArtwork(track: track, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(blending ? "BLENDING IN NOW" : "UP NEXT IN MIX")
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(blending ? .cyan : theme.accentColor)
                Text(track.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(track.displaySubtitle)
                    .font(.caption)
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }
            Spacer()
            if blending {
                Text("\(Int(player.mixtraxProgress * 100))%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.cyan)
            }
        }
        .padding(10)
        .background(
            (blending ? Color.cyan : theme.accentColor).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    // MARK: - Transport

    private var transportRow: some View {
        HStack(spacing: 18) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .frame(width: 54, height: 54)
                    .background(theme.elev, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 74, height: 74)
                    .background(
                        LinearGradient(
                            colors: [theme.accentColor, Color(red: 0.0, green: 0.78, blue: 0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Circle()
                    )
                    .shadow(color: theme.accentColor.opacity(0.4), radius: 16, y: 6)
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)

            Button {
                player.mixNow()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 18, weight: .bold))
                    Text("MIX")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                }
                .foregroundStyle(player.isMixtraxCrossfading ? .black : .cyan)
                .frame(width: 54, height: 54)
                .background(player.isMixtraxCrossfading ? Color.cyan : theme.elev, in: Circle())
                .overlay(Circle().stroke(Color.cyan.opacity(0.55), lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            .disabled(player.entries.count < 2)
            .accessibilityLabel("Mix seamlessly into next track now")
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - MIXTRAX Settings Console

    private var consoleCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("MIXTRAX Console")
                .font(.headline)
                .foregroundStyle(theme.text)

            VStack(alignment: .leading, spacing: 8) {
                Text("Play Length per Track")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.text2)
                HStack(spacing: 8) {
                    ForEach(PlayerEngine.MixtraxLength.allCases) { option in
                        let active = player.mixtraxLength == option
                        Button {
                            player.mixtraxLength = option
                        } label: {
                            Text(option.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(active ? .black : theme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(active ? Color.cyan : theme.elev2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Crossfade Blend")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.text2)
                HStack(spacing: 8) {
                    ForEach(fadeChoices, id: \.self) { secs in
                        let active = abs(player.mixtraxCrossfadeSeconds - secs) < 0.5
                        Button {
                            player.mixtraxCrossfadeSeconds = secs
                        } label: {
                            Text("\(Int(secs))s")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(active ? .white : theme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(active ? theme.accentColor : theme.elev2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(theme.hairline)

            Toggle(isOn: Binding(
                get: { player.mixtraxSkipIntro },
                set: { player.mixtraxSkipIntro = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skip Quiet Intros & Outros")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.text)
                    Text("Keeps energy continuous with no dead air")
                        .font(.caption)
                        .foregroundStyle(theme.text2)
                }
            }
            .tint(.cyan)

            Toggle(isOn: Binding(
                get: { player.isShuffle },
                set: { player.isShuffle = $0 }
            )) {
                Text("Shuffle Mix Order")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.text)
            }
            .tint(theme.accentColor)

            Divider().overlay(theme.hairline)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Sleep Timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.text2)
                    Spacer()
                    if let left = player.sleepTimerSecondsLeft {
                        Text("Fades out in \(formatTime(Double(left)))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.cyan)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(sleepChoices, id: \.self) { mins in
                        let active = player.selectedSleepMinutes == mins
                        Button {
                            player.setSleepTimer(minutes: mins)
                        } label: {
                            Text(mins == 0 ? "Off" : "\(mins)m")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(active ? .white : theme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(active ? theme.accentColor : theme.elev2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(theme.hairline, lineWidth: 0.75)
        )
    }

    // MARK: - Queue Section

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Mix Queue")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Spacer()
                if botSync.isConnected && !botSync.isOffline && !pendingBotQueueTracks.isEmpty {
                    Button {
                        if botSync.isDownloadingAll {
                            botSync.cancelDownloads()
                        } else {
                            Task { await botSync.saveOffline(tracks: pendingBotQueueTracks) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if botSync.isDownloadingAll {
                                ProgressView().controlSize(.mini)
                                Text("Stop \(botSync.downloadAllProgress)")
                            } else {
                                Image(systemName: "arrow.down.circle")
                                Text("Save \(pendingBotQueueTracks.count) Offline")
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(botSync.isDownloadingAll ? .orange : .cyan)
                    }
                    .buttonStyle(.plain)
                } else {
                    let offlineReady = player.entries.filter { isTrackSavedOffline($0.track) }.count
                    Text("\(offlineReady)/\(player.entries.count) offline")
                        .font(.caption)
                        .foregroundStyle(offlineReady == player.entries.count && offlineReady > 0 ? .green : theme.text2)
                }
            }

            LazyVStack(spacing: 8) {
                ForEach(Array(player.entries.enumerated()), id: \.element.id) { index, entry in
                    let isCurrent = index == player.currentIndex
                    Button {
                        player.jump(to: index)
                    } label: {
                        HStack(spacing: 12) {
                            TrackArtwork(track: entry.track, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.track.displayTitle)
                                    .font(.subheadline.weight(isCurrent ? .bold : .medium))
                                    .foregroundStyle(isCurrent ? .cyan : theme.text)
                                    .lineLimit(1)
                                Text(entry.track.displaySubtitle)
                                    .font(.caption)
                                    .foregroundStyle(theme.text2)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isCurrent {
                                Image(systemName: "waveform")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.cyan)
                            } else if isTrackSavedOffline(entry.track) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                Text(formatTime(Double(entry.track.duration)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.text3)
                            } else if isDeviceOffline {
                                Image(systemName: "wifi.slash")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text(formatTime(Double(entry.track.duration)))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.text3)
                            }
                        }
                        .padding(10)
                        .background(
                            isCurrent ? Color.cyan.opacity(0.10) : theme.elev,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if entry.track.isBotTrack {
                            if !botSync.isDownloaded(entry.track) && !botSync.isOffline {
                                Button {
                                    Task { _ = try? await botSync.localFile(for: entry.track) }
                                } label: {
                                    Label("Save Offline", systemImage: "arrow.down.circle")
                                }
                            } else if botSync.isDownloaded(entry.track) && !entry.track.remoteUniqueId.hasPrefix("bot:local:") {
                                Button {
                                    botSync.deleteLocalCopy(for: entry.track)
                                } label: {
                                    Label("Remove Offline Copy", systemImage: "arrow.down.circle.badge.xmark")
                                }
                            }
                            Button(role: .destructive) {
                                botSync.deleteTrack(entry.track)
                            } label: {
                                Label("Delete Track", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private var emptyDeckCard: some View {
        VStack(spacing: 12) {
            Text(isDeviceOffline ? "Offline MIXTRAX" : "No mix loaded yet")
                .font(.headline)
                .foregroundStyle(theme.text)
            Text(isDeviceOffline
                 ? "Start a seamless non-stop mix using songs already downloaded on this iPhone."
                 : "Choose one or more Telegram channels on the Channels tab and hit Start MIXTRAX.")
                .font(.footnote)
                .foregroundStyle(theme.text2)
                .multilineTextAlignment(.center)
            if botSync.isConnected && !botSync.downloadedTracks.isEmpty {
                Button {
                    player.startMixtrax(tracks: botSync.downloadedTracks, context: "Offline MIXTRAX", shuffle: player.isShuffle)
                } label: {
                    Label("Play \(botSync.downloadedTracks.count) Offline Tracks", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 11)
                        .background(Color.green, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button {
                onOpenChannels()
            } label: {
                Text("Go to Channels")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(theme.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
