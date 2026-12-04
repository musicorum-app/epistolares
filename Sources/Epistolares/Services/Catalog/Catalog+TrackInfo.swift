import Fluent
import Foundation

struct TrackInfoResult {
    let track: Track
    let trackScrobbles: UserScrobbles?
    let album: Album?
    let albumScrobbles: UserScrobbles?
    let artist: Artist
    let artistScrobbles: UserScrobbles?
    /// borrowed from the credited artist's release when the album under the main artist has no art; never persisted
    var fallbackCover: Cover? = nil
}

extension Catalog {
    func trackInfo(
        track: String,
        album: String?,
        artist: String,
        albumArtist: String? = nil,
        username: String?,
        bypassScrobbleCache: Bool = false
    ) async throws -> TrackInfoResult {
        let cleanTrack = LastFMNameCleaner.cleanTrackName(track)
        let syncedArtist = try await syncArtist(name: artist, username: username)

        var syncedAlbum: SyncedAlbum?
        var matchedTrackName = cleanTrack
        var fallbackCover: Cover?

        if let album, let explicit = try await resolveAlbum(named: album, artist: syncedArtist.artist, username: username) {
            syncedAlbum = explicit
            if let albumArtist, albumArtist.lowercased() != artist.lowercased(),
               try await !hasCover(explicit.album) {
                fallbackCover = try await creditedCover(album: album, albumArtist: albumArtist)
            }
        } else if let discovered = try await discoverAlbum(cleanTrack: cleanTrack, originalTrack: track, artist: artist) {
            logger.debug("discovered album for track with no album given", metadata: ["track": .string(track), "artist": .string(artist), "album": .string(discovered.album)])
            syncedAlbum = try await syncAlbum(name: discovered.album, artist: syncedArtist.artist, username: username)
            matchedTrackName = discovered.trackName
        } else {
            logger.debug("no album could be discovered for track", metadata: ["track": .string(track), "artist": .string(artist)])
        }

        // a discovered album is only a guess, so only a confirmed one is stored as the track's album
        let albumIsConfirmed = album != nil && syncedAlbum != nil
        if let syncedAlbum {
            matchedTrackName = try await tracklistName(matching: cleanTrack, in: syncedAlbum.album) ?? track
        }

        let syncedTrack = try await syncTrack(
            name: matchedTrackName,
            scrobbleName: track,
            artist: syncedArtist.artist,
            album: syncedAlbum?.album,
            username: username,
            persistAlbumAssociation: albumIsConfirmed,
            bypassScrobbleCache: bypassScrobbleCache
        )

        return TrackInfoResult(
            track: syncedTrack.track,
            trackScrobbles: syncedTrack.scrobbles,
            album: syncedAlbum?.album,
            albumScrobbles: syncedAlbum?.scrobbles,
            artist: syncedArtist.artist,
            artistScrobbles: syncedArtist.scrobbles,
            fallbackCover: fallbackCover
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

    // apple music scrobbles create cover-less "x - single" albums next to the real "x", which can also be a distinct release
    private func resolveAlbum(named name: String, artist: Artist, username: String?) async throws -> SyncedAlbum? {
        let exact = try await syncAlbumIfFound(name: name, artist: artist, username: username)
        if let exact, try await hasCover(exact.album) { return exact }

        let cleaned = LastFMNameCleaner.cleanAlbumName(name)
        if cleaned != name, let clean = try await syncAlbumIfFound(name: cleaned, artist: artist, username: username) {
            if exact == nil { return clean }
            if try await hasCover(clean.album) { return clean }
        }
        return exact
    }

    private func creditedCover(album: String, albumArtist: String) async throws -> Cover? {
        guard let credited = try? await syncArtist(name: albumArtist, username: nil, syncSimilar: false, trackScrobbles: false) else { return nil }
        for name in Set([album, LastFMNameCleaner.cleanAlbumName(album)]) {
            guard let synced = try await syncAlbumIfFound(name: name, artist: credited.artist, username: nil) else { continue }
            let cover = try await synced.album.$cover.get(reload: true, on: db)
            if !cover.isMissing { return cover }
        }
        return nil
    }

    private func syncAlbumIfFound(name: String, artist: Artist, username: String?) async throws -> SyncedAlbum? {
        do {
            return try await syncAlbum(name: name, artist: artist, username: username)
        } catch LastFMError.notFound {
            return nil
        }
    }

    private func discoverAlbum(cleanTrack: String, originalTrack: String, artist: String) async throws -> (trackName: String, album: String)? {
        var info = try await trackInfoIfFound(name: cleanTrack, artist: artist)
        var resolvedName = cleanTrack

        if info?.album == nil, originalTrack != cleanTrack {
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
