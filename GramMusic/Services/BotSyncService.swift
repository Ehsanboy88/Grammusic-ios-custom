import AVFoundation
import Foundation
import Network
import Observation

extension AudioTrack {
    /// True when this track originates from the built-in Telegram Bot API sync service
    /// (requires no `my.telegram.org` `api_id` / `api_hash`).
    var isBotTrack: Bool {
        remoteUniqueId.hasPrefix("bot:")
    }
}

struct BotChannel: Identifiable, Codable, Hashable, Sendable {
    let id: Int64
    var title: String
    var username: String?
    var kindLabel: String
    var isSelected: Bool
}

struct BotSyncError: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

/// Self-contained Telegram Bot API client that lets the app sync private channels,
/// groups, or forwarded direct messages via a free `@BotFather` token — completely
/// bypassing `my.telegram.org` (`api_id` / `api_hash`).
///
/// Downloads full audio files (up to Telegram Bot API's 20 MB limit) directly to the
/// iPhone for offline caching and seamless dual-deck Pioneer MIXTRAX playback.
@MainActor
@Observable
final class BotSyncService {

    static let maxBotFileBytes: Int = 20 * 1024 * 1024

    private static let tokenKey = "n_tg_bot_token"
    private static let usernameKey = "n_tg_bot_username"
    private static let botNameKey = "n_tg_bot_name"
    private static let offsetKey = "n_tg_bot_offset"
    private static let autoSaveKey = "n_tg_bot_auto_save_offline"
    static let localChannelId: Int64 = -999_999_001

    private(set) var isConnected: Bool = false
    private(set) var botUsername: String = ""
    private(set) var botName: String = ""
    private(set) var channels: [BotChannel] = []
    private(set) var tracks: [AudioTrack] = []
    private(set) var downloadedUniqueIds: Set<String> = []
    private(set) var offlineStorageBytes: Int64 = 0

