import SwiftUI

/// Screen 2: Pioneer MIXTRAX-style non-stop seamless mix deck & studio console.
/// Features dual-deck DJ transitions (Crossfade, Echo Out, Filter Sweep, Vinyl Brake, Cut),
/// real BPM analysis & harmonic ordering, 10-band Hi-Fi EQ & Sound Check normalization,
/// Car Mode, offline-cached synced lyrics, favorites, playlists, sorting, and tag editing.
struct NMixtraxView: View {
    @Environment(\.theme) private var theme
    @Environment(PlayerEngine.self) private var player
    @Environment(BotSyncService.self) private var botSync
    @Environment(TelegramService.self) private var telegram
    @Environment(MixtraxLibraryStore.self) private var library
    @Environment(MixtraxAudioAnalyzer.self) private var analyzer
    @Environment(MixtraxLyricsService.self) private var lyrics

    var onOpenChannels: () -> Void = {}

    @State private var showCarMode = false
    @State private var showEQSheet = false
    @State private var showLyricsSheet = false
    @State private var editingTrack: AudioTrack?
    @State private var editTitle = ""
    @State private var editArtist = ""
    @State private var newPlaylistTrack: AudioTrack?
    @State private var newPlaylistName = ""
    @State private var showNewPlaylistAlert = false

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
                    VStack(spacing: 18) {
                        headerRow
                        quickToolsRow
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
            .fullScreenCover(isPresented: $showCarMode) {
                NMixtraxCarModeView()
            }
            .sheet(isPresented: $showEQSheet) {
                NEqualizerSheet()
            }
            .sheet(isPresented: $showLyricsSheet) {
                NMixtraxLyricsSheet(isOffline: isDeviceOffline)
            }
            .sheet(item: $editingTrack) { track in
                editMetadataSheet(for: track)
            }
            .alert("New Playlist", isPresented: $showNewPlaylistAlert) {
                TextField("Playlist name", text: $newPlaylistName)
                Button("Create") {
                    let initial = newPlaylistTrack.map { [$0.remoteUniqueId] } ?? []
                    library.createPlaylist(name: newPlaylistName, initialTrackIds: initial)
                    newPlaylistName = ""
                    newPlaylistTrack = nil
                }
                Button("Cancel", role: .cancel) {
                    newPlaylistName = ""
                    newPlaylistTrack = nil
                }
            } message: {
                Text("Organize tracks into a custom offline mix.")
            }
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

    // MARK: - Header Status & Quick Action Bar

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

    private var quickToolsRow: some View {
        HStack(spacing: 10) {
            Button {
                showCarMode = true
            } label: {
                Label("Car Mode", systemImage: "car.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.cyan.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                showEQSheet = true
            } label: {
                Label(player.isEqualizerEnabled ? player.equalizerPreset.rawValue : "Hi-Fi EQ", systemImage: "slider.vertical.3")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(player.isEqualizerEnabled ? .cyan : theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(theme.elev, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(player.isEqualizerEnabled ? Color.cyan.opacity(0.55) : theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                showLyricsSheet = true
            } label: {
                Label("Lyrics", systemImage: "quote.bubble")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(theme.elev, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)
            .opacity(player.current == nil ? 0.5 : 1.0)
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
            return "\(player.mixtraxTransitionStyle.label.uppercased()) \(Int(player.mixtraxProgress * 100))%"
        }
        if let secs = player.mixtraxSecondsToMix, player.current != nil {
            return (isDeviceOffline ? "OFFLINE · MIX IN " : "NEXT MIX IN ") + formatTime(secs)
        }
        if isDeviceOffline { return "OFFLINE READY" }
        return "NON-STOP READY"
    }

    // MARK: - Dual-Deck Visual Stage

    private var deckStage: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(theme.hairline.opacity(0.6), lineWidth: 8)
                    .frame(width: 236, height: 236)

                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(1, ringProgress))))
                    .stroke(
                        AngularGradient(
                            colors: [.cyan, theme.accentColor, .purple, .cyan],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 8, lineCap: .round)
                    )
                    .frame(width: 236, height: 236)
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.15), value: ringProgress)

                if let track = player.current {
                    TrackArtwork(track: track, size: 204, circle: true)
                        .shadow(color: (player.isMixtraxCrossfading ? Color.cyan : theme.accentColor).opacity(0.35), radius: 22)
                } else {
                    Circle()
                        .fill(theme.elev2)
                        .frame(width: 204, height: 204)
                        .overlay {
                            Image(systemName: "waveform")
                                .font(.system(size: 54, weight: .light))
                                .foregroundStyle(theme.text3)
                        }
                }
            }
            .padding(.top, 2)

