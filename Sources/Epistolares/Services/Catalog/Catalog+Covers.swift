import Fluent
import Foundation

extension Cover {
    static let placeholderIDs: Set<String> = [
        "4128a6eb29f94943c9d206c08e625904",
        "c6f59c1e5e7240a4c0d427abd71f3dbb",
        "2a96cbd8b46e442fc41c2b86b821562f",
    ]

    static func externalID(from images: [LFMImage]?) -> String? {
        for image in (images ?? []).reversed() {
            guard !image.text.isEmpty, let url = URL(string: image.text) else { continue }
            let id = url.deletingPathExtension().lastPathComponent
            if !placeholderIDs.contains(id) { return id }
        }
        return nil
    }

    var isMissing: Bool {
        externalID.isEmpty || Self.placeholderIDs.contains(externalID)
    }
}

extension Catalog {
    func findOrCreateCover(externalID: String) async throws -> Cover {
        let find = { try await Cover.query(on: db).filter(\.$source == .lastfm).filter(\.$externalID == externalID).first() }
        if let existing = try await find() { return existing }
        return try await createOrFetchExisting(Cover(source: .lastfm, externalID: externalID), fetchExisting: find)
    }

    func cover(from images: [LFMImage]?) async throws -> Cover {
        try await findOrCreateCover(externalID: Cover.externalID(from: images) ?? "")
    }

    func hasCover(_ album: Album) async throws -> Bool {
        !(try await album.$cover.get(reload: true, on: db)).isMissing
    }

    func bestCoverID(album: Album?, artist: Artist) async throws -> Cover.IDValue {
        if let album {
            let albumCover = try await album.$cover.get(reload: true, on: db)
            if !albumCover.isMissing { return try albumCover.requireID() }
        }
        return artist.$cover.id
    }
}
