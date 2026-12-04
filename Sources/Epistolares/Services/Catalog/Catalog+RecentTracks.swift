import Fluent
import Foundation

extension Catalog {
    func recentTracks(username: String, limit: Int, page: Int) async throws -> RecentTracksResponseDTO {
        let start = ContinuousClock.now
        let recent = try await lastFM.recentTracks(username: username, limit: limit, page: page)
        let entries = recent.track ?? []
        // small enough for the scrobble cache to be bypassed
        let bypassScrobbleCache = limit <= 2

        // a track played twice resolves once, so concurrent syncs never race on the same rows
        var seen = Set<ScrobbleKey>()
        let unique = entries.map(ScrobbleKey.init).filter { seen.insert($0).inserted }
        let logger = logger
        let results = try await mapConcurrently(unique) { key -> TrackInfoResult? in
            do {
                return try await trackInfo(track: key.track, album: key.album, artist: key.artist, username: username, bypassScrobbleCache: bypassScrobbleCache)
            } catch LastFMError.notFound {
                logger.info("recent-tracks: entry unresolvable, returning raw scrobble data", metadata: ["track": .string(key.track), "artist": .string(key.artist)])
                return nil
            }
        }
        let resolved = Dictionary(zip(unique, results), uniquingKeysWith: { first, _ in first })

        let items = try await mapConcurrently(entries) { entry in
            let key = ScrobbleKey(entry)
            let nowPlaying = entry.attr?.nowplaying == "true"
            let playedAt = entry.date?.uts.value.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            guard let result = resolved[key] ?? nil else {
                return RecentTrackDTO.unresolved(
                    trackName: entry.name,
                    albumName: key.album,
                    artistName: key.artist,
                    cover: Cover.toCoverDTO(externalID: Cover.externalID(from: entry.image)),
                    nowPlaying: nowPlaying,
                    playedAt: playedAt
                )
            }
            return try await result.toRecentTrackDTO(scrobbledName: entry.name, db: db, nowPlaying: nowPlaying, playedAt: playedAt)
        }

        logger.info("resolved recent-tracks", metadata: ["username": .string(username), "count": .stringConvertible(items.count), "ms": .stringConvertible(start.elapsedMs)])
        return RecentTracksResponseDTO(
            page: recent.attr.page.value ?? page,
            totalPages: recent.attr.totalPages.value ?? 0,
            total: recent.attr.total.value ?? 0,
            items: items
        )
    }
}

private struct ScrobbleKey: Hashable, Sendable {
    let track: String
    let artist: String
    let album: String?

    init(_ entry: LFMRecentTracks.Entry) {
        track = entry.name
        artist = entry.artist.text
        album = entry.album?.text.isEmpty == false ? entry.album?.text : nil
    }
}
