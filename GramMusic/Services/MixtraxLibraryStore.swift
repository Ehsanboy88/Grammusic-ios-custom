import Foundation
import Observation

/// User-defined playlist stored persistently on device for MIXTRAX / Bot Sync tracks.
struct MixtraxPlaylist: Codable, Identifiable, Equatable, Sendable {
    let id: String
    var name: String
    var trackIds: [String]
    var createdAt: TimeInterval
}

enum MixtraxSortOrder: String, CaseIterable, Identifiable, Codable, Sendable {
    case dateAdded = "dateAdded"
    case bpm = "bpm"
    case title = "title"
    case artist = "artist"
    case duration = "duration"
    case recent = "recent"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dateAdded: return "Date Added"
        case .bpm: return "BPM"
        case .title: return "Title"
        case .artist: return "Artist"
        case .duration: return "Duration"
        case .recent: return "Recently Played"
        }
    }
}

/// Persistent metadata store for Favorites, Custom Playlists, Recently Played timestamps,
/// Custom/Cleaned Track Names, Sort Order, and Offline Cache Size Limit.
@MainActor
@Observable
final class MixtraxLibraryStore {
    struct PersistedMeta: Codable {
        var likedIds: [String] = []
        var playlists: [MixtraxPlaylist] = []
        var lastPlayedAt: [String: TimeInterval] = [:]
        var customTitles: [String: String] = [:]
        var customArtists: [String: String] = [:]
        var sortOrderRaw: String = MixtraxSortOrder.dateAdded.rawValue
        var cacheLimitGB: Int = 0 // 0 = Unlimited
    }

    var likedIds: Set<String> = []
    var playlists: [MixtraxPlaylist] = []
    var lastPlayedAt: [String: TimeInterval] = [:]
    var customTitles: [String: String] = [:]
    var customArtists: [String: String] = [:]
    var sortOrder: MixtraxSortOrder = .dateAdded {
        didSet { persist() }
    }
    /// 0 = Unlimited, otherwise 1, 2, 5, 10 GB.
    var cacheLimitGB: Int = 0 {
        didSet { persist() }
    }

    private let metaURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("BotSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.metaURL = dir.appendingPathComponent("library_meta.json")
        if let data = try? Data(contentsOf: metaURL),
           let decoded = try? JSONDecoder().decode(PersistedMeta.self, from: data) {
            self.likedIds = Set(decoded.likedIds)
            self.playlists = decoded.playlists
            self.lastPlayedAt = decoded.lastPlayedAt
            self.customTitles = decoded.customTitles
            self.customArtists = decoded.customArtists
            self.sortOrder = MixtraxSortOrder(rawValue: decoded.sortOrderRaw) ?? .dateAdded
            self.cacheLimitGB = decoded.cacheLimitGB
        }
    }

    // MARK: - Favorites

    func isLiked(_ track: AudioTrack) -> Bool {
        likedIds.contains(track.remoteUniqueId)
    }

    func toggleLike(_ track: AudioTrack) {
        let id = track.remoteUniqueId
        if likedIds.contains(id) {
            likedIds.remove(id)
        } else {
            likedIds.insert(id)
        }
        persist()
    }

    // MARK: - Recent Playback

    func markPlayed(_ track: AudioTrack) {
        lastPlayedAt[track.remoteUniqueId] = Date().timeIntervalSince1970
        persist()
    }

    // MARK: - Custom Playlists