            VStack(spacing: 4) {
                if let track = player.current {
                    HStack(spacing: 8) {
                        Text(library.displayTitle(for: track))
                            .font(.title3.weight(.bold))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        Button {
                            library.toggleLike(track)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(library.isLiked(track) ? .pink : theme.text3)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(library.displayArtist(for: track))
                        .font(.subheadline)
                        .foregroundStyle(theme.text2)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        if let bpm = analyzer.bpm(for: track) {
                            Text("\(bpm) BPM")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.cyan.opacity(0.14), in: Capsule())
                        }
                        if player.isHiFiLimiterEnabled {
                            Text("HI-FI")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                        if player.isSoundCheckEnabled, let norm = analyzer.analysis(for: track)?.normalizationGainDB, abs(norm) > 0.3 {
                            Text(String(format: "SC %+.1fdB", norm))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(theme.text2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.elev2, in: Capsule())
                        }
                    }
                    .padding(.top, 2)
                } else {
                    Text("Ready for Non-Stop Mix")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(theme.text)
                    Text("Pick channels or import files to start MIXTRAX")
                        .font(.subheadline)
                        .foregroundStyle(theme.text2)
                }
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
                Text(blending ? "BLENDING IN · \(player.mixtraxTransitionStyle.label.uppercased())" : "UP NEXT IN MIX")
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(blending ? .cyan : theme.accentColor)
                Text(library.displayTitle(for: track))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(library.displayArtist(for: track))
                    .font(.caption)
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }
            Spacer()
            if let bpm = analyzer.bpm(for: track), !blending {
                Text("\(bpm)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.cyan.opacity(0.14), in: Capsule())
            } else if blending {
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
                    Image(systemName: player.mixtraxTransitionStyle.icon)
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
            HStack {
                Text("MIXTRAX Console")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Spacer()
                if botSync.isConnected && !botSync.downloadedTracks.isEmpty {
                    Button {
                        if analyzer.isAnalyzing {
                            analyzer.cancelAnalysis()
                        } else {
                            analyzer.analyzeMissing(tracks: botSync.downloadedTracks) { track in
                                botSync.existingAudioURL(forUniqueId: track.remoteUniqueId)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if analyzer.isAnalyzing {
                                ProgressView().controlSize(.mini)
                                Text(analyzer.progressText ?? "Analyzing…")
                            } else {
                                Image(systemName: "metronome")
                                Text("Analyze BPM")
                            }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.cyan.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Transition Style Selector
            VStack(alignment: .leading, spacing: 8) {
                Text("DJ Transition Style")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.text2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MixtraxTransitionStyle.allCases) { style in
                            let active = player.mixtraxTransitionStyle == style
                            Button {
                                player.mixtraxTransitionStyle = style
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                Label(style.label, systemImage: style.icon)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(active ? .black : theme.text)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(active ? Color.cyan : theme.elev2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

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
                get: { player.mixtraxAutoBPMOrder },
                set: { player.mixtraxAutoBPMOrder = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smart BPM Matching Order")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(theme.text)
                    Text("Arranges tracks with similar tempo side by side")
                        .font(.caption)
                        .foregroundStyle(theme.text2)
                }
            }
            .tint(.cyan)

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
            HStack(spacing: 8) {
                Text("Mix Queue")
                    .font(.headline)
                    .foregroundStyle(theme.text)

                Menu {
                    ForEach(MixtraxSortOrder.allCases) { order in
                        Button {
                            library.sortOrder = order
                            let sorted = library.sort(player.entries.map(\.track), analyzer: analyzer)
                            player.startMixtrax(tracks: sorted, context: player.contextName, shuffle: false)
                        } label: {
                            HStack {
                                Text(order.label)
                                if library.sortOrder == order { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    Label(library.sortOrder.label, systemImage: "arrow.up.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(theme.elev, in: Capsule())
                }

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
                                Text("Save \(pendingBotQueueTracks.count)")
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
                    let track = entry.track
                    Button {
                        player.jump(to: index)
                    } label: {
                        HStack(spacing: 10) {
                            TrackArtwork(track: track, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(library.displayTitle(for: track))
                                    .font(.subheadline.weight(isCurrent ? .bold : .medium))
                                    .foregroundStyle(isCurrent ? .cyan : theme.text)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(library.displayArtist(for: track))
                                        .font(.caption)
                                        .foregroundStyle(theme.text2)
                                        .lineLimit(1)
                                    if let bpm = analyzer.bpm(for: track) {
                                        Text("\(bpm) BPM")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.cyan)
                                    }
                                }
                            }
                            Spacer()

                            Button {
                                library.toggleLike(track)
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                Image(systemName: library.isLiked(track) ? "heart.fill" : "heart")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(library.isLiked(track) ? .pink : theme.text3)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)

                            if isCurrent {
                                Image(systemName: "waveform")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.cyan)
                            } else if isTrackSavedOffline(track) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else if isDeviceOffline {
                                Image(systemName: "wifi.slash")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text(formatTime(Double(track.duration)))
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
                        Button {
                            library.toggleLike(track)
                        } label: {
                            Label(library.isLiked(track) ? "Remove Favorite" : "Add to Favorites", systemImage: library.isLiked(track) ? "heart.slash" : "heart")
                        }

                        Menu("Add to Playlist") {
                            ForEach(library.playlists) { pl in
                                Button(pl.name) {
                                    library.addTrack(track, toPlaylist: pl.id)
                                }
                            }
                            Divider()
                            Button {
                                newPlaylistTrack = track
                                newPlaylistName = ""
                                showNewPlaylistAlert = true
                            } label: {
                                Label("New Playlist…", systemImage: "plus")
                            }
                        }

                        Button {
                            editTitle = library.displayTitle(for: track)
                            editArtist = library.displayArtist(for: track)
                            editingTrack = track
                        } label: {
                            Label("Edit Title / Artist", systemImage: "pencil")
                        }

                        if track.isBotTrack {
                            if !botSync.isDownloaded(track) && !botSync.isOffline {
                                Button {
                                    Task { _ = try? await botSync.localFile(for: track) }
                                } label: {
                                    Label("Save Offline", systemImage: "arrow.down.circle")
                                }
                            } else if botSync.isDownloaded(track) && !track.remoteUniqueId.hasPrefix("bot:local:") {
                                Button {
                                    botSync.deleteLocalCopy(for: track)
                                } label: {
                                    Label("Remove Offline Copy", systemImage: "arrow.down.circle.badge.xmark")
                                }
                            }
                            Button(role: .destructive) {
                                botSync.deleteTrack(track)
                            } label: {
                                Label("Delete Track", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func editMetadataSheet(for track: AudioTrack) -> some View {
        NavigationStack {
            Form {
                Section("Display Name") {
                    TextField("Track title", text: $editTitle)
                    TextField("Artist", text: $editArtist)
                }
                Section {
                    Button("Auto-Clean Tags") {
                        editTitle = MixtraxLibraryStore.autoCleanString(editTitle)
                        editArtist = MixtraxLibraryStore.autoCleanString(editArtist)
                    }
                } footer: {
                    Text("Removes @channel handles, 320kbps tags, underscores, and file extensions.")
                }
            }
            .navigationTitle("Edit Track Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editingTrack = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.updateMetadata(for: track, title: editTitle, artist: editArtist)
                        editingTrack = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var emptyDeckCard: some View {
        VStack(spacing: 12) {
            Text(isDeviceOffline ? "Offline MIXTRAX" : "No mix loaded yet")
                .font(.headline)
                .foregroundStyle(theme.text)
            Text(isDeviceOffline
                 ? "Start a seamless non-stop mix using songs already downloaded on this iPhone."
                 : "Choose one or more Telegram channels or import local MP3/FLAC files to hit Start MIXTRAX.")
                .font(.footnote)
                .foregroundStyle(theme.text2)
                .multilineTextAlignment(.center)
            if botSync.isConnected && !botSync.downloadedTracks.isEmpty {
                Button {
                    let pool = player.mixtraxAutoBPMOrder ? analyzer.smartBPMOrder(botSync.downloadedTracks) : botSync.downloadedTracks
                    player.startMixtrax(tracks: pool, context: "Offline MIXTRAX", shuffle: player.isShuffle && !player.mixtraxAutoBPMOrder)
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

// MARK: - Synced Offline-Cached Lyrics Sheet (LRCLIB)

private struct NMixtraxLyricsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @Environment(PlayerEngine.self) private var player
    @Environment(MixtraxLibraryStore.self) private var library
    @Environment(MixtraxLyricsService.self) private var lyrics

    let isOffline: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                if lyrics.isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Fetching lyrics from LRCLIB…")
                            .font(.subheadline)
                            .foregroundStyle(theme.text2)
                    }
                } else if let payload = lyrics.currentPayload, !payload.synced.isEmpty {
                    syncedScrollView(payload.synced)
                } else if let plain = lyrics.currentPayload?.plain, !plain.isEmpty {
                    ScrollView {
                        Text(plain)
                            .font(.body)
                            .foregroundStyle(theme.text)
                            .lineSpacing(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 40))
                            .foregroundStyle(theme.text3)
                        Text(lyrics.lastError ?? "No lyrics available yet.")
                            .font(.subheadline)
                            .foregroundStyle(theme.text2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                }
            }
            .navigationTitle(player.current.map { library.displayTitle(for: $0) } ?? "Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if lyrics.currentPayload != nil {
                        Text("OFFLINE CACHED")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                }
            }
            .task(id: player.current?.remoteUniqueId) {
                guard let track = player.current else { return }
                await lyrics.loadLyrics(
                    for: track,
                    title: library.displayTitle(for: track),
                    artist: library.displayArtist(for: track),
                    isOffline: isOffline
                )
            }
        }
    }

    private func syncedScrollView(_ lines: [MixtraxLyricLine]) -> some View {
        let activeIdx = lines.lastIndex(where: { $0.time <= player.currentTime + 0.2 }) ?? 0
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { idx, line in
                        let isActive = idx == activeIdx
                        Button {
                            player.seek(to: line.time)
                        } label: {
                            Text(line.text)
                                .font(.system(size: isActive ? 22 : 18, weight: isActive ? .bold : .medium))
                                .foregroundStyle(isActive ? Color.cyan : theme.text2.opacity(idx < activeIdx ? 0.55 : 0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .animation(.easeInOut(duration: 0.2), value: isActive)
                        }
                        .buttonStyle(.plain)
                        .id(line.id)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 28)
            }
            .onChange(of: activeIdx) { _, newIdx in
                guard lines.indices.contains(newIdx) else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(lines[newIdx].id, anchor: .center)
                }
            }
        }
    }
}
