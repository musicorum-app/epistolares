import Fluent
import FluentSQL

// the unique index leads with name, so lookups by artist alone scanned the table
struct AddAlbumArtistIndex: AsyncMigration {
    func prepare(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("CREATE INDEX IF NOT EXISTS albums_artist_id_idx ON albums (artist_id)").run()
    }

    func revert(on database: any Database) async throws {
        guard let sql = database as? any SQLDatabase else { return }
        try await sql.raw("DROP INDEX IF EXISTS albums_artist_id_idx").run()
    }
}
