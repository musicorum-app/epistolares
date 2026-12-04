import Fluent
import Vapor

struct TrackInfoController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.group("track") { $0.get("info", use: info) }
    }

    @Sendable
    func info(req: Request) async throws -> TrackInfoResponseDTO {
        let query = try req.query.decode(TrackInfoQuery.self)
        try await req.validateLastFMUsername(query.username)

        let (trackName, albumName, artistName): (String, String?, String)
        if let id = query.id {
            let track = try await req.find(Track.self, id)
            async let artist = track.$artist.get(on: req.db)
            async let album = track.$album.get(on: req.db)
            (trackName, albumName, artistName) = (track.name, try await album.name, try await artist.name)
        } else if let track = query.track, let artist = query.artist {
            (trackName, albumName, artistName) = (track, query.album, artist)
        } else {
            throw Abort(.badRequest, reason: "Provide either id or track and artist")
        }

        let result = try await req.catalog.trackInfo(track: trackName, album: albumName, artist: artistName, albumArtist: query.albumArtist, username: query.username)
        return try await result.toDTO(displayName: trackName, db: req.db)
    }
}
