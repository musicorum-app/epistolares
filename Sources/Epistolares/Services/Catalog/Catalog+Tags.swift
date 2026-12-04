import Fluent

extension Catalog {
    func findOrCreateTag(name: String, url: String) async throws -> Tag {
        let find = { try await Tag.query(on: db).filter(\.$name == name).first() }
        if let existing = try await find() { return existing }
        return try await createOrFetchExisting(Tag(name: name, url: url), fetchExisting: find)
    }

    /// Attaches any tags that aren't already attached.
    func syncTags(_ tags: [LFMTag]?, current: () async throws -> [Tag], attach: (Tag) async throws -> Void) async throws {
        guard let tags, !tags.isEmpty else { return }
        let currentNames = Set(try await current().map { $0.name.lowercased() })
        for info in tags where !currentNames.contains(info.name.lowercased()) {
            let tag = try await findOrCreateTag(name: info.name, url: info.url)
            try await attachIgnoringDuplicate { try await attach(tag) }
        }
    }
}
