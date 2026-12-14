import Foundation
import Testing
@testable import LumiLiteCore

@Suite("TrackNormalizer & LRCLIB")
struct TrackNormalizerTests {
    @Test("Detects Spotify advertisements")
    func detectsSpotifyAdvertisements() {
        #expect(TrackNormalizer.isAdvertisement(title: "Advertisement", artist: ""))
        #expect(TrackNormalizer.isAdvertisement(title: "Spotify Free", artist: "   "))
        #expect(!TrackNormalizer.isAdvertisement(title: "Advertisement", artist: "Real Band"))
        #expect(!TrackNormalizer.isAdvertisement(title: "Yellow", artist: "Coldplay"))
    }

    @Test("Normalizes track titles and primary artist")
    func normalizesTitlesAndArtists() {
        #expect(TrackNormalizer.normalizeTitle("Bohemian Rhapsody (Remastered 2011)") == "Bohemian Rhapsody")
        #expect(TrackNormalizer.normalizeTitle("Fix You [Live]") == "Fix You")
        #expect(TrackNormalizer.normalizeTitle("Blinding Lights - Radio Edit") == "Blinding Lights")
        #expect(TrackNormalizer.normalizeArtist("Daft Punk, Pharrell Williams") == "Daft Punk")
        #expect(TrackNormalizer.normalizeArtist("Kendrick Lamar feat. SZA") == "Kendrick Lamar")
    }

    @Test("LRCLIB search enforces <= 8s duration tolerance")
    func lrclibSearchCandidateDurationTolerance() {
        let candidates = [
            LRCLIBRecord(id: 1, trackName: "A", artistName: "B", duration: 215, syncedLyrics: "[00:01.00]Too far", plainLyrics: nil),
            LRCLIBRecord(id: 2, trackName: "A", artistName: "B", duration: 206, syncedLyrics: "[00:01.00]Within 8s", plainLyrics: nil),
            LRCLIBRecord(id: 3, trackName: "A", artistName: "B", duration: 202, syncedLyrics: "[00:01.00]Closest", plainLyrics: nil),
            LRCLIBRecord(id: 4, trackName: "A", artistName: "B", duration: 200, syncedLyrics: "", plainLyrics: "Only plain")
        ]

        let best = LRCLIBClient.selectBestSearchCandidate(candidates, targetDuration: 200, tolerance: 8.0)
        #expect(best?.id == 3)

        let none = LRCLIBClient.selectBestSearchCandidate(
            [LRCLIBRecord(id: 9, trackName: "A", artistName: "B", duration: 220, syncedLyrics: "[00:01.00]Far", plainLyrics: nil)],
            targetDuration: 200,
            tolerance: 8.0
        )
        #expect(none == nil)
    }
}