    var autoSaveOffline: Bool = UserDefaults.standard.object(forKey: autoSaveKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoSaveOffline, forKey: Self.autoSaveKey)
        }
    }

    private(set) var isSyncing: Bool = false
    private(set) var isImporting: Bool = false
    private(set) var isDownloadingAll: Bool = false
    private(set) var downloadAllProgress: String = ""
    private(set) var isOffline: Bool = false
    private(set) var lastSyncMessage: String?
    private(set) var lastError: String?

    @ObservationIgnored private var botToken: String = ""
    @ObservationIgnored private var updateOffset: Int64 = 0
    @ObservationIgnored private var activeDownloads: [String: Task<URL, Error>] = [:]
    @ObservationIgnored private var downloadBatchCancelled: Bool = false
    @ObservationIgnored nonisolated(unsafe) private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let pathQueue = DispatchQueue(label: "grammusic.botsync.network")

    private let baseDir: URL
    private let audioDir: URL
    private let channelsURL: URL
    private let tracksURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        baseDir = support.appendingPathComponent("BotSync", isDirectory: true)
        audioDir = baseDir.appendingPathComponent("audio", isDirectory: true)
        channelsURL = baseDir.appendingPathComponent("channels.json")
        tracksURL = baseDir.appendingPathComponent("tracks.json")

        try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)

        let defaults = UserDefaults.standard
        let savedToken = defaults.string(forKey: Self.tokenKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !savedToken.isEmpty {
            botToken = savedToken
            botUsername = defaults.string(forKey: Self.usernameKey) ?? ""
            botName = defaults.string(forKey: Self.botNameKey) ?? ""
            updateOffset = Int64(defaults.integer(forKey: Self.offsetKey))
            isConnected = true
        }

        loadPersistedLibrary()
        scanDownloadedFiles()
        startNetworkMonitor()
    }

    deinit {
        pathMonitor.cancel()
        prefetchTask?.cancel()
    }

    private func startNetworkMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = self.isOffline
                self.isOffline = offline
                if offline {
                    self.lastError = nil
                    let count = self.downloadedTracks.count
                    self.lastSyncMessage = count > 0
                        ? "Offline mode · \(count) \(count == 1 ? "track" : "tracks") ready to mix."
                        : "Offline mode · Connect once and tap Save Offline to listen without internet."
                } else if wasOffline && self.isConnected {
                    self.lastSyncMessage = "Back online · Ready to sync & download."
                }
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    // MARK: - Derived Queries

    func trackCount(in channelId: Int64) -> Int {
        tracks.reduce(0) { $0 + ($1.chatId == channelId ? 1 : 0) }
    }

    func downloadedCount(in channelId: Int64) -> Int {
        tracks.reduce(0) { $0 + ($1.chatId == channelId && downloadedUniqueIds.contains($1.remoteUniqueId) ? 1 : 0) }
    }

    var selectedChannels: [BotChannel] {
        channels.filter(\.isSelected)
    }

    var selectedTracks: [AudioTrack] {
        let ids = Set(selectedChannels.map(\.id))
        return tracks.filter { ids.contains($0.chatId) }
    }

    var downloadedTracks: [AudioTrack] {
        tracks.filter { downloadedUniqueIds.contains($0.remoteUniqueId) }
    }

    var selectedDownloadedTracks: [AudioTrack] {
        selectedTracks.filter { downloadedUniqueIds.contains($0.remoteUniqueId) }
    }

    var selectedDownloadedCount: Int {
        selectedTracks.reduce(0) { $0 + (downloadedUniqueIds.contains($1.remoteUniqueId) ? 1 : 0) }
    }

    func isDownloaded(_ track: AudioTrack) -> Bool {
        if downloadedUniqueIds.contains(track.remoteUniqueId) { return true }
        if existingAudioURL(forUniqueId: track.remoteUniqueId) != nil {
            downloadedUniqueIds.insert(track.remoteUniqueId)
            return true
        }
        return false
    }

    var formattedStorageSize: String {
        ByteCountFormatter.string(fromByteCount: offlineStorageBytes, countStyle: .file)
    }

    var duplicateTrackCount: Int {
        var seen = Set<String>()
        var count = 0
        for track in tracks {
            let key = Self.duplicateKey(for: track)
            if !seen.insert(key).inserted {
                count += 1
            }
        }
        return count
    }

    func removeDuplicates() -> Int {
        var bestByKey: [String: AudioTrack] = [:]
        var orderedKeys: [String] = []
        var removedTracks: [AudioTrack] = []

        for track in tracks {
            let key = Self.duplicateKey(for: track)
            if let existing = bestByKey[key] {
                let keepNew = isDownloaded(track) && !isDownloaded(existing)
                if keepNew {
                    removedTracks.append(existing)
                    bestByKey[key] = track
                } else {
                    removedTracks.append(track)
                }
            } else {
                bestByKey[key] = track
                orderedKeys.append(key)
            }
        }

        guard !removedTracks.isEmpty else { return 0 }
        let keptIds = Set(bestByKey.values.map(\.remoteUniqueId))
        for dup in removedTracks where !keptIds.contains(dup.remoteUniqueId) {
            if let url = existingAudioURL(forUniqueId: dup.remoteUniqueId) {
                try? FileManager.default.removeItem(at: url)
            }
            downloadedUniqueIds.remove(dup.remoteUniqueId)
        }
        tracks = orderedKeys.compactMap { bestByKey[$0] }
        persistLibrary()
        scanDownloadedFiles()
        lastSyncMessage = "Removed \(removedTracks.count) duplicate \(removedTracks.count == 1 ? "track" : "tracks")."
        return removedTracks.count
    }

    func deleteLocalCopy(for track: AudioTrack) {
        guard !track.remoteUniqueId.hasPrefix("bot:local:") else { return }
        if let url = existingAudioURL(forUniqueId: track.remoteUniqueId) {
            try? FileManager.default.removeItem(at: url)
        }
        downloadedUniqueIds.remove(track.remoteUniqueId)
        recomputeStorageBytes()
    }

    func deleteTrack(_ track: AudioTrack) {
        if let url = existingAudioURL(forUniqueId: track.remoteUniqueId) {
            try? FileManager.default.removeItem(at: url)
        }
        downloadedUniqueIds.remove(track.remoteUniqueId)
        tracks.removeAll { $0.remoteUniqueId == track.remoteUniqueId }
        if !tracks.contains(where: { $0.chatId == track.chatId }) {
            channels.removeAll { $0.id == track.chatId }
        }
        persistLibrary()
        recomputeStorageBytes()
    }

    func cancelDownloads() {
        downloadBatchCancelled = true
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    /// Import MP3 / M4A / FLAC / WAV / AAC audio directly from the iPhone Files app.
    /// Bypasses Telegram's 20 MB Bot API limit and stays 100% offline forever.
    func importLocalFiles(urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isImporting = true
        lastError = nil
        lastSyncMessage = "Importing \(urls.count) \(urls.count == 1 ? "file" : "files")…"
        defer { isImporting = false }

        try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)

        let allowedExts = Set(["mp3", "m4a", "flac", "wav", "aac", "alac", "aiff", "ogg", "m4b", "caf"])
        let localChannel = BotChannel(
            id: Self.localChannelId,
            title: "On This iPhone",
            username: nil,
            kindLabel: "Local Files",
            isSelected: true
        )
        var importedCount = 0
        var dupCount = 0
        var failCount = 0
        var nonAudioCount = 0
        var lastFailReason: String?
        var existingIds = Set(tracks.map(\.remoteUniqueId))

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }

            let extRaw = url.pathExtension.lowercased()
            guard allowedExts.contains(extRaw) else {
                nonAudioCount += 1
                continue
            }

            let rawName = url.deletingPathExtension().lastPathComponent
            let cleanName = rawName.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            let uid = "bot:local:\(Self.stableHash("\(rawName)|\(fileSize)"))"
            if existingIds.contains(uid) {
                dupCount += 1
                continue
            }

            let dest = audioDir.appendingPathComponent("\(Self.safeFileKey(uid)).\(extRaw)")
            do {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                } catch {
                    let rawData = try Data(contentsOf: url)
                    try rawData.write(to: dest, options: .atomic)
                }
            } catch {
                failCount += 1
                lastFailReason = error.localizedDescription
                continue
            }

            var title = cleanName.isEmpty ? "Imported Audio" : cleanName
            var performer = "On This iPhone"
            var durationSeconds = 0
            var artwork: Data?

            let asset = AVURLAsset(url: dest)
            if let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 0 {
                durationSeconds = Int(dur.seconds.rounded())
            }
            if let metadata = try? await asset.load(.commonMetadata) {
                for item in metadata {
                    switch item.commonKey {
                    case .commonKeyTitle:
                        if let v = try? await item.load(.stringValue), !v.isEmpty { title = v }
                    case .commonKeyArtist:
                        if let v = try? await item.load(.stringValue), !v.isEmpty { performer = v }
                    case .commonKeyArtwork:
                        if let d = try? await item.load(.dataValue), d.count <= 350_000 { artwork = d }
                    default:
                        break
                    }
                }
            }

            let track = AudioTrack(
                chatId: Self.localChannelId,
                messageId: Int64(Date().timeIntervalSince1970 * 1000) + Int64(importedCount),
                fileId: -2,
                remoteUniqueId: uid,
                remoteFileId: "",
                title: title,
                performer: performer,
                duration: durationSeconds,
                date: Int(Date().timeIntervalSince1970),
                fileName: url.lastPathComponent,
                mimeType: "audio/\(extRaw == "mp3" ? "mpeg" : extRaw)",
                artworkData: artwork
            )

            upsertChannel(localChannel)
            tracks.insert(track, at: 0)
            existingIds.insert(uid)
            downloadedUniqueIds.insert(uid)
            importedCount += 1
        }

        if importedCount > 0 {
            tracks.sort { ($0.date ?? 0) > ($1.date ?? 0) }
            persistLibrary()
            recomputeStorageBytes()
            if failCount > 0 || nonAudioCount > 0 {
                lastSyncMessage = "Imported \(importedCount) \(importedCount == 1 ? "track" : "tracks") offline (\(failCount + nonAudioCount) skipped)."
            } else {
                lastSyncMessage = "Imported \(importedCount) local \(importedCount == 1 ? "track" : "tracks") · ready offline."
            }
        } else if dupCount > 0 && failCount == 0 {
            lastSyncMessage = "\(dupCount) selected \(dupCount == 1 ? "file was" : "files were") already imported."
        } else if nonAudioCount > 0 && failCount == 0 {
            lastError = "Selected file is not a supported audio format (MP3, M4A, FLAC, WAV, AAC)."
        } else {
            lastError = lastFailReason ?? "Could not import the selected audio file(s)."
        }
    }

    func autoplayCandidates(excluding: Set<String>) -> [AudioTrack] {
        let pool = selectedTracks.isEmpty ? tracks : selectedTracks
        return pool.filter {
            !excluding.contains($0.remoteUniqueId) && (!isOffline || isDownloaded($0))
        }
    }

    // MARK: - Connect / Disconnect

    func connect(token rawToken: String) async throws {
        let cleaned = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.contains(":"), cleaned.count >= 25 else {
            throw BotSyncError(message: "Invalid bot token format. Copy the full token from @BotFather (e.g. 123456:ABC...).")
        }

        lastError = nil
        let meURL = try makeAPIURL(token: cleaned, method: "getMe")
        let (data, response) = try await URLSession.shared.data(from: meURL)
        guard let http = response as? HTTPURLResponse else {
            throw BotSyncError(message: "Could not reach Telegram Bot API.")
        }
        let decoded = try JSONDecoder().decode(BotGetMeResponse.self, from: data)
        guard http.statusCode == 200, decoded.ok, let user = decoded.result, user.is_bot else {
            let reason = decoded.description ?? "Telegram rejected this bot token (HTTP \(http.statusCode))."
            throw BotSyncError(message: reason)
        }

        // Ensure long-polling / getUpdates is allowed (clears any stale webhook without dropping posts).
        if let dropWebhookURL = try? makeAPIURL(token: cleaned, method: "deleteWebhook", queryItems: [
            URLQueryItem(name: "drop_pending_updates", value: "false")
        ]) {
            _ = try? await URLSession.shared.data(from: dropWebhookURL)
        }

        let isNewBot = cleaned != botToken
        botToken = cleaned
        botUsername = user.username ?? ""
        botName = user.first_name
        isConnected = true

        let defaults = UserDefaults.standard
        defaults.set(botToken, forKey: Self.tokenKey)
        defaults.set(botUsername, forKey: Self.usernameKey)
        defaults.set(botName, forKey: Self.botNameKey)

        if isNewBot {
            updateOffset = 0
            defaults.set(0, forKey: Self.offsetKey)
            channels = []
            tracks = []
            persistLibrary()
        }

        await syncUpdates()
    }

    func disconnect() {
        prefetchTask?.cancel()
        prefetchTask = nil
        for task in activeDownloads.values { task.cancel() }
        activeDownloads.removeAll()

        botToken = ""
        botUsername = ""
        botName = ""
        updateOffset = 0
        isConnected = false
        channels = []
        tracks = []
        downloadedUniqueIds = []
        offlineStorageBytes = 0
        lastSyncMessage = nil
        lastError = nil

        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.usernameKey)
        defaults.removeObject(forKey: Self.botNameKey)
        defaults.removeObject(forKey: Self.offsetKey)

        try? FileManager.default.removeItem(at: channelsURL)
        try? FileManager.default.removeItem(at: tracksURL)
        try? FileManager.default.removeItem(at: audioDir)
        try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
    }

    // MARK: - Channel Selection

    func toggleChannel(_ id: Int64) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].isSelected.toggle()
        persistLibrary()
    }

    func selectAllChannels() {
        for idx in channels.indices { channels[idx].isSelected = true }
        persistLibrary()
    }

    func clearChannelSelection() {
        for idx in channels.indices { channels[idx].isSelected = false }
        persistLibrary()
    }

    func removeChannel(_ id: Int64) {
        let removedIds = Set(tracks.filter { $0.chatId == id }.map(\.remoteUniqueId))
        channels.removeAll { $0.id == id }
        tracks.removeAll { $0.chatId == id }
        for uid in removedIds {
            if let existing = existingAudioURL(forUniqueId: uid) {
                try? FileManager.default.removeItem(at: existing)
            }
            downloadedUniqueIds.remove(uid)
        }
        persistLibrary()
        recomputeStorageBytes()
    }

    // MARK: - Sync Channel Posts & Forwarded Audio

    func syncUpdates() async {
        guard isConnected, !botToken.isEmpty, !isSyncing else { return }
        if isOffline {
            lastError = nil
            let count = downloadedTracks.count
            lastSyncMessage = count > 0
                ? "Offline mode · \(count) \(count == 1 ? "track" : "tracks") saved on this iPhone."
                : "Offline mode · No tracks saved yet."
            return
        }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        var addedCount = 0
        var skippedLargeCount = 0
        var knownTrackIds = Set(tracks.map(\.remoteUniqueId))

        do {
            for _ in 0..<10 {
                let query: [URLQueryItem] = [
                    URLQueryItem(name: "offset", value: String(updateOffset)),
                    URLQueryItem(name: "limit", value: "100"),
                    URLQueryItem(name: "timeout", value: "0"),
                    URLQueryItem(name: "allowed_updates", value: "[\"channel_post\",\"edited_channel_post\",\"message\"]")
                ]
                let url = try makeAPIURL(token: botToken, method: "getUpdates", queryItems: query)
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse else {
                    throw BotSyncError(message: "Could not reach Telegram servers.")
                }
                let decoded = try JSONDecoder().decode(BotUpdatesResponse.self, from: data)
                guard http.statusCode == 200, decoded.ok else {
                    throw BotSyncError(message: decoded.description ?? "Sync failed (HTTP \(http.statusCode)).")
                }

                guard let updates = decoded.result, !updates.isEmpty else { break }

                var highestId = updateOffset
                for update in updates {
                    if update.update_id + 1 > highestId {
                        highestId = update.update_id + 1
                    }
                    guard let msg = update.channel_post ?? update.edited_channel_post ?? update.message else { continue }
                    let parsed = await extractTrack(from: msg)
                    switch parsed {
                    case .track(let track, let channel):
                        upsertChannel(channel)
                        if knownTrackIds.insert(track.remoteUniqueId).inserted {
                            tracks.insert(track, at: 0)
                            addedCount += 1
                        } else if let idx = tracks.firstIndex(where: { $0.remoteUniqueId == track.remoteUniqueId }) {
                            // Refresh remote file_id if edited/re-sent while keeping existing artwork when available.
                            let keepArtwork = tracks[idx].artworkData ?? track.artworkData
                            var refreshed = track
                            refreshed.artworkData = keepArtwork
                            tracks[idx] = refreshed
                        }
                    case .tooLarge(let channel):
                        upsertChannel(channel)
                        skippedLargeCount += 1
                    case .none:
                        break
                    }
                }

                // Persist tracks/channels BEFORE committing the new offset so nothing is ever lost.
                tracks.sort { ($0.date ?? 0) > ($1.date ?? 0) }
                persistLibrary()
                updateOffset = highestId
                UserDefaults.standard.set(Int(updateOffset), forKey: Self.offsetKey)

                if updates.count < 100 { break }
            }

            if addedCount > 0 && skippedLargeCount > 0 {
                lastSyncMessage = "Synced \(addedCount) new tracks (\(skippedLargeCount) over 20 MB skipped)."
            } else if addedCount > 0 {
                lastSyncMessage = "Synced \(addedCount) new \(addedCount == 1 ? "track" : "tracks") · \(tracks.count) total."
            } else if skippedLargeCount > 0 {
                lastSyncMessage = "\(skippedLargeCount) file(s) skipped (Telegram Bot API 20 MB limit)."
            } else if tracks.isEmpty {
                lastSyncMessage = "No audio yet — add @\(botUsername) as Admin to a channel or forward songs to it."
            } else {
                lastSyncMessage = "Up to date · \(tracks.count) tracks ready."
            }

            if autoSaveOffline && !isOffline {
                let missing = selectedTracks.filter { !isDownloaded($0) }
                if !missing.isEmpty {
                    Task { await self.saveOffline(tracks: missing) }
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Download & Offline File Resolution

    func localFile(for track: AudioTrack) async throws -> URL {
        if let cached = existingAudioURL(forUniqueId: track.remoteUniqueId) {
            downloadedUniqueIds.insert(track.remoteUniqueId)
            return cached
        }
        if track.remoteUniqueId.hasPrefix("bot:local:") {
            throw BotSyncError(message: "This local file was removed from the iPhone. Import it again.")
        }
        if let inflight = activeDownloads[track.remoteUniqueId] {
            return try await inflight.value
        }
        guard isConnected, !botToken.isEmpty else {
            throw BotSyncError(message: "Bot is not connected. Reconnect your @BotFather token to download this track.")
        }

        let token = botToken
        let destDir = audioDir
        let safeName = Self.safeFileKey(track.remoteUniqueId)
        let fallbackExt = Self.preferredExtension(fileName: track.fileName, mimeType: track.mimeType, remotePath: nil)

        let task = Task<URL, Error> {
            let fileInfoURL = try Self.buildAPIURL(token: token, method: "getFile", queryItems: [
                URLQueryItem(name: "file_id", value: track.remoteFileId)
            ])
            let (metaData, metaResponse) = try await URLSession.shared.data(from: fileInfoURL)
            guard let metaHTTP = metaResponse as? HTTPURLResponse else {
                throw BotSyncError(message: "Could not reach Telegram to prepare this song.")
            }
            let fileMeta = try JSONDecoder().decode(BotGetFileResponse.self, from: metaData)
            guard metaHTTP.statusCode == 200, fileMeta.ok, let remoteFile = fileMeta.result,
                  let remotePath = remoteFile.file_path, !remotePath.isEmpty else {
                throw BotSyncError(message: fileMeta.description ?? "Telegram could not prepare this file (20 MB Bot API limit).")
            }
            if let size = remoteFile.file_size, size > Self.maxBotFileBytes {
                throw BotSyncError(message: "This file exceeds Telegram Bot API's 20 MB download limit.")
            }

            let ext = Self.preferredExtension(fileName: track.fileName, mimeType: track.mimeType, remotePath: remotePath)
            let finalExt = ext.isEmpty ? fallbackExt : ext
            guard let downloadURL = URL(string: "https://api.telegram.org/file/bot\(token)/\(remotePath)") else {
                throw BotSyncError(message: "Invalid Telegram download URL.")
            }

            let (audioData, dlResponse) = try await URLSession.shared.data(from: downloadURL)
            guard let dlHTTP = dlResponse as? HTTPURLResponse, dlHTTP.statusCode == 200, !audioData.isEmpty else {
                throw BotSyncError(message: "Failed to download audio from Telegram.")
            }

            let target = destDir.appendingPathComponent("\(safeName).\(finalExt)")
            try audioData.write(to: target, options: .atomic)
            return target
        }

        activeDownloads[track.remoteUniqueId] = task
        do {
            let url = try await task.value
            activeDownloads.removeValue(forKey: track.remoteUniqueId)
            downloadedUniqueIds.insert(track.remoteUniqueId)
            recomputeStorageBytes()
            return url
        } catch {
            activeDownloads.removeValue(forKey: track.remoteUniqueId)
            throw error
        }
    }

    func downloadAllSelected() async {
        await saveOffline(tracks: selectedTracks)
    }

    func saveOffline(tracks targetList: [AudioTrack]) async {
        if isOffline {
            lastError = nil
            lastSyncMessage = "Offline — reconnect to internet to save remaining tracks."
            return
        }
        let targets = targetList.filter { $0.isBotTrack && !isDownloaded($0) }
        guard !targets.isEmpty, !isDownloadingAll else { return }
        isDownloadingAll = true
        downloadBatchCancelled = false
        lastError = nil
        var okCount = 0
        var failCount = 0

        for (index, track) in targets.enumerated() {
            if isOffline || downloadBatchCancelled {
                break
            }
            downloadAllProgress = "\(index + 1) / \(targets.count)"
            do {
                _ = try await localFile(for: track)
                okCount += 1
            } catch {
                failCount += 1
            }
        }

        let wasCancelled = downloadBatchCancelled
        downloadBatchCancelled = false
        isDownloadingAll = false
        downloadAllProgress = ""
        recomputeStorageBytes()
        if wasCancelled {
            lastSyncMessage = "Download paused · \(okCount) saved offline so far."
        } else if failCount == 0 {
            lastSyncMessage = "Saved \(okCount) tracks offline."
        } else {
            lastSyncMessage = "Saved \(okCount) offline (\(failCount) failed or >20 MB)."
        }
    }

    /// Quietly downloads the next few tracks in the active queue while online so
    /// MIXTRAX keeps blending smoothly if the iPhone drops into offline mode.
    func schedulePrefetch(for plan: [AudioTrack], limit: Int = 5) {
        guard isConnected, !isOffline, !isDownloadingAll else { return }
        let pending = plan
            .filter { $0.isBotTrack && !isDownloaded($0) }
            .prefix(limit)
        guard !pending.isEmpty else { return }

        prefetchTask?.cancel()
        let queue = Array(pending)
        prefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for track in queue {
                guard !Task.isCancelled, self.isConnected, !self.isOffline else { break }
                if !self.isDownloaded(track) {
                    _ = try? await self.localFile(for: track)
                }
            }
        }
    }

    // MARK: - Message Parsing

    private enum ExtractResult {
        case track(AudioTrack, BotChannel)
        case tooLarge(BotChannel)
        case none
    }

    private func extractTrack(from msg: BotMessage) async -> ExtractResult {
        let chat = msg.chat
        let kind: String
        switch chat.type {
        case "channel":
            kind = (chat.username?.isEmpty == false) ? "Public Channel" : "Private Channel"
        case "group", "supergroup":
            kind = "Group"
        default:
            kind = "Bot DM"
        }
        let title = (chat.title?.isEmpty == false ? chat.title! : nil)
            ?? (chat.username?.isEmpty == false ? "@\(chat.username!)" : nil)
            ?? "Bot Inbox"
        let channel = BotChannel(
            id: chat.id,
            title: title,
            username: chat.username,
            kindLabel: kind,
            isSelected: true
        )

        if let audio = msg.audio {
            if let size = audio.file_size, size > Self.maxBotFileBytes {
                return .tooLarge(channel)
            }
            let artwork = await downloadSmallThumbnail(audio.thumbnail ?? audio.thumb)
            let fallbackTitle = Self.cleanTitle(from: audio.file_name) ?? Self.cleanCaption(msg.caption) ?? "Untitled Track"
            let track = AudioTrack(
                chatId: chat.id,
                messageId: msg.message_id,
                fileId: -2,
                remoteUniqueId: "bot:\(audio.file_unique_id)",
                remoteFileId: audio.file_id,
                title: (audio.title?.isEmpty == false) ? audio.title! : fallbackTitle,
                performer: (audio.performer?.isEmpty == false) ? audio.performer! : title,
                duration: audio.duration ?? 0,
                date: msg.date,
                fileName: audio.file_name,
                mimeType: audio.mime_type ?? "audio/mpeg",
                artworkData: artwork
            )
            return .track(track, channel)
        }

        if let doc = msg.document, Self.isAudioDocument(doc) {
            if let size = doc.file_size, size > Self.maxBotFileBytes {
                return .tooLarge(channel)
            }
            let artwork = await downloadSmallThumbnail(doc.thumbnail ?? doc.thumb)
            let fallbackTitle = Self.cleanTitle(from: doc.file_name) ?? Self.cleanCaption(msg.caption) ?? "Audio File"
            let track = AudioTrack(
                chatId: chat.id,
                messageId: msg.message_id,
                fileId: -2,
                remoteUniqueId: "bot:\(doc.file_unique_id)",
                remoteFileId: doc.file_id,
                title: fallbackTitle,
                performer: title,
                duration: 0,
                date: msg.date,
                fileName: doc.file_name,
                mimeType: doc.mime_type ?? "audio/mpeg",
                artworkData: artwork
            )
            return .track(track, channel)
        }

        return .none
    }

    private func downloadSmallThumbnail(_ thumb: BotPhotoSize?) async -> Data? {
        guard let thumb, (thumb.file_size ?? 0) <= 350_000 else { return nil }
        guard let infoURL = try? Self.buildAPIURL(token: botToken, method: "getFile", queryItems: [
            URLQueryItem(name: "file_id", value: thumb.file_id)
        ]) else { return nil }
        guard let (metaData, _) = try? await URLSession.shared.data(from: infoURL),
              let meta = try? JSONDecoder().decode(BotGetFileResponse.self, from: metaData),
              let path = meta.result?.file_path,
              let dlURL = URL(string: "https://api.telegram.org/file/bot\(botToken)/\(path)"),
              let (imgData, response) = try? await URLSession.shared.data(from: dlURL),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        return imgData
    }

    private func upsertChannel(_ channel: BotChannel) {
        if let idx = channels.firstIndex(where: { $0.id == channel.id }) {
            channels[idx].title = channel.title
            channels[idx].username = channel.username
            channels[idx].kindLabel = channel.kindLabel
        } else {
            channels.append(channel)
        }
    }

    // MARK: - Persistence

    private func persistLibrary() {
        let encoder = JSONEncoder()
        if let chData = try? encoder.encode(channels) {
            try? chData.write(to: channelsURL, options: .atomic)
        }
        if let trData = try? encoder.encode(tracks) {
            try? trData.write(to: tracksURL, options: .atomic)
        }
    }

    private func loadPersistedLibrary() {
        let decoder = JSONDecoder()
        if let chData = try? Data(contentsOf: channelsURL),
           let loadedChannels = try? decoder.decode([BotChannel].self, from: chData) {
            channels = loadedChannels
        }
        if let trData = try? Data(contentsOf: tracksURL),
           let loadedTracks = try? decoder.decode([AudioTrack].self, from: trData) {
            tracks = loadedTracks
        }
    }

    private func scanDownloadedFiles() {
        downloadedUniqueIds.removeAll()
        for track in tracks {
            if existingAudioURL(forUniqueId: track.remoteUniqueId) != nil {
                downloadedUniqueIds.insert(track.remoteUniqueId)
            }
        }
        recomputeStorageBytes()
    }

    private func recomputeStorageBytes() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: audioDir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            offlineStorageBytes = 0
            return
        }
        var total: Int64 = 0
        for item in items {
            if let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        offlineStorageBytes = total
    }

    private static func duplicateKey(for track: AudioTrack) -> String {
        let normTitle = track.displayTitle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normArtist = track.displaySubtitle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let durBucket = track.duration > 0 ? track.duration / 4 : 0
        return "\(normTitle)|\(normArtist)|\(durBucket)"
    }

    private static func stableHash(_ input: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private func existingAudioURL(forUniqueId uniqueId: String) -> URL? {
        let key = Self.safeFileKey(uniqueId)
        for ext in ["mp3", "m4a", "flac", "wav", "aac", "alac", "aiff", "ogg"] {
            let candidate = audioDir.appendingPathComponent("\(key).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func makeAPIURL(token: String, method: String, queryItems: [URLQueryItem] = []) throws -> URL {
        try Self.buildAPIURL(token: token, method: method, queryItems: queryItems)
    }

    private static func buildAPIURL(token: String, method: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(string: "https://api.telegram.org/bot\(token)/\(method)") else {
            throw BotSyncError(message: "Invalid Telegram Bot API URL.")
        }
        if !queryItems.isEmpty { components.queryItems = queryItems }
        guard let url = components.url else {
            throw BotSyncError(message: "Could not encode Telegram Bot API request.")
        }
        return url
    }

    private static func safeFileKey(_ uniqueId: String) -> String {
        uniqueId.replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "/", with: "_")
    }

    private static func isAudioDocument(_ doc: BotDocument) -> Bool {
        if let mime = doc.mime_type?.lowercased(), mime.hasPrefix("audio/") { return true }
        let ext = ((doc.file_name ?? "") as NSString).pathExtension.lowercased()
        return ["mp3", "m4a", "aac", "flac", "wav", "alac", "aiff"].contains(ext)
    }

    private static func cleanTitle(from fileName: String?) -> String? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let base = (fileName as NSString).deletingPathExtension
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? nil : base
    }

    private static func cleanCaption(_ caption: String?) -> String? {
        guard let caption else { return nil }
        let line = caption.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return line.isEmpty ? nil : String(line.prefix(64))
    }

    private static func preferredExtension(fileName: String?, mimeType: String?, remotePath: String?) -> String {
        if let remotePath {
            let ext = (remotePath as NSString).pathExtension.lowercased()
            if ["mp3", "m4a", "flac", "wav", "aac", "alac", "aiff", "ogg"].contains(ext) {
                return ext
            }
        }
        if let fileName {
            let ext = (fileName as NSString).pathExtension.lowercased()
            if ["mp3", "m4a", "flac", "wav", "aac", "alac", "aiff", "ogg"].contains(ext) {
                return ext
            }
        }
        switch mimeType?.lowercased() {
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return "m4a"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/wav", "audio/x-wav": return "wav"
        case "audio/aac": return "aac"
        case "audio/ogg", "audio/opus": return "ogg"
        default: return "mp3"
        }
    }
}

// MARK: - Bot API JSON Models

private struct BotGetMeResponse: Decodable, Sendable {
    let ok: Bool
    let description: String?
    let result: BotUser?
}

private struct BotUser: Decodable, Sendable {
    let id: Int64
    let is_bot: Bool
    let first_name: String
    let username: String?
}

private struct BotUpdatesResponse: Decodable, Sendable {
    let ok: Bool
    let description: String?
    let result: [BotUpdate]?
}

private struct BotUpdate: Decodable, Sendable {
    let update_id: Int64
    let message: BotMessage?
    let channel_post: BotMessage?
    let edited_channel_post: BotMessage?
}

private struct BotMessage: Decodable, Sendable {
    let message_id: Int64
    let date: Int?
    let chat: BotChat
    let audio: BotAudio?
    let document: BotDocument?
    let caption: String?
}

private struct BotChat: Decodable, Sendable {
    let id: Int64
    let type: String
    let title: String?
    let username: String?
}

private struct BotPhotoSize: Decodable, Sendable {
    let file_id: String
    let file_size: Int?
}

private struct BotAudio: Decodable, Sendable {
    let file_id: String
    let file_unique_id: String
    let duration: Int?
    let performer: String?
    let title: String?
    let file_name: String?
    let mime_type: String?
    let file_size: Int?
    let thumbnail: BotPhotoSize?
    let thumb: BotPhotoSize?
}

private struct BotDocument: Decodable, Sendable {
    let file_id: String
    let file_unique_id: String
    let file_name: String?
    let mime_type: String?
    let file_size: Int?
    let thumbnail: BotPhotoSize?
    let thumb: BotPhotoSize?
}

private struct BotGetFileResponse: Decodable, Sendable {
    let ok: Bool
    let description: String?
    let result: BotFile?
}

private struct BotFile: Decodable, Sendable {
    let file_id: String
    let file_size: Int?
    let file_path: String?
}
