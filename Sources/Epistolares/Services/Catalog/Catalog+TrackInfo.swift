import Fluent
import Foundation

struct TrackInfoResult {
    let track: Track
    let trackScrobbles: UserScrobbles?
    let album: Album?
    let albumScrobbles: UserScrobbles?
    let artist: Artist
    let artistScrobbles: UserScrobbles?
}

extension Catalog {
    func trackInfo(
        track: String,
        album: String?,
        artist: String,
        username: String?,
        bypassScrobbleCache: Bool = false
    ) async throws -> TrackInfoResult {
        let cleanTrack = LastFMNameCleaner.cleanTrackName(track)
        let syncedArtist = try await syncArtist(name: artist, username: username)

        var syncedAlbum: SyncedAlbum?
        var matchedTrackName = cleanTrack

        if let album {
            // "X" and "X - EP"/"X - Single" can be genuinely distinct releases on Last.fm (not just
            // decorated names for the same album), so try the caller's exact string first and only
            // fall back to the cleaned name if that lookup fails.
            do {
                syncedAlbum = try await syncAlbum(name: album, artist: syncedArtist.artist, username: username)
            } catch LastFMError.notFound {
                let cleanedAlbum = LastFMNameCleaner.cleanAlbumName(album)
                guard cleanedAlbum != album else { throw LastFMError.notFound }
                syncedAlbum = try await syncAlbum(name: cleanedAlbum, artist: syncedArtist.artist, username: username)
            }
        } else if let discovered = try await discoverAlbum(cleanTrack: cleanTrack, originalTrack: track, artist: artist) {
            logger.debug("discovered album for track with no album given", metadata: ["track": .string(track), "artist": .string(artist), "album": .string(discovered.album)])
            syncedAlbum = try await syncAlbum(name: discovered.album, artist: syncedArtist.artist, username: username)
            matchedTrackName = discovered.trackName
        } else {
            logger.debug("no album could be discovered for track", metadata: ["track": .string(track), "artist": .string(artist)])
        }

        if let syncedAlbum {
            matchedTrackName = try await tracklistName(matching: cleanTrack, in: syncedAlbum.album) ?? track
        }

        let syncedTrack = try await syncTrack(
            name: matchedTrackName,
            scrobbleName: track,
            artist: syncedArtist.artist,
            album: syncedAlbum?.album,
            username: username,
            persistAlbumAssociation: album != nil,
            bypassScrobbleCache: bypassScrobbleCache
        )

        return TrackInfoResult(
            track: syncedTrack.track,
            trackScrobbles: syncedTrack.scrobbles,
            album: syncedAlbum?.album,
            albumScrobbles: syncedAlbum?.scrobbles,
            artist: syncedArtist.artist,
            artistScrobbles: syncedArtist.scrobbles
        )
    }

    private func tracklistName(matching cleanTrack: String, in album: Album) async throws -> String? {
        let tracks = try await Track.query(on: db).filter(\.$album.$id == album.requireID()).all()
        let target = cleanTrack.lowercased()
        let cleaned = tracks.map { ($0.name, LastFMNameCleaner.cleanTrackName($0.name).lowercased()) }
        if let exact = cleaned.first(where: { $0.1 == target }) { return exact.0 }
        let prefixed = cleaned.filter { $0.1.hasPrefix(target) }
        return prefixed.count == 1 ? prefixed[0].0 : nil
    }

    private func discoverAlbum(cleanTrack: String, originalTrack: String, artist: String) async throws -> (trackName: String, album: String)? {
        var info = try await trackInfoIfFound(name: cleanTrack, artist: artist)
        var resolvedName = cleanTrack

        if info?.album == nil {
            info = try await trackInfoIfFound(name: originalTrack, artist: artist)
            if info?.album != nil { resolvedName = originalTrack }
        }

        guard let albumTitle = info?.album?.title else { return nil }
        return (resolvedName, albumTitle)
    }

    private func trackInfoIfFound(name: String, artist: String) async throws -> LFMTrack? {
        do {
            return try await lastFM.trackInfo(name: name, artist: artist, username: Self.serviceUsername)
        } catch LastFMError.notFound {
            return nil
        }
    }
}
