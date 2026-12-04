import Fluent
import Foundation

struct SyncedAlbum {
    let album: Album
    let scrobbles: UserScrobbles?
}

extension Catalog {
    func syncAlbum(name: String, artist: Artist, username: String?) async throws -> SyncedAlbum {
        let artistID = try artist.requireID()
        let find = { (name: String) in try await findAlbum(named: name, artist: artistID) }
        let existing = try await find(name)

        switch try await checkFreshness(existing, username: username, target: { .album(try $0.requireID()) }) {
        case .hit(let album, let scrobbles):
            logger.debug("syncAlbum cache hit", metadata: ["name": .string(name)])
            return SyncedAlbum(album: album, scrobbles: scrobbles)
        case .miss(let reason):
            logger.debug("syncAlbum cache miss: \(reason)", metadata: ["name": .string(name)])
        }

        let lastFM = lastFM
        let (info, userInfo) = try await fetchCanonicalAndUser(username: username) {
            try await lastFM.albumInfo(name: name, artist: artist.name, username: $0)
        }
        let cover = try await cover(from: info.image)
        let coverID = try cover.requireID()

        var album = existing ?? Album(name: info.name, url: info.url, listeners: 0, scrobbles: 0, artistID: artistID, coverID: coverID)
        var diff = FieldDiff(album, isNew: existing == nil)

        diff.set(\.name, info.name)
        diff.set(\.url, info.url)
        diff.set(\.mbid, info.mbid)
        diff.set(\.summary, LastFMNameCleaner.stripReadMoreLink(info.wiki?.summary))
        diff.set(\.biography, LastFMNameCleaner.stripReadMoreLink(info.wiki?.content))
        diff.set(\.biographyLicense, Self.ccLicense)
        if existing == nil || !cover.isMissing {
            diff.set(\.$cover.id, coverID)
        }
        if let listeners = info.listeners?.value { diff.set(\.listeners, listeners) }
        if let scrobbleCount = info.playcount?.value { diff.set(\.scrobbles, scrobbleCount) }

        if diff.changed {
            if existing == nil {
                album = try await createOrFetchExisting(album) { try await find(info.name) }
            } else {
                try await album.save(on: db)
            }
        }
        try await syncTags(info.tags?.tag, current: { try await album.$tags.get(on: db) }, attach: { try await album.$tags.attach($0, on: db) })

        let albumID = try album.requireID()
        try await syncTracklist(info.tracks?.track, album: albumID, artist: artistID, url: info.url, cover: coverID)

        let playCount = username == Self.serviceUsername ? info.userplaycount?.value : userInfo?.userplaycount?.value
        let scrobbles = try await syncScrobbles(username: username, target: .album(albumID), playCount: playCount, loved: nil)
        return SyncedAlbum(album: album, scrobbles: scrobbles)
    }

    // last.fm corrects names, so "weightless" has to find the stored "Weightless"
    func findAlbum(named name: String, artist artistID: UUID) async throws -> Album? {
        if let exact = try await Album.query(on: db).filter(\.$name == name).filter(\.$artist.$id == artistID).first() {
            return exact
        }
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        return try await Album.query(on: db).filter(\.$artist.$id == artistID).filter(\.$name, .custom("ILIKE"), escaped).first()
    }

    private func syncTracklist(_ entries: [LFMAlbum.AlbumTrack]?, album albumID: UUID, artist artistID: UUID, url: String, cover coverID: UUID) async throws {
        guard let entries else { return }
        let existingByName = try await Track.query(on: db).filter(\.$album.$id == albumID).all()
            .reduce(into: [String: Track]()) { $0[$1.name] = $1 }

        for entry in entries {
            let rank = entry.attr?.rank?.value ?? 0
            if let existing = existingByName[entry.name] {
                guard existing.rank != rank else { continue }
                existing.rank = rank
                try await existing.save(on: db)
            } else {
                try await Track(name: entry.name, url: url, duration: 0, rank: rank, listeners: 0, scrobbles: 0, artistID: artistID, albumID: albumID, coverID: coverID).save(on: db)
            }
        }
    }
}
