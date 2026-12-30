import Foundation
import SMBClient

/// One Windows SMB share endpoint (host + share + credentials).
struct SMBEndpoint: Equatable, Hashable, Sendable {
    /// e.g. smb://192.168.50.247:445
    var server: URL
    /// Share name, e.g. "Media".
    var share: String
    var username: String
    var password: String
    var domain: String = ""
}

struct VideoItem: Identifiable, Hashable, Sendable {
    /// Path inside the share, e.g. "/movies/some video.mp4".
    var path: String
    /// SMB source when the item lives on a Windows share.
    var endpoint: SMBEndpoint?
    /// Direct URL for non-SMB sources (http/local). Nil for SMB items.
    var url: URL?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var sizeBytes: Int64?
    var modifiedAt: Date? = nil
    var sidecarSubtitlePaths: [String] = []
}

/// One row of a library listing: a navigable folder or a playable video.
enum LibraryEntry: Identifiable, Hashable, Sendable {
    case folder(String)
    case video(VideoItem)

    var id: String {
        switch self {
        case .folder(let name): return "folder:" + name
        case .video(let item): return item.id
        }
    }
}

protocol Library: Sendable {
    func list(_ path: String) async throws -> [LibraryEntry]
}

enum LibraryError: Error {
    case badResponse(status: Int)
    case notConfigured
}

/// SMB directory listing over one share. One connection per listing call
/// (LAN-local and cheap); authentication is NTLMv2 via SMBClient.
final class SMBLibrary: Library {
    private let endpoint: SMBEndpoint

    init(endpoint: SMBEndpoint) {
        self.endpoint = endpoint
    }

    func list(_ path: String) async throws -> [LibraryEntry] {
        var client = SMBClient(host: endpoint.server.host ?? "",
                               port: endpoint.server.port ?? 445)
        defer { client.session.disconnect() }
        let location = "\(endpoint.server.absoluteString)/\(endpoint.share)"
        print("[SMB] list \(location), path: \(path)")
        do {
            _ = try await client.login(username: endpoint.username.isEmpty ? nil : endpoint.username,
                                       password: endpoint.password.isEmpty ? nil : endpoint.password,
                                       domain: endpoint.domain.isEmpty ? nil : endpoint.domain)
            _ = try await client.connectShare(endpoint.share)

            let files = try await client.listDirectory(path: path)
            let visibleFiles = files.filter { !$0.isHidden && !$0.name.hasPrefix(".") }
            let subtitleNames = visibleFiles
                .filter { !$0.isDirectory && SidecarSubtitles.isSubtitleFile($0.name) }
                .map(\.name)
            return visibleFiles
                .compactMap { file -> LibraryEntry? in
                    if file.isDirectory {
                        return file.name.hasSuffix("$") ? nil : .folder(file.name)
                    }
                    guard file.name.lowercased().hasSuffix(".mp4") else { return nil }
                    let subtitlePaths = SidecarSubtitles.candidates(
                        videoName: file.name,
                        subtitleNames: subtitleNames
                    ).map { join(path, $0) }
                    return .video(VideoItem(path: join(path, file.name),
                                            endpoint: endpoint,
                                            url: nil,
                                            sizeBytes: Int64(file.size),
                                            modifiedAt: file.lastWriteTime,
                                            sidecarSubtitlePaths: subtitlePaths))
                }
                .sorted { lhs, rhs in
                    switch (lhs, rhs) {
                    case (.folder, .video): return true
                    case (.video, .folder): return false
                    default: return lhs.id < rhs.id
                    }
                }
        } catch {
            print("[SMB] list failed for \(location): \(error)")
            throw error
        }
    }

    static func discoverShares(server: URL,
                               username: String,
                               password: String,
                               domain: String) async throws -> [String] {
        var client = SMBClient(host: server.host ?? "", port: server.port ?? 445)
        defer { client.session.disconnect() }
        print("[SMB] discover shares on \(server.absoluteString)")
        do {
            _ = try await client.login(username: username.isEmpty ? nil : username,
                                       password: password.isEmpty ? nil : password,
                                       domain: domain.isEmpty ? nil : domain)
            let shares = try await client.listShares()
            let names = shares
                .filter { $0.type == .diskTree && !$0.name.hasSuffix("$") }
                .map(\.name)
                .sorted()
            print("[SMB] discovered shares on \(server.absoluteString): \(names)")
            return names
        } catch {
            print("[SMB] discover shares failed for \(server.absoluteString): \(error)")
            throw error
        }
    }

    private func join(_ directory: String, _ name: String) -> String {
        var dir = directory
        if !dir.hasSuffix("/") { dir += "/" }
        return dir + name
    }
}

enum SMBRemoteFile {
    static func download(path: String, endpoint: SMBEndpoint) async throws -> Data {
        var client = SMBClient(host: endpoint.server.host ?? "",
                               port: endpoint.server.port ?? 445)
        defer { client.session.disconnect() }
        _ = try await client.login(username: endpoint.username.isEmpty ? nil : endpoint.username,
                                   password: endpoint.password.isEmpty ? nil : endpoint.password,
                                   domain: endpoint.domain.isEmpty ? nil : endpoint.domain)
        _ = try await client.connectShare(endpoint.share)
        return try await client.download(path: path)
    }
}

/// In-memory library for previews and tests.
struct FakeLibrary: Library {
    var items: [String]
    func list(_ path: String) async throws -> [LibraryEntry] {
        items.map { name in
            .video(VideoItem(path: path + "/" + name,
                             endpoint: nil,
                             url: URL(string: "http://localhost" + path + "/" + name),
                             sizeBytes: nil,
                             modifiedAt: nil))
        }
    }
}

/// Deterministic folder tree used by UI tests.
struct UITestLibrary: Library {
    func list(_ path: String) async throws -> [LibraryEntry] {
        switch path {
        case "":
            return [.folder("Movies"), .folder("Shows")]
        case "Movies":
            return [.folder("SciFi"), .folder("Drama")]
        case "Movies/SciFi":
            return [.folder("2026"), .folder("Classics")]
        case "Movies/SciFi/2026":
            return [.folder("Season 1")]
        default:
            return []
        }
    }
}
