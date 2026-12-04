import Fluent
import Foundation
import Vapor

struct TrackInfoQuery: Content {
    var id: UUID?
    var track: String?
    var album: String?
    var artist: String?
    /// the release's full credit when `artist` is just its main artist, e.g. "A & B" for "A"
    var albumArtist: String?
    var username: String?
}

struct UserScrobbleDTO: Content {
    var playCount: Int
}

struct TrackScrobbleDTO: Content {
    var playCount: Int
    var loved: Bool
}

struct AlbumTrackDTO: Content {
    var id: UUID
    var name: String
    var rank: Int
}

struct EntityInfoDTO: Content {
    var id: UUID
    var name: String
    var listeners: Int
    var scrobbles: Int
    var cover: CoverDTO?
    var tags: [String]
    var userScrobbles: UserScrobbleDTO?
    var tracks: [AlbumTrackDTO]?
}

/// Same shape as `EntityInfoDTO`, but for the `track` slot specifically -- carries `loved` via
/// `TrackScrobbleDTO`, and never a nested tracklist.
struct TrackEntityInfoDTO: Content {
    var id: UUID
    var name: String
    var listeners: Int
    var scrobbles: Int
    var cover: CoverDTO?
    var tags: [String]
    var userScrobbles: TrackScrobbleDTO?
}

struct TrackInfoResponseDTO: Content {
    var track: TrackEntityInfoDTO
    var album: EntityInfoDTO?
    var artist: EntityInfoDTO
}

extension UserScrobbles {
    func toDTO() -> UserScrobbleDTO {
        UserScrobbleDTO(playCount: playCount)
    }

    func toTrackDTO() -> TrackScrobbleDTO {
        TrackScrobbleDTO(playCount: playCount, loved: loved ?? false)
    }
}

extension TrackInfoResult {
    func toDTO(displayName: String, db: any Database) async throws -> TrackInfoResponseDTO {
        async let artistCover = artist.$cover.get(reload: true, on: db)
        async let artistTags = artist.$tags.get(reload: true, on: db)

        async let albumCover = album?.$cover.get(reload: true, on: db)
        async let albumTags = album?.$tags.get(reload: true, on: db)
        async let albumTracks: [Track] = {
            guard let album, let albumID = try? album.requireID() else { return [] }
            return try await Track.query(on: db)
                .filter(\.$album.$id == albumID)
                .sort(\.$rank)
                .all()
        }()

        async let trackCover = track.$cover.get(reload: true, on: db)
        async let trackTags: [Tag] = track.id != nil ? track.$tags.get(reload: true, on: db) : []

        let artistDTO = EntityInfoDTO(
            id: try artist.requireID(),
            name: artist.name,
            listeners: artist.listeners,
            scrobbles: artist.scrobbles,
            cover: try await artistCover.toCoverDTO(),
            tags: try await artistTags.map { $0.name },
            userScrobbles: artistScrobbles?.toDTO()
        )

        var albumDTO: EntityInfoDTO?
        let ownAlbumCover = (try await albumCover)?.toCoverDTO()
        if let album {
            albumDTO = EntityInfoDTO(
                id: try album.requireID(),
                name: album.name,
                listeners: album.listeners,
                scrobbles: album.scrobbles,
                cover: ownAlbumCover ?? fallbackCover?.toCoverDTO(),
                tags: (try await albumTags)?.map { $0.name } ?? [],
                userScrobbles: albumScrobbles?.toDTO(),
                tracks: try await albumTracks.map { AlbumTrackDTO(id: $0.id ?? UUID(), name: $0.name, rank: $0.rank) }
            )
        }

        let ownTrackCover = try await trackCover.toCoverDTO()
        let resolvedTrackCover = fallbackCover?.toCoverDTO() ?? ownTrackCover
        let trackDTO = TrackEntityInfoDTO(
            id: track.id ?? UUID(),
            name: displayName,
            listeners: track.listeners,
            scrobbles: track.scrobbles,
            cover: resolvedTrackCover,
            tags: try await trackTags.map { $0.name },
            userScrobbles: trackScrobbles?.toTrackDTO()
        )

        return TrackInfoResponseDTO(track: trackDTO, album: albumDTO, artist: artistDTO)
    }
}
