import Fluent
import Foundation
import Vapor

struct ArtistInfoQuery: Content {
    var id: UUID?
    var name: String?
    var username: String?
}

struct ArtistBioDTO: Content {
    var summary: String
    var content: String
    var license: String
}

extension ArtistBioDTO {
    static func build(summary: String?, content: String?, license: String?) -> ArtistBioDTO? {
        guard let summary, let content, let license else { return nil }
        return ArtistBioDTO(summary: summary, content: content, license: license)
    }
}

struct SimilarArtistDTO: Content {
    var id: UUID
    var name: String
    var cover: CoverDTO?
}

struct ArtistInfoResponseDTO: Content {
    var id: UUID
    var name: String
    var aliases: [String]
    var mbid: String?
    var url: String
    var listeners: Int
    var scrobbles: Int
    var cover: CoverDTO?
    var tags: [String]
    var bio: ArtistBioDTO?
    var similarArtists: [SimilarArtistDTO]
    var userScrobbles: UserScrobbleDTO?
}

extension SyncedArtist {
    func toDTO(db: any Database) async throws -> ArtistInfoResponseDTO {
        let cover = try await artist.$cover.get(reload: true, on: db)
        let tags = try await artist.$tags.get(reload: true, on: db)
        let similarDTOs = try await artist.$similarArtists.query(on: db).with(\.$cover).all().map {
            SimilarArtistDTO(id: try $0.requireID(), name: $0.name, cover: $0.cover.toCoverDTO())
        }

        return ArtistInfoResponseDTO(
            id: try artist.requireID(),
            name: artist.name,
            aliases: artist.aliases,
            mbid: artist.mbid,
            url: artist.url,
            listeners: artist.listeners,
            scrobbles: artist.scrobbles,
            cover: cover.toCoverDTO(),
            tags: tags.map { $0.name },
            bio: .build(summary: artist.summary, content: artist.biography, license: artist.biographyLicense),
            similarArtists: similarDTOs,
            userScrobbles: scrobbles?.toDTO()
        )
    }
}
