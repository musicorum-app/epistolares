import Fluent
import Foundation
import Vapor

// entities cached in the database, synced from last.fm when missing or stale
struct Catalog: Sendable {
    static let entityTTL: TimeInterval = 24 * 60 * 60
    static let scrobbleTTL: TimeInterval = 5 * 60

    /// Last.fm is going to change how this works in the future!
    static let serviceUsername = Environment.get("SYSTEM_USERNAME") ?? "rj"

    static let ccLicense = "User-contributed text is available under the Creative Commons By-SA License; additional terms may apply."

    let db: any Database
    let lastFM: any LastFMClientProtocol
    var logger = Logger(label: "resources.catalog")

    static func isStale(_ date: Date?, ttl: TimeInterval) -> Bool {
        guard let date else { return true }
        return Date().timeIntervalSince(date) > ttl
    }

    func fetchCanonicalAndUser<Info: Sendable>(
        username: String?,
        trackScrobbles: Bool = true,
        _ fetch: @Sendable @escaping (String) async throws -> Info
    ) async throws -> (canonical: Info, user: Info?) {
        async let canonical = fetch(Self.serviceUsername)
        async let user: Info? = {
            guard let username, trackScrobbles, username != Self.serviceUsername else { return nil }
            return try await fetch(username)
        }()
        return (try await canonical, try await user)
    }

    func createOrFetchExisting<M: Model>(_ model: M, fetchExisting: () async throws -> M?) async throws -> M {
        do {
            try await model.save(on: db)
            return model
        } catch {
            guard (error as? any DatabaseError)?.isConstraintFailure == true, let existing = try await fetchExisting() else { throw error }
            logger.debug("lost a create race, using the row a concurrent sync inserted", metadata: ["model": .string(String(describing: M.self))])
            return existing
        }
    }

    func attachIgnoringDuplicate(_ attach: () async throws -> Void) async throws {
        do {
            try await attach()
        } catch {
            guard (error as? any DatabaseError)?.isConstraintFailure == true else { throw error }
            logger.debug("a concurrent sync already attached this pair")
        }
    }
}

extension Request {
    var catalog: Catalog { Catalog(db: db, lastFM: application.lastFM, logger: logger) }
}

/// Tracks whether any field actually differs from Last.fm's canonical value, so a `save()`
/// can be skipped entirely when a sync turns out to be a no-op.
struct FieldDiff<M: AnyObject> {
    let model: M
    private(set) var changed: Bool

    init(_ model: M, isNew: Bool) {
        self.model = model
        self.changed = isNew
    }

    mutating func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<M, Value>, _ newValue: Value) {
        guard model[keyPath: keyPath] != newValue else { return }
        model[keyPath: keyPath] = newValue
        changed = true
    }

    mutating func markDirty() {
        changed = true
    }
}
