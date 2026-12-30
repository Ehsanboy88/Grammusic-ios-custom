import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Screen 1 (after Telegram login): Telegram connection status + multi-channel picker
/// with a direct launch button into non-stop MIXTRAX mode.
struct NChannelsConnectView: View {
    @Environment(\.theme) private var theme
    @Environment(TelegramService.self) private var telegram
    @Environment(BotSyncService.self) private var botSync
    @Environment(ImportStore.self) private var importStore
    @Environment(PlayerEngine.self) private var player
    @Environment(MixtraxLibraryStore.self) private var library
    @Environment(MixtraxAudioAnalyzer.self) private var analyzer

    var onStartMixtrax: () -> Void = {}

    @State private var query = ""
    @State private var isLoadingMix = false
    @State private var loadedTracksCount = 0
    @State private var loadingChannelTitle = ""
    @State private var loadError: String?
    @State private var showDisconnectConfirm = false
    @State private var showFileImporter = false
    @State private var showCreatePlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var statusBanner: String?

    private var filteredBotChannels: [BotChannel] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = botSync.channels.sorted { botSync.trackCount(in: $0.id) > botSync.trackCount(in: $1.id) }
        guard !q.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.lowercased().contains(q) ||
            ($0.username?.lowercased().contains(q) ?? false) ||
            $0.kindLabel.lowercased().contains(q)
        }
    }

    private var allBotVisibleSelected: Bool {
        !filteredBotChannels.isEmpty && filteredBotChannels.allSatisfy(\.isSelected)
    }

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
                            if botSync.isConnected {
                                botConnectionCard
                                smartMixesStrip
                                botControlsRow

                                if filteredBotChannels.isEmpty {
                                    botEmptyState
                                } else {
                                    botChannelsList
                                }
                            } else {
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
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 120)
                    }
                    .refreshable {
                        if botSync.isConnected {
                            await botSync.syncUpdates()
                        } else {
                            await telegram.refreshChats(force: true)
                        }
                    }
                }
            }
            .navigationTitle("Channels")
            .searchable(text: $query, prompt: "Search channels or groups")
            .safeAreaInset(edge: .bottom) {
                launchBar
            }
            .task {
                if botSync.isConnected {
                    await botSync.syncUpdates()
                } else if telegram.chats.isEmpty {
                    await telegram.refreshChats(force: true)
                }
            }
            .confirmationDialog(
                "Disconnect @\(botSync.botUsername)?",
                isPresented: $showDisconnectConfirm,
                titleVisibility: .visible
            ) {
                Button("Disconnect Bot & Clear Cache", role: .destructive) {
                    player.stop()
                    botSync.disconnect()
                    telegram.bootstrap()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the bot token and locally downloaded bot tracks from this iPhone.")
            }
            .alert("New Playlist", isPresented: $showCreatePlaylistAlert) {
                TextField("Playlist name", text: $newPlaylistName)
                Button("Create") {
                    library.createPlaylist(name: newPlaylistName)
                    newPlaylistName = ""
                }
                Button("Cancel", role: .cancel) { newPlaylistName = "" }
            } message: {
                Text("Add songs to this playlist from the MIXTRAX queue.")
            }
            .background(
                NLocalAudioPickerBridge(isPresented: $showFileImporter) { urls in
                    Task { @MainActor in
                        await botSync.importLocalFiles(urls: urls)
                    }
                }
            )
        }
    }

    // MARK: - Bot Mode Cards & Controls

    private var botConnectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill((botSync.isOffline ? Color.orange : Color.green).opacity(0.18))
                        .frame(width: 48, height: 48)
                    Image(systemName: botSync.isOffline ? "wifi.slash" : "paperplane.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(botSync.isOffline ? .orange : .green)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(botSync.isOffline ? Color.orange : Color.green)
                            .frame(width: 8, height: 8)
                        Text(botSync.isOffline ? "Offline · Saved Mix Ready" : "Bot Connected")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.text)
                    }
                    Text("@\(botSync.botUsername) · \(botSync.tracks.count) tracks · \(botSync.selectedDownloadedCount) offline")
                        .font(.footnote)
                        .foregroundStyle(theme.text2)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Menu {
                    if let botURL = URL(string: "https://t.me/\(botSync.botUsername)"), !botSync.botUsername.isEmpty {
                        Link(destination: botURL) {
                            Label("Open @\(botSync.botUsername) in Telegram", systemImage: "paperplane")
                        }
                    }
                    Button(role: .destructive) {
                        showDisconnectConfirm = true
                    } label: {
                        Label("Disconnect Bot", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.text2)
                }
            }

            HStack(spacing: 10) {
                Button {
                    Task { await botSync.syncUpdates() }
                } label: {
                    HStack(spacing: 6) {
                        if botSync.isSyncing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text(botSync.isSyncing ? "Syncing…" : "Sync Now")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(theme.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(botSync.isSyncing || botSync.isOffline)

                Button {
                    if botSync.isDownloadingAll {
                        botSync.cancelDownloads()
                    } else {
                        Task { await botSync.downloadAllSelected() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if botSync.isDownloadingAll {
                            ProgressView().controlSize(.small)
                            Text("Stop \(botSync.downloadAllProgress)")
                        } else if botSync.selectedTracks.count > 0 && botSync.selectedDownloadedCount == botSync.selectedTracks.count {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("All Offline")
                        } else {
                            Image(systemName: "arrow.down.circle")
                            Text("Save Offline")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(botSync.isDownloadingAll ? .orange : theme.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(theme.elev2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!botSync.isDownloadingAll && (botSync.isOffline || botSync.selectedTracks.isEmpty || botSync.selectedDownloadedCount == botSync.selectedTracks.count))
            }

            HStack(spacing: 10) {
                Button {
                    showFileImporter = true
                } label: {
                    HStack(spacing: 6) {
                        if botSync.isImporting {
                            ProgressView().controlSize(.mini)
                            Text("Importing…")
                        } else {
                            Image(systemName: "folder.badge.plus")
                            Text("Import Files")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(theme.elev2, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(botSync.isImporting)

                if botSync.duplicateTrackCount > 0 {
                    Button {
                        _ = botSync.removeDuplicates()
                    } label: {
                        Label("Clean \(botSync.duplicateTrackCount) Dup", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.cyan.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Menu {
                    Text("Offline Cache Limit")
                    ForEach([0, 1, 2, 5, 10], id: \.self) { gb in
                        Button {
                            library.cacheLimitGB = gb
                            if gb > 0 {
                                let removed = library.pruneOldestOfflineFiles(botSync: botSync, limitGB: gb)
                                statusBanner = removed > 0 ? "Pruned \(removed) older cached files." : "Cache limit set to \(gb) GB."
                            } else {
                                statusBanner = "Cache limit set to Unlimited."
                            }
                        } label: {
                            HStack {
                                Text(gb == 0 ? "Unlimited" : "\(gb) GB")
                                if library.cacheLimitGB == gb { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    Divider()
                    Button {
                        let cleaned = library.autoCleanAllNames(for: botSync.tracks)
                        statusBanner = cleaned > 0 ? "Cleaned \(cleaned) messy track names." : "All track names already look clean."
                    } label: {
                        Label("Auto-Clean Track Names", systemImage: "textformat.abc")
                    }
                    if library.cacheLimitGB > 0 {
                        Button(role: .destructive) {
                            let removed = library.pruneOldestOfflineFiles(botSync: botSync)
                            statusBanner = removed > 0 ? "Freed \(removed) old cached tracks." : "Already within \(library.cacheLimitGB) GB limit."
                        } label: {
                            Label("Clean Old Cache Now", systemImage: "trash")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "internaldrive")
                            .font(.caption2)
                        Text(library.cacheLimitGB > 0 ? "\(botSync.formattedStorageSize) / \(library.cacheLimitGB)G" : botSync.formattedStorageSize)
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(theme.text2)
                }
            }

            Toggle(isOn: Binding(
                get: { botSync.autoSaveOffline },
                set: { botSync.autoSaveOffline = $0 }
            )) {
                Text("Auto-Save New Songs Offline")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.text2)
            }
            .tint(.green)

            if let banner = statusBanner {
                Text(banner)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.cyan)
            }
            if let msg = botSync.lastSyncMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(theme.text2)
            }
            if let err = botSync.lastError {
                Text(err)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(theme.hairline, lineWidth: 0.75)
        )
    }

    // MARK: - Smart Mixes & Custom Playlists Strip

    private var smartMixesStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Smart Mixes & Playlists")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.text)
                Spacer()
                Button {
                    newPlaylistName = ""
                    showCreatePlaylistAlert = true
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.cyan)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    let likedTracks = botSync.tracks.filter { library.isLiked($0) && (!botSync.isOffline || botSync.isDownloaded($0)) }
                    Button {
                        guard !likedTracks.isEmpty else {
                            statusBanner = "Tap ♥ on any song in MIXTRAX to build Favorites."
                            return
                        }
                        launchSmartMix(tracks: likedTracks, context: "Favorites MIXTRAX")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill").foregroundStyle(.pink)
                            Text("Favorites (\(likedTracks.count))")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(theme.elev, in: Capsule())
                        .overlay(Capsule().stroke(Color.pink.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    let recentTracks = botSync.tracks
                        .filter { (library.lastPlayedAt[$0.remoteUniqueId] ?? 0) > 0 && (!botSync.isOffline || botSync.isDownloaded($0)) }
                        .sorted { (library.lastPlayedAt[$0.remoteUniqueId] ?? 0) > (library.lastPlayedAt[$1.remoteUniqueId] ?? 0) }
                    Button {
                        guard !recentTracks.isEmpty else {
                            statusBanner = "Songs you play will appear here automatically."
                            return
                        }
                        launchSmartMix(tracks: recentTracks, context: "Recently Played")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.cyan)
                            Text("Recent (\(recentTracks.count))")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(theme.elev, in: Capsule())
                        .overlay(Capsule().stroke(theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    ForEach(library.playlists) { playlist in
                        let plTracks = library.tracks(in: playlist, from: botSync.tracks)
                            .filter { !botSync.isOffline || botSync.isDownloaded($0) }
                        Button {
                            guard !plTracks.isEmpty else {
                                statusBanner = "\"\(playlist.name)\" is empty — add tracks from the MIXTRAX queue menu."
                                return
                            }
                            launchSmartMix(tracks: plTracks, context: playlist.name)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "music.note.list").foregroundStyle(theme.accentColor)
                                Text("\(playlist.name) (\(plTracks.count))")
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(theme.elev, in: Capsule())
                            .overlay(Capsule().stroke(theme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                library.deletePlaylist(id: playlist.id)
                            } label: {
                                Label("Delete Playlist", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func launchSmartMix(tracks: [AudioTrack], context: String) {
        loadError = nil
        statusBanner = nil
        let ordered = player.mixtraxAutoBPMOrder ? analyzer.smartBPMOrder(tracks) : library.sort(tracks, analyzer: analyzer)
        player.startMixtrax(tracks: ordered, context: context, shuffle: player.isShuffle && !player.mixtraxAutoBPMOrder)
        onStartMixtrax()
    }

    private var botControlsRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Bot Music Sources")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Text("\(botSync.selectedChannels.count) selected · \(botSync.selectedTracks.count) tracks ready")
                    .font(.caption)
                    .foregroundStyle(theme.text2)
            }

            Spacer()

            if !filteredBotChannels.isEmpty {
                Button(allBotVisibleSelected ? "Clear" : "Select All") {
                    if allBotVisibleSelected {
                        botSync.clearChannelSelection()
                    } else {
                        botSync.selectAllChannels()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentColor)
            }
        }
    }

    private var botChannelsList: some View {
        LazyVStack(spacing: 10) {
            ForEach(filteredBotChannels) { channel in
                let count = botSync.trackCount(in: channel.id)
                let offlineCount = botSync.downloadedCount(in: channel.id)
                Button {
                    botSync.toggleChannel(channel.id)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(theme.accentColor.opacity(0.18))
                                .frame(width: 48, height: 48)
                            Image(systemName: channel.kindLabel == "Bot DM" ? "tray.and.arrow.down.fill" : "music.note.list")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(theme.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(channel.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                            HStack(spacing: 6) {
                                Text(channel.kindLabel)
                                    .font(.caption)
                                    .foregroundStyle(theme.text2)
                                Text("· \(count) \(count == 1 ? "track" : "tracks")")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(theme.accentColor)
                                if offlineCount > 0 {
                                    Text("· \(offlineCount) offline")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.green)
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        Image(systemName: channel.isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 24))
                            .foregroundStyle(channel.isSelected ? theme.accentColor : theme.text3)
                    }
                    .padding(12)
                    .background(
                        channel.isSelected ? theme.accentColor.opacity(0.10) : theme.elev,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(channel.isSelected ? theme.accentColor.opacity(0.45) : theme.hairline, lineWidth: channel.isSelected ? 1.2 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) {
                        botSync.removeChannel(channel.id)
                    } label: {
                        Label("Remove Channel", systemImage: "trash")
                    }
                }
            }
        }
    }

    private var botEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 38))
                .foregroundStyle(theme.accentColor)
            Text("Forward Songs to @\(botSync.botUsername)")
                .font(.headline)
                .foregroundStyle(theme.text)
            Text("Add @\(botSync.botUsername) as Admin to any private channel, or simply forward MP3/M4A songs straight to @\(botSync.botUsername) in Telegram, then tap Sync Now.")
                .font(.footnote)
                .foregroundStyle(theme.text2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            if let botURL = URL(string: "https://t.me/\(botSync.botUsername)"), !botSync.botUsername.isEmpty {
                Link(destination: botURL) {
                    Label("Open @\(botSync.botUsername)", systemImage: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(theme.accentColor, in: Capsule())
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 16)
        .background(theme.elev, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.hairline, lineWidth: 0.75))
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
        let offlineBotReady = botSync.selectedDownloadedTracks.isEmpty ? botSync.downloadedTracks : botSync.selectedDownloadedTracks
        let hasSelection = botSync.isConnected
            ? (botSync.isOffline ? !offlineBotReady.isEmpty : !botSync.selectedTracks.isEmpty)
            : !selectedChats.isEmpty
        return VStack(spacing: 8) {
            if let loadError {
                Text(loadError)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }

            Button {
                Task {
                    if botSync.isConnected {
                        startMixtraxFromBot()
                    } else {
                        await startMixtraxFromSelection()
                    }
                }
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
                    } else if botSync.isConnected {
                        Image(systemName: botSync.isOffline ? "arrow.down.circle.fill" : "waveform.circle.fill")
                            .font(.system(size: 20, weight: .bold))
                        if botSync.isOffline {
                            Text(offlineBotReady.isEmpty
                                 ? "No Offline Tracks Saved Yet"
                                 : "Start Offline MIXTRAX · \(offlineBotReady.count) Ready")
                                .font(.headline)
                                .lineLimit(1)
                        } else {
                            Text(botSync.selectedTracks.isEmpty
                                 ? "Sync & Select Songs"
                                 : "Start MIXTRAX · \(botSync.selectedTracks.count) \(botSync.selectedTracks.count == 1 ? "Track" : "Tracks")")
                                .font(.headline)
                                .lineLimit(1)
                        }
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
                    !hasSelection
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
            .disabled(!hasSelection || isLoadingMix)
            .shadow(color: theme.accentColor.opacity(!hasSelection ? 0 : 0.35), radius: 14, y: 6)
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

    @MainActor
    private func startMixtraxFromBot() {
        if botSync.isOffline {
            let offlinePool = botSync.selectedDownloadedTracks.isEmpty
                ? botSync.downloadedTracks
                : botSync.selectedDownloadedTracks
            guard !offlinePool.isEmpty else {
                loadError = "No tracks are saved offline yet. Connect once and tap Save Offline first."
                return
            }
            loadError = nil
            let ordered = player.mixtraxAutoBPMOrder ? analyzer.smartBPMOrder(offlinePool) : library.sort(offlinePool, analyzer: analyzer)
            player.startMixtrax(tracks: ordered, context: "Offline MIXTRAX", shuffle: player.isShuffle && !player.mixtraxAutoBPMOrder)
            onStartMixtrax()
            return
        }

        let targets = botSync.selectedTracks
        guard !targets.isEmpty else {
            loadError = "Select at least one channel with tracks first."
            return
        }
        loadError = nil
        let context = botSync.selectedChannels.count == 1
            ? botSync.selectedChannels[0].title
            : "MIXTRAX · \(botSync.selectedChannels.count) Sources"
        let ordered = player.mixtraxAutoBPMOrder ? analyzer.smartBPMOrder(targets) : library.sort(targets, analyzer: analyzer)
        player.startMixtrax(tracks: ordered, context: context, shuffle: player.isShuffle && !player.mixtraxAutoBPMOrder)
        botSync.schedulePrefetch(for: ordered, limit: 8)
        analyzer.analyzeMissing(tracks: botSync.downloadedTracks) { track in
            botSync.existingAudioURL(forUniqueId: track.remoteUniqueId)
        }
        onStartMixtrax()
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

/// Reliable UIKit document picker using `asCopy: true` so iOS immediately copies picked
/// MP3/M4A/FLAC/WAV files from Files / iCloud / Telegram into app sandbox temp storage
/// and dismisses the picker cleanly without getting stuck inside the Files sheet.
private struct NLocalAudioPickerBridge: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        guard isPresented else {
            context.coordinator.didPresent = false
            return
        }
        guard !context.coordinator.didPresent, uiViewController.presentedViewController == nil else { return }
        context.coordinator.didPresent = true

        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        uiViewController.present(picker, animated: true)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: NLocalAudioPickerBridge
        var didPresent = false

        init(parent: NLocalAudioPickerBridge) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            didPresent = false
            parent.isPresented = false
            controller.dismiss(animated: true)
            if !urls.isEmpty {
                parent.onPick(urls)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            didPresent = false
            parent.isPresented = false
            controller.dismiss(animated: true)
        }
    }
}
