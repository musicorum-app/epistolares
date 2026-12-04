import Crypto
import Foundation
import NIOFoundationCompat
import Vapor

protocol LastFMClientProtocol: Sendable {
    func artistInfo(name: String, username: String?) async throws -> LFMArtist
    func albumInfo(name: String, artist: String, username: String?) async throws -> LFMAlbum
    func trackInfo(name: String, artist: String, username: String?) async throws -> LFMTrack
    /// Throws `LastFMError.notFound` if username is invalid
    func validateUsername(_ username: String) async throws
    func topArtists(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopArtists
    func topAlbums(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopAlbums
    func topTracks(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopTracks
    func recentTracks(username: String, limit: Int, page: Int) async throws -> LFMRecentTracks
    func verifySession(sessionKey: String) async throws -> String
}

struct LastFMClient: LastFMClientProtocol, Sendable {
    private static let baseURL = "https://ws.audioscrobbler.com/2.0/"
    private static let logger = Logger(label: "resources.lastfm")

    let client: any Client
    let apiKey: String
    let apiSecret: String

    // TODO: customize this via env?
    private static let retryDelaysMs: [UInt64] = [150, 300]

    private func call<T: Decodable>(method: String, params: [String: String], as type: T.Type) async throws -> T {
        var query = params
        query["method"] = method
        query["api_key"] = apiKey
        query["format"] = "json"

        let start = ContinuousClock.now
        defer {
            Self.logger.debug("Last.fm \(method)", metadata: ["ms": .stringConvertible(start.elapsedMs)])
        }

        let maxAttempt = Self.retryDelaysMs.count
        for attempt in 0...maxAttempt {
            do {
                return try await attemptCall(method: method, query: query, as: type)
            } catch {
                guard Self.isTransient(error), attempt < maxAttempt else { throw error }
                Self.logger.warning("Last.fm \(method): retrying", metadata: ["attempt": .stringConvertible(attempt + 1)])
                try await Task.sleep(nanoseconds: Self.retryDelaysMs[attempt] * 1_000_000)
            }
        }
        preconditionFailure("loop should return or throw???")
    }

    // last.fm codes 8, 11 and 16 are "operation failed", "service offline" and "temporarily unavailable"
    static func isTransient(_ error: any Error) -> Bool {
        switch error {
        case LastFMError.apiError(let code, _): [8, 11, 16].contains(code)
        case LastFMError.badStatus(let status): status >= 500
        case is LastFMError, is CancellationError, is DecodingError: false
        default: true
        }
    }

    private func attemptCall<T: Decodable>(method: String, query: [String: String], as type: T.Type) async throws -> T {
        let response = try await client.get(URI(string: Self.baseURL)) { req in
            try req.query.encode(query)
        }

        guard let body = response.body else { throw LastFMError.invalidResponse }
        let data = Data(buffer: body)

        if let error = try? JSONDecoder().decode(LFMErrorResponse.self, from: data) {
            switch error.error {
            case 6: throw LastFMError.notFound
            case 4, 9: throw LastFMError.unauthorized // auth failed / invalid session key
            default: throw LastFMError.apiError(code: error.error, message: error.message)
            }
        }
        guard response.status.code < 400 else { throw LastFMError.badStatus(response.status.code) }

        return try JSONDecoder().decode(T.self, from: data)
    }

    private func sign(_ params: [String: String]) -> String {
        let concatenated = params.sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined()
        let digest = Insecure.MD5.hash(data: Data((concatenated + apiSecret).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func artistInfo(name: String, username: String?) async throws -> LFMArtist {
        var params = ["artist": name, "autocorrect": "1"]
        if let username { params["username"] = username }
        return try await call(method: "artist.getInfo", params: params, as: LFMArtistResponse.self).artist
    }

    func albumInfo(name: String, artist: String, username: String?) async throws -> LFMAlbum {
        var params = ["album": name, "artist": artist, "autocorrect": "1"]
        if let username { params["username"] = username }
        return try await call(method: "album.getInfo", params: params, as: LFMAlbumResponse.self).album
    }

    func trackInfo(name: String, artist: String, username: String?) async throws -> LFMTrack {
        var params = ["track": name, "artist": artist, "autocorrect": "1"]
        if let username { params["username"] = username }
        return try await call(method: "track.getInfo", params: params, as: LFMTrackResponse.self).track
    }

    func validateUsername(_ username: String) async throws {
        _ = try await call(method: "user.getInfo", params: ["user": username], as: LFMUserInfoResponse.self)
    }

    private func chartParams(username: String, period: String, limit: Int, page: Int) -> [String: String] {
        ["user": username, "period": period, "limit": "\(limit)", "page": "\(page)"]
    }

    func topArtists(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopArtists {
        try await call(method: "user.gettopartists", params: chartParams(username: username, period: period, limit: limit, page: page), as: LFMTopArtistsResponse.self).topartists
    }

    func topAlbums(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopAlbums {
        try await call(method: "user.gettopalbums", params: chartParams(username: username, period: period, limit: limit, page: page), as: LFMTopAlbumsResponse.self).topalbums
    }

    func topTracks(username: String, period: String, limit: Int, page: Int) async throws -> LFMTopTracks {
        try await call(method: "user.gettoptracks", params: chartParams(username: username, period: period, limit: limit, page: page), as: LFMTopTracksResponse.self).toptracks
    }

    func recentTracks(username: String, limit: Int, page: Int) async throws -> LFMRecentTracks {
        let params = ["user": username, "limit": "\(limit)", "page": "\(page)"]
        return try await call(method: "user.getrecenttracks", params: params, as: LFMRecentTracksResponse.self).recenttracks
    }

    func verifySession(sessionKey: String) async throws -> String {
        let signature = sign(["method": "user.getInfo", "api_key": apiKey, "sk": sessionKey])
        let response = try await call(method: "user.getInfo", params: ["sk": sessionKey, "api_sig": signature], as: LFMUserInfoResponse.self)
        return response.user.name
    }
}

extension Application {
    private struct LastFMClientKey: StorageKey {
        typealias Value = any LastFMClientProtocol
    }

    var lastFM: any LastFMClientProtocol {
        get {
            guard let client = storage[LastFMClientKey.self] else {
                fatalError("LastFMClient not configured. Set app.lastFM in configure.swift.")
            }
            return client
        }
        set { storage[LastFMClientKey.self] = newValue }
    }
}

private let validUsernames = InMemoryCache<String, Bool>(ttl: 60 * 60)

extension Request {
    func validateLastFMUsername(_ username: String?) async throws {
        guard let username else { return }
        let key = username.lowercased()
        if await validUsernames.get(key) == true { return }
        do {
            try await application.lastFM.validateUsername(username)
            await validUsernames.set(key, true)
        } catch LastFMError.notFound {
            logger.warning("invalid username", metadata: ["username": .string(username)])
            throw Abort(.badRequest, reason: "Invalid Last.fm username")
        }
    }
}
