import Fluent
import FluentSQL
import Foundation

struct SyncedArtist {
    let artist: Artist
    let scrobbles: UserScrobbles?
}

extension Catalog {
    // TODO: syncTags and syncSimilarArtists: detach old artists and tags
    func findArtist(nameOrAlias name: String) async throws -> Artist? {
        if let exact = try await Artist.query(on: db).filter(\.$name == name).first() {
            return exact
        }
        guard let sql = db as? any SQLDatabase else {
            return try await Artist.query(on: db).all().first { $0.aliases.contains { $0.lowercased() == name.lowercased() } }
        }
        struct IDRow: Decodable { let id: UUID }
        let match = try await sql.raw("""
            SELECT id FROM artists
            WHERE EXISTS (SELECT 1 FROM unnest(aliases) AS alias WHERE lower(alias) = lower(\(bind: name)))
            LIMIT 1
            """).first(decoding: IDRow.self)
        guard let match else { return nil }
        return try await Artist.find(match.id, on: db)
    }

    /// - Parameter trackScrobbles: When `false`, `username` is only along for the ride to get a real
    ///   (non-placeholder) image out of Last.fm, without writing to `UserScrobbles`.
    func syncArtist(name: String, username: String?, syncSimilar: Bool = true, trackScrobbles: Bool = true) async throws -> SyncedArtist {
        let existing = try await findArtist(nameOrAlias: name)

        switch try await checkFreshness(existing, username: username, trackScrobbles: trackScrobbles, target: { .artist(try $0.requireID()) }) {
        case .hit(let artist, let scrobbles):
            logger.debug("syncArtist cache hit", metadata: ["name": .string(name)])
            return SyncedArtist(artist: artist, scrobbles: scrobbles)
        case .miss(let reason):
            logger.debug("syncArtist cache miss: \(reason)", metadata: ["name": .string(name)])
        }

        let lastFM = lastFM
        let (info, userInfo) = try await fetchCanonicalAndUser(username: username, trackScrobbles: trackScrobbles) {
            try await lastFM.artistInfo(name: name, username: $0)
        }
        let cover = try await cover(from: info.image)
        let coverID = try cover.requireID()

        var artist = existing ?? Artist(name: info.name, url: info.url, externalID: cover.externalID, listeners: 0, scrobbles: 0, coverID: coverID)
        var diff = FieldDiff(artist, isNew: existing == nil)

        diff.set(\.name, info.name)
        if info.name != name && !artist.aliases.contains(where: { $0.lowercased() == name.lowercased() }) {
            artist.aliases.append(name)
            diff.markDirty()
        }
        diff.set(\.url, info.url)
        diff.set(\.mbid, info.mbid)
        diff.set(\.summary, LastFMNameCleaner.stripReadMoreLink(info.bio?.summary))
        diff.set(\.biography, LastFMNameCleaner.stripReadMoreLink(info.bio?.content))
        diff.set(\.biographyLicense, Self.ccLicense)
        // never regress a real cover back to a placeholder
        if existing == nil || !cover.isMissing {
            diff.set(\.externalID, cover.externalID)
            diff.set(\.$cover.id, coverID)
        }
        if let listeners = info.stats?.listeners?.value { diff.set(\.listeners, listeners) }
        if let scrobbleCount = info.stats?.playcount?.value { diff.set(\.scrobbles, scrobbleCount) }

        if diff.changed {
            if existing == nil {
                artist = try await createOrFetchExisting(artist) { try await findArtist(nameOrAlias: info.name) }
            } else {
                try await artist.save(on: db)
            }
        }
        try await syncTags(info.tags?.tag, current: { try await artist.$tags.get(on: db) }, attach: { try await artist.$tags.attach($0, on: db) })
        if syncSimilar {
            try await syncSimilarArtists(info.similar?.artist, of: artist)
        }

        var scrobbles: UserScrobbles?
        if trackScrobbles {
            let playCount = username == Self.serviceUsername ? info.stats?.userplaycount?.value : userInfo?.stats?.userplaycount?.value
            scrobbles = try await syncScrobbles(username: username, target: .artist(try artist.requireID()), playCount: playCount, loved: nil)
        }
        return SyncedArtist(artist: artist, scrobbles: scrobbles)
    }

    /// Attaches any similar artists Last.fm reports that aren't already attached.
    private func syncSimilarArtists(_ similar: [LFMArtist.SimilarArtist]?, of artist: Artist) async throws {
        guard let similar, !similar.isEmpty else { return }
        let artistID = try artist.requireID()
        let current = Set(try await artist.$similarArtists.get(reload: true, on: db).map { $0.name.lowercased() })

        for entry in similar where !current.contains(entry.name.lowercased()) {
            let other = try await syncArtist(name: entry.name, username: Self.serviceUsername, syncSimilar: false, trackScrobbles: false).artist
            guard try other.requireID() != artistID else { continue }
            logger.debug("attaching newly-discovered similar artist", metadata: ["artist": .string(artist.name), "similar": .string(other.name)])
            try await attachIgnoringDuplicate { try await artist.$similarArtists.attach(other, on: db) }
        }
    }
}
