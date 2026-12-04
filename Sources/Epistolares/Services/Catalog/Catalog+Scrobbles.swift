import Fluent
import Foundation

/// Which single entity a `UserScrobbles` row is for.
enum ScrobbleTarget {
    case artist(UUID)
    case album(UUID)
    case track(UUID)

    var ids: (artist: UUID?, album: UUID?, track: UUID?) {
        switch self {
        case .artist(let id): (id, nil, nil)
        case .album(let id): (nil, id, nil)
        case .track(let id): (nil, nil, id)
        }
    }
}

protocol HasUpdatedAt {
    var updatedAt: Date? { get }
}

extension Artist: HasUpdatedAt {}
extension Album: HasUpdatedAt {}
extension Track: HasUpdatedAt {}

enum FreshnessCheck<Entity> {
    case hit(Entity, UserScrobbles?)
    case miss(reason: String)
}

extension Catalog {
    func findScrobbles(username: String, target: ScrobbleTarget) async throws -> UserScrobbles? {
        let ids = target.ids
        var query = UserScrobbles.query(forUsername: username, on: db)
        query = ids.artist.map { query.filter(\.$artist.$id == $0) } ?? query.filter(\.$artist.$id == nil)
        query = ids.album.map { query.filter(\.$album.$id == $0) } ?? query.filter(\.$album.$id == nil)
        query = ids.track.map { query.filter(\.$track.$id == $0) } ?? query.filter(\.$track.$id == nil)
        return try await query.first()
    }

    func syncScrobbles(username: String?, target: ScrobbleTarget, playCount: Int?, loved: Bool?) async throws -> UserScrobbles? {
        guard let username else { return nil }
        let ids = target.ids
        let existing = try await findScrobbles(username: username, target: target)
        let record = existing ?? UserScrobbles(username: username, playCount: 0, artistID: ids.artist, albumID: ids.album, trackID: ids.track)
        record.playCount = playCount ?? existing?.playCount ?? 0
        record.loved = loved
        try await record.save(on: db)
        return record
    }

    func checkFreshness<Entity: HasUpdatedAt>(
        _ existing: Entity?,
        username: String?,
        trackScrobbles: Bool = true,
        bypassScrobbleCache: Bool = false,
        target: (Entity) throws -> ScrobbleTarget
    ) async throws -> FreshnessCheck<Entity> {
        guard let existing, !Self.isStale(existing.updatedAt, ttl: Self.entityTTL) else {
            return .miss(reason: "entity missing or stale")
        }
        guard let username, trackScrobbles else { return .hit(existing, nil) }
        if bypassScrobbleCache { return .miss(reason: "scrobble cache bypassed") }
        let scrobbles = try await findScrobbles(username: username, target: try target(existing))
        return Self.isStale(scrobbles?.updatedAt, ttl: Self.scrobbleTTL) ? .miss(reason: "scrobbles stale") : .hit(existing, scrobbles)
    }
}