    @discardableResult
    func createPlaylist(name: String, initialTrackIds: [String] = []) -> MixtraxPlaylist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pl = MixtraxPlaylist(
            id: UUID().uuidString,
            name: trimmed,
            trackIds: initialTrackIds,
            createdAt: Date().timeIntervalSince1970
        )
        playlists.insert(pl, at: 0)
        persist()
        return pl
    }

    func renamePlaylist(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].name = trimmed
        persist()
    }

    func deletePlaylist(id: String) {
        playlists.removeAll { $0.id == id }
        persist()
    }

    func addTrack(_ track: AudioTrack, toPlaylist id: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !playlists[idx].trackIds.contains(track.remoteUniqueId) {
            playlists[idx].trackIds.append(track.remoteUniqueId)
            persist()
        }
    }

    func removeTrack(_ trackId: String, fromPlaylist id: String) {
        guard let idx = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[idx].trackIds.removeAll { $0 == trackId }
        persist()
    }

    func tracks(in playlist: MixtraxPlaylist, from pool: [AudioTrack]) -> [AudioTrack] {
        let byId = Dictionary(pool.map { ($0.remoteUniqueId, $0) }, uniquingKeysWith: { first, _ in first })
        return playlist.trackIds.compactMap { byId[$0] }
    }

    // MARK: - Name Cleaning & Manual Tag Editing

    func displayTitle(for track: AudioTrack) -> String {
        customTitles[track.remoteUniqueId] ?? track.displayTitle
    }

    func displayArtist(for track: AudioTrack) -> String {
        customArtists[track.remoteUniqueId] ?? track.displaySubtitle
    }

    func updateMetadata(for track: AudioTrack, title: String, artist: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            customTitles.removeValue(forKey: track.remoteUniqueId)
        } else {
            customTitles[track.remoteUniqueId] = t
        }
        if a.isEmpty {
            customArtists.removeValue(forKey: track.remoteUniqueId)
        } else {
            customArtists[track.remoteUniqueId] = a
        }
        persist()
    }

    /// Clean messy Telegram audio filenames/titles like `@channel_name - Song_Title (320kbps).mp3`.
    static func autoCleanString(_ raw: String) -> String {
        var s = raw
        // Strip file extensions
        for ext in [".mp3", ".m4a", ".flac", ".wav", ".aac", ".ogg", ".opus"] {
            if s.lowercased().hasSuffix(ext) {
                s = String(s.dropLast(ext.count))
            }
        }
        // Strip @handles and URLs / telegram links
        if let rx = try? NSRegularExpression(pattern: #"(https?://\S+|t\.me/\S+|@[A-Za-z0-9_]+)"#, options: [.caseInsensitive]) {
            s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // Strip bracketed bitrate/promo tags like (320), [128kbps], (Telegram)
        if let rx = try? NSRegularExpression(pattern: #"[\[\(]\s*(128|192|256|320|flac|mp3|hq|hd|telegram|channel|music)[^\]\)]*[\]\)]"#, options: [.caseInsensitive]) {
            s = rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        s = s.replacingOccurrences(of: "_", with: " ")
        s = s.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -_·|[]()"))
        return s.isEmpty ? raw : s
    }

    @discardableResult
    func autoCleanAllNames(for tracks: [AudioTrack]) -> Int {
        var changed = 0
        for track in tracks {
            let origT = customTitles[track.remoteUniqueId] ?? track.displayTitle
            let cleanT = Self.autoCleanString(origT)
            if cleanT != origT {
                customTitles[track.remoteUniqueId] = cleanT
                changed += 1
            }
            let origA = customArtists[track.remoteUniqueId] ?? track.displaySubtitle
            let cleanA = Self.autoCleanString(origA)
            if cleanA != origA && !cleanA.isEmpty {
                customArtists[track.remoteUniqueId] = cleanA
            }
        }
        if changed > 0 { persist() }
        return changed
    }

    // MARK: - Sorting

    func sort(_ tracks: [AudioTrack], analyzer: MixtraxAudioAnalyzer) -> [AudioTrack] {
        switch sortOrder {
        case .dateAdded:
            return tracks.sorted { ($0.date ?? 0) > ($1.date ?? 0) }
        case .bpm:
            return tracks.sorted {
                let b0 = analyzer.bpm(for: $0) ?? 999
                let b1 = analyzer.bpm(for: $1) ?? 999
                return b0 != b1 ? b0 < b1 : displayTitle(for: $0) < displayTitle(for: $1)
            }
        case .title:
            return tracks.sorted { displayTitle(for: $0).localizedCaseInsensitiveCompare(displayTitle(for: $1)) == .orderedAscending }
        case .artist:
            return tracks.sorted { displayArtist(for: $0).localizedCaseInsensitiveCompare(displayArtist(for: $1)) == .orderedAscending }
        case .duration:
            return tracks.sorted { $0.duration > $1.duration }
        case .recent:
            return tracks.sorted { (lastPlayedAt[$0.remoteUniqueId] ?? 0) > (lastPlayedAt[$1.remoteUniqueId] ?? 0) }
        }
    }

    // MARK: - Cache Limit & Smart Pruning

    /// Deletes the oldest, least-recently-played non-favorite Telegram bot tracks until offline storage
    /// fits under `limitGB` (never deletes user-imported `bot:local:` files or Favorites!).
    @discardableResult
    func pruneOldestOfflineFiles(botSync: BotSyncService, limitGB: Int? = nil) -> Int {
        let capGB = limitGB ?? cacheLimitGB
        guard capGB > 0 else { return 0 }
        let capBytes = Int64(capGB) * 1_073_741_824
        guard botSync.offlineStorageBytes > capBytes else { return 0 }

        let candidates = botSync.downloadedTracks
            .filter { !$0.remoteUniqueId.hasPrefix("bot:local:") && !likedIds.contains($0.remoteUniqueId) }
            .sorted {
                let t0 = lastPlayedAt[$0.remoteUniqueId] ?? 0
                let t1 = lastPlayedAt[$1.remoteUniqueId] ?? 0
                if t0 != t1 { return t0 < t1 }
                return ($0.date ?? 0) < ($1.date ?? 0)
            }

        var removed = 0
        for track in candidates {
            guard botSync.offlineStorageBytes > capBytes else { break }
            botSync.deleteLocalCopy(for: track)
            removed += 1
        }
        return removed
    }

    private func persist() {
        let payload = PersistedMeta(
            likedIds: Array(likedIds),
            playlists: playlists,
            lastPlayedAt: lastPlayedAt,
            customTitles: customTitles,
            customArtists: customArtists,
            sortOrderRaw: sortOrder.rawValue,
            cacheLimitGB: cacheLimitGB
        )
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }
}
