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
}
