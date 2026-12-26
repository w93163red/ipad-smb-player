import Testing
@testable import iPadPlayer

@Suite("Scrub gesture")
struct PlayerScreenTests {
    @Test("a full screen-width drag covers a fixed 300 seconds regardless of duration")
    func fixedSensitivity() {
        let short = PlayerScreen.scrubTarget(base: 10, translationWidth: 500, width: 1000, duration: 60)
        #expect(short == 60)
        let long = PlayerScreen.scrubTarget(base: 10, translationWidth: 500, width: 1000, duration: 3600)
        #expect(long == 160)
        let backwards = PlayerScreen.scrubTarget(base: 100, translationWidth: -250, width: 1000, duration: 3600)
        #expect(backwards == 25)
    }

    @Test("scrub target clamps to the video bounds")
    func clamps() {
        #expect(PlayerScreen.scrubTarget(base: 5, translationWidth: -500, width: 1000, duration: 3600) == 0)
        #expect(PlayerScreen.scrubTarget(base: 3590, translationWidth: 500, width: 1000, duration: 3600) == 3600)
    }
}
