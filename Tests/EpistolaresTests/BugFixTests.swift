@testable import Epistolares
import VaporTesting
import Testing
import Fluent

extension AppTests {
    @Test("an explicit album Last.fm doesn't know falls back to discovering the track's album")
    func unknownExplicitAlbumFallsBackToDiscovery() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setArtist(.fixture(name: "Britney Spears"), forName: "Britney Spears")
            await mock.setAlbum(.fixture(name: "In the Zone", artist: "Britney Spears", tracks: [("Toxic", 1)]), forArtist: "Britney Spears", name: "In the Zone")
            await mock.setTrack(.fixture(name: "Toxic", userloved: true, albumTitle: "In the Zone", albumArtist: "Britney Spears"), forArtist: "Britney Spears", name: "Toxic")

            try await app.testing().test(.GET, "track/info?track=Toxic&artist=Britney%20Spears&album=In%20the%20Zone%20(Deluxe)", afterResponse: { res async throws in
                #expect(res.status == .ok)
                let body = try res.content.decode(TrackInfoResponseDTO.self)
                #expect(body.album?.name == "In the Zone")
            })
        }
    }

    @Test("album discovery doesn't ask Last.fm the same question twice")
    func discoveryAsksOnce() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            await mock.setArtist(.fixture(name: "Kelela"), forName: "Kelela")
            await mock.setTrack(.fixture(name: "Loose"), forArtist: "Kelela", name: "Loose")

            _ = try await Catalog(db: app.db, lastFM: mock).trackInfo(track: "Loose", album: nil, artist: "Kelela", username: nil)

            let lookups = await mock.calls.filter { $0.hasPrefix("trackInfo(Loose,") }
            #expect(lookups.count == 2, "one to discover the album, one to sync: \(lookups)")
        }
    }

    @Test("an album whose name Last.fm corrects is still a cache hit the next time")
    func autocorrectedAlbumIsCached() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            await mock.setArtist(.fixture(name: "Mefjus"), forName: "Mefjus")
            await mock.setAlbum(.fixture(name: "Weightless", artist: "Mefjus"), forArtist: "Mefjus", name: "weightless")
            let catalog = Catalog(db: app.db, lastFM: mock)
            let artist = try await catalog.syncArtist(name: "Mefjus", username: nil).artist

            _ = try await catalog.syncAlbum(name: "weightless", artist: artist, username: nil)
            _ = try await catalog.syncAlbum(name: "weightless", artist: artist, username: nil)

            #expect(await mock.calls.filter { $0.hasPrefix("albumInfo(") }.count == 1)
        }
    }

    @Test("the same track played twice in a page is resolved once")
    func repeatedScrobblesResolveOnce() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            await mock.setRecentTracks(
                .fixture(entries: [
                    (name: "Toxic", artist: "Britney Spears", album: "In the Zone", uts: 1_782_953_400, nowPlaying: false),
                    (name: "Toxic", artist: "Britney Spears", album: "In the Zone", uts: 1_782_953_200, nowPlaying: false),
                ]),
                username: "blueslimee", limit: 50, page: 1
            )
            await mock.setArtist(.fixture(name: "Britney Spears"), forName: "Britney Spears")
            await mock.setAlbum(.fixture(name: "In the Zone", artist: "Britney Spears", tracks: [("Toxic", 1)]), forArtist: "Britney Spears", name: "In the Zone")
            await mock.setTrack(.fixture(name: "Toxic"), forArtist: "Britney Spears", name: "Toxic")

            let response = try await Catalog(db: app.db, lastFM: mock).recentTracks(username: "blueslimee", limit: 50, page: 1)

            #expect(response.items.map(\.playedAt) == [Date(timeIntervalSince1970: 1_782_953_400), Date(timeIntervalSince1970: 1_782_953_200)])
            #expect(await mock.calls.filter { $0 == "trackInfo(Toxic, artist: Britney Spears, username: blueslimee)" }.count == 1)
            let rows = try await UserScrobbles.query(forUsername: "blueslimee", on: app.db).filter(\.$track.$id != nil).count()
            #expect(rows == 1)
        }
    }

    @Test("a valid username is checked with Last.fm once, not on every request")
    func validUsernameIsCached() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setValidUsername("cacheduser")
            await mock.setRecentTracks(.fixture(entries: []), username: "cacheduser", limit: 5, page: 1)

            for _ in 0..<2 {
                try await app.testing().test(.GET, "user/recent-tracks?username=cacheduser", afterResponse: { res async in
                    #expect(res.status == .ok)
                })
            }
            #expect(await mock.calls.filter { $0 == "validateUsername(cacheduser)" }.count == 1)
        }
    }
}

@Suite("Utilities")
struct UtilityTests {
    @Test("the cache drops expired entries instead of keeping them forever")
    func cacheEvictsExpired() async {
        let cache = InMemoryCache<Int, Int>(ttl: 0)
        for i in 0..<3 { await cache.set(i, i) }
        #expect(await cache.count == 1)
    }

    @Test("a slow item doesn't hold back the items queued after it")
    func mapConcurrentlyKeepsTheWindowFull() async throws {
        actor Done { var count = 0; func add() { count += 1 } }
        let done = Done()
        let results = try await mapConcurrently([0, 1, 2, 3], maxConcurrent: 2) { item in
            if item == 0 {
                for _ in 0..<200 where await done.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
                return await done.count
            }
            await done.add()
            return item
        }
        #expect(results == [3, 1, 2, 3])
    }

    @Test("only failures that can pass on a retry are retried")
    func transientErrors() {
        #expect(LastFMClient.isTransient(LastFMError.apiError(code: 8, message: "")))
        #expect(LastFMClient.isTransient(LastFMError.apiError(code: 16, message: "")))
        #expect(LastFMClient.isTransient(LastFMError.badStatus(503)))
        #expect(LastFMClient.isTransient(URLError(.timedOut)))
        #expect(!LastFMClient.isTransient(LastFMError.badStatus(400)))
        #expect(!LastFMClient.isTransient(LastFMError.apiError(code: 10, message: "")))
        #expect(!LastFMClient.isTransient(LastFMError.notFound))
        #expect(!LastFMClient.isTransient(CancellationError()))
        #expect(!LastFMClient.isTransient(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))))
    }
}
