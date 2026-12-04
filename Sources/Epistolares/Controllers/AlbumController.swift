import Fluent
import Vapor

struct AlbumController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.group("album") { $0.get("info", use: info) }
    }

    @Sendable
    func info(req: Request) async throws -> AlbumInfoResponseDTO {
        let query = try req.query.decode(AlbumInfoQuery.self)
        try await req.validateLastFMUsername(query.username)

        let (name, artistName): (String, String)
        if let id = query.id {
            let album = try await req.find(Album.self, id)
            (name, artistName) = (album.name, try await album.$artist.get(on: req.db).name)
        } else if let queryName = query.name, let artist = query.artist {
            (name, artistName) = (queryName, artist)
        } else {
            throw Abort(.badRequest, reason: "Provide either id or name and artist")
        }

        let catalog = req.catalog
        let artist = try await catalog.syncArtist(name: artistName, username: query.username).artist
        return try await catalog.syncAlbum(name: name, artist: artist, username: query.username).toDTO(db: req.db)
    }
}
