import Foundation
import Testing
@testable import iPadPlayer

@Suite("Watch progress and resume")
struct WatchProgressTests {
    @Test("unseen videos use the midpoint for preview frames")
    func unseenThumbnailUsesMidpoint() {
        #expect(WatchProgressPolicy.thumbnailTime(position: nil, duration: 120) == 60)
        #expect(WatchProgressPolicy.thumbnailTime(position: nil, duration: 9) == 4.5)
        #expect(WatchProgressPolicy.thumbnailTime(position: nil, duration: 0) == 0)
    }

    @Test("watched videos use the saved position for preview frames")
    func watchedThumbnailUsesSavedPosition() {
        #expect(WatchProgressPolicy.thumbnailTime(position: 73.2, duration: 120) == 73.2)
        #expect(WatchProgressPolicy.thumbnailTime(position: 120, duration: 120) == 119.5)
        #expect(WatchProgressPolicy.thumbnailTime(position: -5, duration: 120) == 60)
    }

    @Test("resume starts from the saved position unless playback finished")
    func resumePosition() {
        #expect(WatchProgressPolicy.resumePosition(position: 42, duration: 120) == 42)
        #expect(WatchProgressPolicy.resumePosition(position: 0.5, duration: 120) == nil)
        #expect(WatchProgressPolicy.resumePosition(position: 119, duration: 120) == nil)
        #expect(WatchProgressPolicy.resumePosition(position: 10, duration: 4) == nil)
        #expect(WatchProgressPolicy.resumePosition(position: nil, duration: 120) == nil)
    }

    @Test("video identity is stable across the SMB endpoint and path")
    func progressIdentity() {
        let endpoint = SMBEndpoint(server: URL(string: "smb://192.168.50.247:445")!,
                                   share: "Media",
                                   username: "u",
                                   password: "p")
        let smb = VideoItem(path: "/movies/a.mp4", endpoint: endpoint, url: nil)
        let same = VideoItem(path: "/movies/a.mp4", endpoint: endpoint, url: nil)
        let otherShare = VideoItem(
            path: "/movies/a.mp4",
            endpoint: SMBEndpoint(server: endpoint.server, share: "Other",
                                  username: "u", password: "p"),
            url: nil
        )
        #expect(smb.progressID == same.progressID)
        #expect(smb.progressID != otherShare.progressID)
        let url = VideoItem(path: "a.mp4", endpoint: nil, url: URL(string: "http://host/a.mp4"))
        #expect(url.progressID.contains("http://host/a.mp4"))
    }

    @MainActor
    @Test("progress persists with throttling and force flush")
    func persistenceAndThrottling() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("progress.json")
        let item = VideoItem(path: "/movies/a.mp4", endpoint: nil,
                             url: URL(string: "http://host/a.mp4"))

        let base = Date(timeIntervalSince1970: 1_000)
        let store = WatchProgressStore(fileURL: fileURL)
        store.record(item: item, position: 10, duration: 100, now: base)
        #expect(WatchProgressStore(fileURL: fileURL).progress(for: item)?.position == 10)

        store.record(item: item, position: 20, duration: 100, now: base.addingTimeInterval(1))
        #expect(WatchProgressStore(fileURL: fileURL).progress(for: item)?.position == 10)

        store.record(item: item, position: 30, duration: 100, now: base.addingTimeInterval(6))
        #expect(WatchProgressStore(fileURL: fileURL).progress(for: item)?.position == 30)

        store.record(item: item, position: 40, duration: 100,
                     now: base.addingTimeInterval(7), force: true)
        #expect(WatchProgressStore(fileURL: fileURL).progress(for: item)?.position == 40)
    }

    @MainActor
    @Test("opening a video without watching does not erase saved progress")
    func ignoresZeroPosition() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("progress.json")
        let item = VideoItem(path: "/movies/a.mp4", endpoint: nil,
                             url: URL(string: "http://host/a.mp4"))
        let store = WatchProgressStore(fileURL: fileURL)
        let base = Date(timeIntervalSince1970: 2_000)
        store.record(item: item, position: 35, duration: 100, now: base)
        store.record(item: item, position: 0, duration: 100,
                     now: base.addingTimeInterval(10), force: true)
        #expect(store.progress(for: item)?.position == 35)
    }
}
