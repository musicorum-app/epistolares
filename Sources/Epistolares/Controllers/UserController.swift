import Fluent
import Vapor

struct UserController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        routes.group("user") { group in
            group.get("charts", use: charts)
            group.get("charts", "all", use: chartsAll)
            group.get("recent-tracks", use: recentTracks)
        }
    }

    @Sendable
    func charts(req: Request) async throws -> ChartsResponseDTO {
        let query = try req.query.decode(ChartsQuery.self)
        try await req.validateLastFMUsername(query.username)
        let page = Page(limit: query.limit, page: query.page, defaultLimit: 50)
        return try await req.catalog.charts(type: query.type, username: query.username, period: query.period, limit: page.limit, page: page.page)
    }

    @Sendable
    func chartsAll(req: Request) async throws -> ChartsAllResponseDTO {
        let query = try req.query.decode(ChartsAllQuery.self)
        try await req.validateLastFMUsername(query.username)
        let page = Page(limit: query.limit, page: 1, defaultLimit: 50)
        return try await req.catalog.allCharts(username: query.username, period: query.period, limit: page.limit)
    }

    @Sendable
    func recentTracks(req: Request) async throws -> RecentTracksResponseDTO {
        let query = try req.query.decode(RecentTracksQuery.self)
        try await req.validateLastFMUsername(query.username)
        let page = Page(limit: query.limit, page: query.page, defaultLimit: 5)
        return try await req.catalog.recentTracks(username: query.username, limit: page.limit, page: page.page)
    }
}

struct Page {
    let limit: Int
    let page: Int

    init(limit: Int?, page: Int?, defaultLimit: Int, maxLimit: Int = 100) {
        self.limit = min(max(limit ?? defaultLimit, 1), maxLimit)
        self.page = max(page ?? 1, 1)
    }
}

extension Request {
    func find<M: Model>(_ type: M.Type, _ id: M.IDValue) async throws -> M {
        guard let model = try await M.find(id, on: db) else { throw Abort(.notFound) }
        return model
    }
}
