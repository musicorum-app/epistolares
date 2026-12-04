import Fluent
import Foundation

struct SyncedTrack {
    let track: Track
    let scrobbles: UserScrobbles?
}

extension Catalog {
    /// - Parameter persistAlbumAssociation: When `false`, `album` was a best-effort guess (discovered,
    ///   not supplied by the caller, etc) and will not be written as the track's album.
    func syncTrack(name: String, scrobbleName: String? = nil, artist: Artist, album: Album?, username: String?, persistAlbumAssociation: Bool = true, bypassScrobbleCache: Bool = false) async throws -> SyncedTrack {
        let scrobbleName = scrobbleName ?? name
        let artistID = try artist.requireID()
        let albumID = persistAlbumAssociation ? try album?.requireID() : nil

        let existing = try await {
            let query = Track.query(on: db).filter(\.$name == name)
            if let albumID { return try await query.filter(\.$album.$id == albumID).first() }
            return try await query.filter(\.$artist.$id == artistID).first()
        }()

        switch try await checkFreshness(existing, username: username, bypassScrobbleCache: bypassScrobbleCache, target: { .track(try $0.requireID()) }) {
        case .hit(let track, let scrobbles):
            logger.debug("syncTrack cache hit", metadata: ["name": .string(name)])
            return SyncedTrack(track: track, scrobbles: scrobbles)
        case .miss(let reason):
            logger.debug("syncTrack cache miss: \(reason)", metadata: ["name": .string(name)])
        }

        async let canonicalInfo = lastFM.trackInfo(name: name, artist: artist.name, username: Self.serviceUsername)
        async let userInfoTask: LFMTrack? = {
            guard let username, username != Self.serviceUsername else { return nil }
            return try await lastFM.trackInfo(name: scrobbleName, artist: artist.name, username: username)
        }()
        let info = try await canonicalInfo
        let userInfo = if username == Self.serviceUsername { info } else { try await userInfoTask }
        let loved = userInfo?.userloved?.value.map { $0 == 1 }

        guard let track = existing ?? albumID.map({ newTrack(info, artist: artistID, album: $0, cover: album!.$cover.id) }) else {
            return SyncedTrack(track: try await transientTrack(info, artist: artist, album: album), scrobbles: username.map {
                UserScrobbles(username: $0, playCount: userInfo?.userplaycount?.value ?? 0, loved: loved)
            })
        }
        var diff = FieldDiff(track, isNew: existing == nil)

        diff.set(\.name, info.name)
        diff.set(\.url, info.url)
        diff.set(\.mbid, info.mbid)
        if let album, let albumID {
            diff.set(\.$album.id, albumID)
            let albumCover = try await album.$cover.get(reload: true, on: db)
            if existing == nil || !albumCover.isMissing {
                diff.set(\.$cover.id, try albumCover.requireID())
            }
        }
        if let duration = info.duration?.value { diff.set(\.duration, duration) }
        if let listeners = info.listeners?.value { diff.set(\.listeners, listeners) }
        if let scrobbleCount = info.playcount?.value { diff.set(\.scrobbles, scrobbleCount) }

        if diff.changed { try await track.save(on: db) }
        try await syncTags(info.toptags?.tag, current: { try await track.$tags.get(on: db) }, attach: { try await track.$tags.attach($0, on: db) })

        let scrobbles = try await syncScrobbles(username: username, target: .track(try track.requireID()), playCount: userInfo?.userplaycount?.value, loved: loved)
        return SyncedTrack(track: track, scrobbles: scrobbles)
    }

    private func newTrack(_ info: LFMTrack, artist artistID: UUID, album albumID: UUID, cover coverID: UUID) -> Track {
        Track(name: info.name, url: info.url, duration: 0, rank: 0, listeners: 0, scrobbles: 0, artistID: artistID, albumID: albumID, coverID: coverID)
    }

    // since no existing track is found, we dont save anything to the DB
    private func transientTrack(_ info: LFMTrack, artist: Artist, album: Album?) async throws -> Track {
        let artistID = try artist.requireID()
        return Track(
            name: info.name,
            mbid: info.mbid,
            url: info.url,
            duration: info.duration?.value ?? 0,
            rank: 0,
            listeners: info.listeners?.value ?? 0,
            scrobbles: info.playcount?.value ?? 0,
            artistID: artistID,
            albumID: artistID, // placeholder, never persisted
            coverID: try await bestCoverID(album: album, artist: artist)
        )
    }
}
