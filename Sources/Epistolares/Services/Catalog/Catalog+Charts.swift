import Fluent
import Foundation

private let chartsCache = InMemoryCache<String, ChartsResponseDTO>(ttl: 10 * 60)

extension Catalog {
    func charts(type: ChartType, username: String, period: ChartPeriod, limit: Int, page: Int) async throws -> ChartsResponseDTO {
        let cacheKey = "\(type.rawValue)|\(username.lowercased())|\(period.rawValue)|\(limit)|\(page)"
        if let cached = await chartsCache.get(cacheKey) {
            logger.debug("charts cache hit", metadata: ["key": .string(cacheKey)])
            return cached
        }
        logger.debug("charts cache miss", metadata: ["key": .string(cacheKey)])

        let start = ContinuousClock.now
        let (attr, items) = switch type {
        case .artist: try await artistChart(username: username, period: period, limit: limit, page: page)
        case .album: try await albumChart(username: username, period: period, limit: limit, page: page)
        case .track: try await trackChart(username: username, period: period, limit: limit, page: page)
        }

        let response = ChartsResponseDTO(
            page: attr.page.value ?? page,
            totalPages: attr.totalPages.value ?? 0,
            total: attr.total.value ?? 0,
            // last.fm's order isn't guaranteed
            items: items.sorted { $0.playCount > $1.playCount }
        )
        logger.info("resolved charts", metadata: [
            "type": .string(type.rawValue), "username": .string(username), "count": .stringConvertible(items.count), "ms": .stringConvertible(start.elapsedMs),
        ])

        await chartsCache.set(cacheKey, response)
        return response
    }

    func allCharts(username: String, period: ChartPeriod, limit: Int) async throws -> ChartsAllResponseDTO {
        async let artists = charts(type: .artist, username: username, period: period, limit: limit, page: 1)
        async let albums = charts(type: .album, username: username, period: period, limit: limit, page: 1)
        async let tracks = charts(type: .track, username: username, period: period, limit: limit, page: 1)
        return try await ChartsAllResponseDTO(artists: artists, albums: albums, tracks: tracks)
    }

    private func artistChart(username: String, period: ChartPeriod, limit: Int, page: Int) async throws -> (LFMChartAttr, [ChartEntryDTO]) {
        let chart = try await lastFM.topArtists(username: username, period: period.rawValue, limit: limit, page: page)
        return (chart.attr, try await entries(chart.artist, name: \.name, artist: { _ in nil }) { entry in
            let synced = try await syncArtist(name: entry.name, username: username, syncSimilar: false)
            return try await chartEntry(artist: nil, playCount: entry.playcount?.value, entity: synced.artist)
        })
    }

    private func albumChart(username: String, period: ChartPeriod, limit: Int, page: Int) async throws -> (LFMChartAttr, [ChartEntryDTO]) {
        let chart = try await lastFM.topAlbums(username: username, period: period.rawValue, limit: limit, page: page)
        return (chart.attr, try await entries(chart.album, name: \.name, artist: { $0.artist.name }) { entry in
            let artist = try await syncArtist(name: entry.artist.name, username: username, syncSimilar: false).artist
            let album = try await syncAlbum(name: entry.name, artist: artist, username: username).album
            return try await chartEntry(artist: artist.name, playCount: entry.playcount?.value, entity: album)
        })
    }

    private func trackChart(username: String, period: ChartPeriod, limit: Int, page: Int) async throws -> (LFMChartAttr, [ChartEntryDTO]) {
        let chart = try await lastFM.topTracks(username: username, period: period.rawValue, limit: limit, page: page)
        return (chart.attr, try await entries(chart.track, name: \.name, artist: { $0.artist.name }) { entry in
            let result = try await trackInfo(track: entry.name, album: nil, artist: entry.artist.name, username: username)
            return try await chartEntry(artist: result.artist.name, playCount: entry.playcount?.value, entity: result.track)
        })
    }

    private func entries<Entry: Sendable>(
        _ list: [Entry]?,
        name: @escaping @Sendable (Entry) -> String,
        artist: @escaping @Sendable (Entry) -> String?,
        _ resolve: @escaping @Sendable (Entry) async throws -> ChartEntryDTO
    ) async throws -> [ChartEntryDTO] {
        let logger = logger
        return try await mapConcurrently(list ?? []) { entry -> ChartEntryDTO? in
            do {
                return try await resolve(entry)
            } catch LastFMError.notFound {
                logger.info("charts: skipping unresolvable entry", metadata: ["name": .string(name(entry)), "artist": .string(artist(entry) ?? "-")])
                return nil
            }
        }.compactMap { $0 }
    }

    private func chartEntry(artist: String?, playCount: Int?, entity: some ChartEntity) async throws -> ChartEntryDTO {
        let cover = try await entity.cover(on: db)
        return ChartEntryDTO(id: entity.id ?? UUID(), name: entity.name, artist: artist, cover: cover.toCoverDTO(), playCount: playCount ?? 0)
    }
}

protocol ChartEntity {
    var id: UUID? { get }
    var name: String { get }
    func cover(on db: any Database) async throws -> Cover
}

extension Artist: ChartEntity {
    func cover(on db: any Database) async throws -> Cover { try await $cover.get(reload: true, on: db) }
}

extension Album: ChartEntity {
    func cover(on db: any Database) async throws -> Cover { try await $cover.get(reload: true, on: db) }
}

extension Track: ChartEntity {
    func cover(on db: any Database) async throws -> Cover { try await $cover.get(reload: true, on: db) }
}
