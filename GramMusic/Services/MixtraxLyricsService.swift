import Foundation
import Observation

struct MixtraxLyricLine: Codable, Identifiable, Equatable, Sendable {
    var id: Int { Int((time * 100).rounded()) }
    let time: Double
    let text: String
}

struct MixtraxLyricsPayload: Codable, Sendable {
    let trackId: String
    let synced: [MixtraxLyricLine]
    let plain: String?
    let source: String
    let fetchedAt: TimeInterval
}

/// Fetches synced LRC lyrics from LRCLIB and caches them permanently on device for offline viewing.
@MainActor
@Observable
final class MixtraxLyricsService {
    private(set) var isLoading = false
    private(set) var currentPayload: MixtraxLyricsPayload?
    private(set) var lastError: String?

    private let cacheDir: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("BotSync/lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir
    }

    func loadLyrics(for track: AudioTrack, title: String, artist: String, isOffline: Bool) async {
        lastError = nil
        let cacheFile = cacheURL(for: track.remoteUniqueId)
        if let data = try? Data(contentsOf: cacheFile),
           let cached = try? JSONDecoder().decode(MixtraxLyricsPayload.self, from: data) {
            currentPayload = cached
            return
        }

        if isOffline {
            currentPayload = nil
            lastError = "Offline · connect once to cache lyrics for this song."
            return
        }

        isLoading = true
        defer { isLoading = false }

        let cleanTitle = MixtraxLibraryStore.autoCleanString(title)
        let cleanArtist = MixtraxLibraryStore.autoCleanString(artist)

        // 1. Exact lookup on LRCLIB
        if let payload = await fetchExact(trackId: track.remoteUniqueId, title: cleanTitle, artist: cleanArtist, duration: track.duration) {
            save(payload, to: cacheFile)
            currentPayload = payload
            return
        }

        // 2. Fallback search query on LRCLIB
        if let payload = await fetchSearch(trackId: track.remoteUniqueId, title: cleanTitle, artist: cleanArtist) {
            save(payload, to: cacheFile)
            currentPayload = payload
            return
        }

        currentPayload = nil
        lastError = "No lyrics found on LRCLIB for \"\(cleanTitle)\"."
    }

    func cachedCount() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []).count
    }

    private func fetchExact(trackId: String, title: String, artist: String, duration: Int) async -> MixtraxLyricsPayload? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist == "Unknown Artist" || artist == "On This iPhone" ? "" : artist)
        ]
        if duration > 0 { items.append(URLQueryItem(name: "duration", value: String(duration))) }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let record = try? JSONDecoder().decode(LRCLibRecord.self, from: data) else { return nil }
        return buildPayload(trackId: trackId, from: record)
    }

    private func fetchSearch(trackId: String, title: String, artist: String) async -> MixtraxLyricsPayload? {
        let query = (artist == "Unknown Artist" || artist == "On This iPhone" || artist.isEmpty)
            ? title
            : "\(title) \(artist)"
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps?.url else { return nil }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let list = try? JSONDecoder().decode([LRCLibRecord].self, from: data),
              let best = list.first(where: { !($0.syncedLyrics ?? "").isEmpty }) ?? list.first else { return nil }
        return buildPayload(trackId: trackId, from: best)
    }

    private func buildPayload(trackId: String, from record: LRCLibRecord) -> MixtraxLyricsPayload? {
        let synced = Self.parseLRC(record.syncedLyrics ?? "")
        let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !synced.isEmpty || !(plain ?? "").isEmpty else { return nil }
        return MixtraxLyricsPayload(
            trackId: trackId,
            synced: synced,
            plain: plain,
            source: "LRCLIB",
            fetchedAt: Date().timeIntervalSince1970
        )
    }

    private func save(_ payload: MixtraxLyricsPayload, to url: URL) {
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func cacheURL(for trackId: String) -> URL {
        let safe = trackId.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return cacheDir.appendingPathComponent("\(safe).json")
    }

    static func parseLRC(_ lrc: String) -> [MixtraxLyricLine] {
        guard !lrc.isEmpty else { return [] }
        let pattern = #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#
        guard let rx = try? NSRegularExpression(pattern: pattern) else { return [] }
        var lines: [MixtraxLyricLine] = []

        for rawLine in lrc.split(separator: "\n") {
            let lineStr = String(rawLine)
            let ns = lineStr as NSString
            let matches = rx.matches(in: lineStr, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let text = ns.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            for m in matches {
                let minStr = ns.substring(with: m.range(at: 1))
                let secStr = ns.substring(with: m.range(at: 2))
                var frac: Double = 0
                if m.range(at: 3).location != NSNotFound {
                    let fStr = ns.substring(with: m.range(at: 3))
                    let divisor = pow(10.0, Double(fStr.count))
                    frac = (Double(fStr) ?? 0) / divisor
                }
                let t = (Double(minStr) ?? 0) * 60.0 + (Double(secStr) ?? 0) + frac
                lines.append(MixtraxLyricLine(time: t, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    private struct LRCLibRecord: Codable {
        let syncedLyrics: String?
        let plainLyrics: String?
    }
}
