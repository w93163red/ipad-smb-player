import Foundation
import Testing
@testable import iPadPlayer

@Suite("Sidecar subtitles")
struct SidecarSubtitlesTests {
    @Test("finds language-tagged subtitle files by contains matching")
    func containsMatching() {
        let names = [
            "Some.Movie.2020.zh.srt",
            "Some.Movie.2020.en.srt",
            "Some.Movie.2020.mp4",
            "Other.Movie.en.srt",
            "Some.Movie.2020.en.srt.bak",
        ]
        let matches = SidecarSubtitles.candidates(
            videoName: "Some.Movie.2020.mp4",
            subtitleNames: names
        )
        #expect(matches == ["Some.Movie.2020.zh.srt", "Some.Movie.2020.en.srt"])
    }

    @Test("matching is case-insensitive and prefers exact then Chinese then English")
    func priority() {
        let names = [
            "MOVIE.en.srt",
            "movie.srt",
            "Movie.ZH.srt",
            "movie.fr.srt",
        ]
        let matches = SidecarSubtitles.candidates(videoName: "movie.mp4", subtitleNames: names)
        #expect(matches == ["movie.srt", "Movie.ZH.srt", "MOVIE.en.srt", "movie.fr.srt"])
    }

    @Test("ignores subtitle files whose name does not contain the video stem")
    func rejectsUnrelated() {
        let matches = SidecarSubtitles.candidates(
            videoName: "Movie.mp4",
            subtitleNames: ["Other.en.srt", "Movie.en.vtt", "Movie.en.ass"]
        )
        #expect(matches == ["Movie.en.vtt"])
    }

    @Test("parses SRT timestamps, multiline text, markup and BOM")
    func parsesSRT() {
        let srt = "\u{FEFF}1\r\n00:00:01,250 --> 00:00:03,500\r\n<i>Hello</i>\r\nWorld\r\n\r\n" +
                  "2\r\n00:00:04,000 --> 00:00:05,100\r\n{\\an8}Ready\r\n"
        let cues = SidecarSubtitles.parse(Data(srt.utf8), path: "Movie.en.srt")
        #expect(cues.count == 2)
        #expect(cues[0].start == 1.25)
        #expect(cues[0].end == 3.5)
        #expect(cues[0].text == "Hello\nWorld")
        #expect(cues[1].start == 4)
        #expect(cues[1].end == 5.1)
        #expect(cues[1].text == "Ready")
    }

    @Test("parses WebVTT dot timestamps as well")
    func parsesVTT() {
        let vtt = "WEBVTT\n\n00:00:01.000 --> 00:00:02.500\nHello\n"
        let cues = SidecarSubtitles.parse(Data(vtt.utf8), path: "Movie.en.vtt")
        #expect(cues == [Cue(start: 1, end: 2.5, text: "Hello")])
    }
}
