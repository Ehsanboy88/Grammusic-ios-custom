import SwiftUI

/// Screen 1 (after Telegram login): Telegram connection status + multi-channel picker
/// with a direct launch button into non-stop MIXTRAX mode.
struct NChannelsConnectView: View {
    @Environment(\.theme) private var theme
    @Environment(TelegramService.self) private var telegram
    @Environment(ImportStore.self) private var importStore
    @Environment(PlayerEngine.self) private var player

    var onStartMixtrax: () -> Void = {}

    @State private var query = ""
    @State private var isLoadingMix = false
    @State private var loadedTracksCount = 0
    @State private var loadingChannelTitle = ""
    @State private var loadError: String?

    private var audioChats: [TelegramChat] {
        let base = telegram.chats.filter { ($0.audioCount ?? 0) > 0 || $0.kind == .savedMessages }
        let sorted = base.sorted { ($0.audioCount ?? 0) > ($1.audioCount ?? 0) }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.lowercased().contains(q) ||
            ($0.username?.lowercased().contains(q) ?? false) ||
            $0.kindLabel.lowercased().contains(q)
        }
    }

    private var selectedChats: [TelegramChat] {
        telegram.chats.filter { (($0.audioCount ?? 0) > 0 || $0.kind == .savedMessages) && importStore.isChatImported($0.id) }
    }

    private var selectedTrackEstimate: Int {
        selectedChats.reduce(0) { $0 + ($1.audioCount ?? 0) }
    }

    private var allVisibleSelected: Bool {
        !audioChats.isEmpty && audioChats.allSatisfy { importStore.isChatImported($0.id) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 16) {
                            connectionCard
                            channelControlsRow

                            if telegram.isLoadingChats && audioChats.isEmpty {
                                loadingState
                            } else if audioChats.isEmpty {
                                emptyState
                            } else {
                                channelsList
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 120)
                    }
                    .refreshable {
                        await telegram.refreshChats(force: true)
                    }
                }
            }
            .navigationTitle("Channels")
            .searchable(text: $query, prompt: "Search channels or groups")
            .safeAreaInset(edge: .bottom) {
                launchBar
            }
            .task {
                if telegram.chats.isEmpty {
                    await telegram.refreshChats(force: true)
                }
            }
        }
    }

    // MARK: - Telegram Status Card

    private var connectionCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.18))
                    .frame(width: 48, height: 48)
                Image(systemName: telegram.isOfflineStable ? "wifi.slash" : "paperplane.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.text)
                }
                Text(accountSubtitle)
                    .font(.footnote)
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                Task { await telegram.refreshChats(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .frame(width: 36, height: 36)
                    .background(theme.elev2, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(telegram.isLoadingChats)
            .accessibilityLabel("Refresh Telegram channels")
        }
        .padding(14)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(theme.hairline, lineWidth: 0.75)
        )
    }

    private var statusColor: Color {
        telegram.isOfflineStable ? .orange : .green
    }

    private var statusTitle: String {
        if telegram.isOfflineStable { return "Offline · Cached Mode" }
        return "Telegram Connected"
    }

    private var accountSubtitle: String {
        if let account = telegram.account {
            if let username = account.username, !username.isEmpty {
                return "\(account.name) · @\(username)"
            }
            return account.name.isEmpty ? account.phone : account.name
        }
        return "Private channels, groups & Saved Messages synced"
    }

    // MARK: - Controls Row

    private var channelControlsRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Select Music Sources")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Text("\(selectedChats.count) selected · ~\(selectedTrackEstimate) tracks")
                    .font(.caption)
                    .foregroundStyle(theme.text2)
            }

            Spacer()

            Button(allVisibleSelected ? "Clear" : "Select All") {
                if allVisibleSelected {
                    for chat in audioChats { importStore.hideChat(chat.id) }
                } else {
                    for chat in audioChats { importStore.unhideChat(chat.id) }
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.accentColor)
        }
    }

    // MARK: - Channels List

    private var channelsList: some View {
        LazyVStack(spacing: 10) {
            ForEach(audioChats) { chat in
                let isSelected = importStore.isChatImported(chat.id)
                Button {
                    importStore.toggleChat(chat.id)
                } label: {
                    HStack(spacing: 12) {
                        NChatAvatar(chat: chat, size: 48)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(chat.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(chat.kindLabel)
                                    .font(.caption)
                                    .foregroundStyle(theme.text2)
                                if let count = chat.audioCount, count > 0 {
                                    Text("· \(count) tracks")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(theme.accentColor)
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 24))
                            .foregroundStyle(isSelected ? theme.accentColor : theme.text3)
                    }
                    .padding(12)
                    .background(
                        isSelected ? theme.accentColor.opacity(0.10) : theme.elev,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(isSelected ? theme.accentColor.opacity(0.45) : theme.hairline, lineWidth: isSelected ? 1.2 : 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(theme.accentColor)
            Text("Scanning your Telegram channels for music…")
                .font(.subheadline)
                .foregroundStyle(theme.text2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 36))
                .foregroundStyle(theme.text3)
            Text(query.isEmpty ? "No music channels found yet" : "No matching channels")
                .font(.headline)
                .foregroundStyle(theme.text)
            Text("Pull down to refresh your Telegram chats.")
                .font(.footnote)
                .foregroundStyle(theme.text2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    // MARK: - Bottom Launch Bar

    private var launchBar: some View {
        VStack(spacing: 8) {
            if let loadError {
                Text(loadError)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }

            Button {
                Task { await startMixtraxFromSelection() }
            } label: {
                HStack(spacing: 10) {
                    if isLoadingMix {
                        ProgressView()
                            .tint(.white)
                        Text(loadingChannelTitle.isEmpty
                             ? "Loading tracks (\(loadedTracksCount))…"
                             : "Syncing \(loadingChannelTitle) (\(loadedTracksCount))…")
                            .font(.headline)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 20, weight: .bold))
                        Text(selectedChats.isEmpty
                             ? "Select a Channel"
                             : "Start MIXTRAX · \(selectedChats.count) \(selectedChats.count == 1 ? "Channel" : "Channels")")
                            .font(.headline)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    selectedChats.isEmpty
                    ? AnyShapeStyle(theme.text3.opacity(0.45))
                    : AnyShapeStyle(
                        LinearGradient(
                            colors: [theme.accentColor, Color(red: 0.0, green: 0.78, blue: 0.92)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    ),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .disabled(selectedChats.isEmpty || isLoadingMix)
            .shadow(color: theme.accentColor.opacity(selectedChats.isEmpty ? 0 : 0.35), radius: 14, y: 6)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                colors: [theme.bg.opacity(0.0), theme.bg.opacity(0.95), theme.bg],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Load & Launch MIXTRAX

    @MainActor
    private func startMixtraxFromSelection() async {
        let targets = selectedChats
        guard !targets.isEmpty else { return }
        loadError = nil
        isLoadingMix = true
        loadedTracksCount = 0
        var collected: [AudioTrack] = []
        var seen = Set<String>()

        for chat in targets {
            loadingChannelTitle = chat.title
            let cached = telegram.cachedChatAudio(chat.id)
            if !telegram.isOfflineStable {
                do {
                    let tracks = try await telegram.allChatAudio(in: chat.id, progress: { count in
                        loadedTracksCount = collected.count + count
                    })
                    telegram.cacheChatAudio(tracks, chatId: chat.id)
                    for track in tracks where seen.insert(track.remoteUniqueId).inserted {
                        collected.append(track)
                    }
                } catch {
                    for track in cached where seen.insert(track.remoteUniqueId).inserted {
                        collected.append(track)
                    }
                }
            } else {
                for track in cached where seen.insert(track.remoteUniqueId).inserted {
                    collected.append(track)
                }
            }
            loadedTracksCount = collected.count
        }

        isLoadingMix = false
        loadingChannelTitle = ""

        guard !collected.isEmpty else {
            loadError = "No playable audio tracks were found in the selected channels."
            return
        }

        let context = targets.count == 1 ? targets[0].title : "MIXTRAX · \(targets.count) Channels"
        player.startMixtrax(tracks: collected, context: context, shuffle: player.isShuffle)
        onStartMixtrax()
    }
}
