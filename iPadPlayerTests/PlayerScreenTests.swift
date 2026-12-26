import Testing
@testable import iPadPlayer

@Suite("Scrub gesture")
struct PlayerScreenTests {
    @Test("top of the screen scrubs faster, bottom slower, middle is the baseline")
    func verticalSensitivity() {
        // 1000 pt wide, 1000 pt tall: 500 pt drag = half a screen width.
        let top = PlayerScreen.scrubTarget(base: 0, translationWidth: 500, width: 1000, duration: 3600, startY: 0, height: 1000)
        let middle = PlayerScreen.scrubTarget(base: 0, translationWidth: 500, width: 1000, duration: 3600, startY: 500, height: 1000)
        let bottom = PlayerScreen.scrubTarget(base: 0, translationWidth: 500, width: 1000, duration: 3600, startY: 1000, height: 1000)
        #expect(middle == 150)
        #expect(top == 225)
        #expect(bottom == 75)
        #expect(top > middle && middle > bottom)
    }

    @Test("sensitivity varies smoothly with height and clamps outside the screen")
    func smoothFactor() {
        #expect(PlayerScreen.scrubSpeedFactor(startY: 0, height: 1000) == 1.5)
        #expect(PlayerScreen.scrubSpeedFactor(startY: 250, height: 1000) == 1.25)
        #expect(PlayerScreen.scrubSpeedFactor(startY: 500, height: 1000) == 1.0)
        #expect(PlayerScreen.scrubSpeedFactor(startY: 1000, height: 1000) == 0.5)
        #expect(PlayerScreen.scrubSpeedFactor(startY: -50, height: 1000) == 1.5)
        #expect(PlayerScreen.scrubSpeedFactor(startY: 1200, height: 1000) == 0.5)
    }

    @Test("scrub target clamps to the video bounds")
    func clamps() {
        #expect(PlayerScreen.scrubTarget(base: 5, translationWidth: -500, width: 1000, duration: 3600, startY: 500, height: 1000) == 0)
        #expect(PlayerScreen.scrubTarget(base: 3590, translationWidth: 500, width: 1000, duration: 3600, startY: 500, height: 1000) == 3600)
    }
}
