import Fluent
import Vapor

struct ArtistController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.group("artist") { $0.get("info", use: info) }
    }

    @Sendable
    func info(req: Request) async throws -> ArtistInfoResponseDTO {
        let query = try req.query.decode(ArtistInfoQuery.self)
        try await req.validateLastFMUsername(query.username)

        let name: String
        if let id = query.id {
            name = try await req.find(Artist.self, id).name
        } else if let queryName = query.name {
            name = queryName
        } else {
            throw Abort(.badRequest, reason: "Provide either id or name")
        }

        return try await req.catalog.syncArtist(name: name, username: query.username).toDTO(db: req.db)
    }
}
