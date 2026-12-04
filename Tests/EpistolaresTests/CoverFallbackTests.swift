@testable import Epistolares
import VaporTesting
import Testing
import Fluent

extension AppTests {
    @Test("an album suffixed - Single with no cover falls back to the clean album's cover")
    func singleSuffixWithoutCoverFallsBackToCleanAlbum() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setArtist(.fixture(name: "Mefjus"), forName: "Mefjus")
            await mock.setAlbum(.fixture(name: "Hear Me - Single", artist: "Mefjus", image: [], tracks: [("Hear Me", 1)]), forArtist: "Mefjus", name: "Hear Me - Single")
            await mock.setAlbum(.fixture(name: "Hear Me", artist: "Mefjus", image: [LFMImage(text: "https://lastfm.freetls.fastly.net/i/u/300x300/clean1.jpg", size: "extralarge")], tracks: [("Hear Me", 1)]), forArtist: "Mefjus", name: "Hear Me")
            await mock.setTrack(.fixture(name: "Hear Me"), forArtist: "Mefjus", name: "Hear Me")

            try await app.testing().test(.GET, "track/info?track=Hear%20Me&artist=Mefjus&album=Hear%20Me%20-%20Single", afterResponse: { res async throws in
                #expect(res.status == .ok)
                let body = try res.content.decode(TrackInfoResponseDTO.self)
                #expect(body.album?.name == "Hear Me")
                #expect(body.album?.cover?.template.contains("clean1") == true)
                #expect(body.track.cover?.template.contains("clean1") == true)
            })
        }
    }

    @Test("an album that has a cover under its exact name keeps it, even with a suffix")
    func suffixedAlbumWithCoverIsKept() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setArtist(.fixture(name: "Mefjus"), forName: "Mefjus")
            await mock.setAlbum(.fixture(name: "Hear Me - EP", artist: "Mefjus", image: [LFMImage(text: "https://lastfm.freetls.fastly.net/i/u/300x300/ep1.jpg", size: "extralarge")], tracks: [("Hear Me", 1)]), forArtist: "Mefjus", name: "Hear Me - EP")
            await mock.setAlbum(.fixture(name: "Hear Me", artist: "Mefjus", image: [LFMImage(text: "https://lastfm.freetls.fastly.net/i/u/300x300/clean1.jpg", size: "extralarge")], tracks: [("Hear Me", 1)]), forArtist: "Mefjus", name: "Hear Me")
            await mock.setTrack(.fixture(name: "Hear Me"), forArtist: "Mefjus", name: "Hear Me")

            try await app.testing().test(.GET, "track/info?track=Hear%20Me&artist=Mefjus&album=Hear%20Me%20-%20EP", afterResponse: { res async throws in
                let body = try res.content.decode(TrackInfoResponseDTO.self)
                #expect(body.album?.name == "Hear Me - EP")
                #expect(body.album?.cover?.template.contains("ep1") == true)
            })
        }
    }

    @Test("albumArtist supplies the cover when the album under the main artist has none")
    func albumArtistSuppliesMissingCover() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setArtist(.fixture(name: "Mefjus"), forName: "Mefjus")
            await mock.setArtist(.fixture(name: "Mefjus & Kate McGill"), forName: "Mefjus & Kate McGill")
            await mock.setAlbum(.fixture(name: "Weightless", artist: "Mefjus", image: [], tracks: [("Weightless", 1)]), forArtist: "Mefjus", name: "Weightless")
            await mock.setAlbum(.fixture(name: "Weightless", artist: "Mefjus & Kate McGill", image: [LFMImage(text: "https://lastfm.freetls.fastly.net/i/u/300x300/collab1.jpg", size: "extralarge")], tracks: [("Weightless", 1)]), forArtist: "Mefjus & Kate McGill", name: "Weightless")
            await mock.setTrack(.fixture(name: "Weightless"), forArtist: "Mefjus", name: "Weightless")

            try await app.testing().test(.GET, "track/info?track=Weightless&artist=Mefjus&album=Weightless&albumArtist=Mefjus%20%26%20Kate%20McGill", afterResponse: { res async throws in
                #expect(res.status == .ok)
                let body = try res.content.decode(TrackInfoResponseDTO.self)
                #expect(body.artist.name == "Mefjus")
                #expect(body.album?.cover?.template.contains("collab1") == true)
                #expect(body.track.cover?.template.contains("collab1") == true)
            })
        }
    }

    @Test("without albumArtist a cover-less album stays as it is")
    func noAlbumArtistKeepsCoverlessAlbum() async throws {
        try await withTestApp { app in
            let mock = MockLastFMClient()
            app.lastFM = mock
            await mock.setArtist(.fixture(name: "Mefjus"), forName: "Mefjus")
            await mock.setAlbum(.fixture(name: "Weightless", artist: "Mefjus", image: [], tracks: [("Weightless", 1)]), forArtist: "Mefjus", name: "Weightless")
            await mock.setTrack(.fixture(name: "Weightless"), forArtist: "Mefjus", name: "Weightless")

            try await app.testing().test(.GET, "track/info?track=Weightless&artist=Mefjus&album=Weightless", afterResponse: { res async throws in
                #expect(res.status == .ok)
                let body = try res.content.decode(TrackInfoResponseDTO.self)
                #expect(body.album?.cover == nil)
            })
        }
    }
}
