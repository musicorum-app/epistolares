import Fluent
import Foundation

extension Catalog {
    func recentTracks(username: String, limit: Int, page: Int) async throws -> RecentTracksResponseDTO {
        let start = ContinuousClock.now
        let recent = try await lastFM.recentTracks(username: username, limit: limit, page: page)
        // small enough for the scrobble cache to be bypassed
        let bypassScrobbleCache = limit <= 2
        let logger = logger

        let items = try await mapConcurrently(recent.track ?? []) { entry in
            let albumName = entry.album?.text.isEmpty == false ? entry.album?.text : nil
            let nowPlaying = entry.attr?.nowplaying == "true"
            let playedAt = entry.date?.uts.value.map { Date(timeIntervalSince1970: TimeInterval($0)) }

            do {
                let result = try await trackInfo(track: entry.name, album: albumName, artist: entry.artist.text, username: username, bypassScrobbleCache: bypassScrobbleCache)
                return try await result.toRecentTrackDTO(scrobbledName: entry.name, db: db, nowPlaying: nowPlaying, playedAt: playedAt)
            } catch LastFMError.notFound {
                logger.info("recent-tracks: entry unresolvable, returning raw scrobble data", metadata: ["track": .string(entry.name), "artist": .string(entry.artist.text)])
                return RecentTrackDTO.unresolved(
                    trackName: entry.name,
                    albumName: albumName,
                    artistName: entry.artist.text,
                    cover: Cover.toCoverDTO(externalID: Cover.externalID(from: entry.image)),
                    nowPlaying: nowPlaying,
                    playedAt: playedAt
                )
            }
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
