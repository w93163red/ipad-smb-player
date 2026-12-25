import AVFoundation
import AetherEngineSMB
import Foundation
import UniformTypeIdentifiers

/// Bridges a file on a Windows SMB share to `AVURLAsset` / `AVAssetReader`
/// through a custom URL scheme handled by `AVAssetResourceLoaderDelegate`.
///
/// AVFoundation never talks SMB directly. The asset is pointed at
/// `ipsmb://<host>[:port]/<uuid>.mp4`; the UUID is registered here with its
/// `SMBEndpoint` + share-relative path, and every content-information and
/// byte-range request is served from a lazily opened, persistent
/// `SMBConnection`.
final class SMBAssetProxy: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "ipsmb"
    /// Upper bound for one SMB read; larger AVFoundation ranges are sliced.
    private static let maxReadSize = 1 << 20

    struct Entry: Sendable {
        let endpoint: SMBEndpoint
        let path: String
    }

    /// Serial queue for AVFoundation delegate callbacks.
    let queue = DispatchQueue(label: "local.ling.iPadPlayer.smbAssetProxy")

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    private var states: [ObjectIdentifier: RequestState] = [:]
    private let io = SMBIO()

    /// Registers an SMB file and returns the custom-scheme URL to hand to
    /// `AVURLAsset`. Keep this proxy alive for as long as the asset is used.
    func register(endpoint: SMBEndpoint, path: String) -> URL {
        let id = UUID()
        lock.lock()
        entries[id] = Entry(endpoint: endpoint, path: path)
        lock.unlock()
        return Self.makeURL(id: id, endpoint: endpoint)
    }

    /// Cancels in-flight requests and closes the SMB connection.
    func close() {
        lock.lock()
        let active = Array(states.values)
        states.removeAll()
        lock.unlock()
        for state in active { state.cancel() }
        let io = self.io
        Task { await io.closeAll() }
    }

    deinit {
        for state in states.values { state.cancel() }
        let io = self.io
        Task { await io.closeAll() }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let (id, entry) = entry(for: loadingRequest.request.url) else { return false }

        let requestID = ObjectIdentifier(loadingRequest)
        let state = RequestState()
        lock.lock()
        states[requestID] = state
        lock.unlock()

        Task { [weak self] in
            guard let self else { return }
            await self.serve(loadingRequest, id: id, entry: entry, state: state)
            self.removeState(requestID)
        }
        return true
    }

    private func removeState(_ requestID: ObjectIdentifier) {
        lock.lock()
        states.removeValue(forKey: requestID)
        lock.unlock()
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let requestID = ObjectIdentifier(loadingRequest)
        lock.lock()
        let state = states[requestID]
        lock.unlock()
        state?.cancel()
    }

    // MARK: - Request handling

    private func serve(
        _ loadingRequest: AVAssetResourceLoadingRequest,
        id: UUID,
        entry: Entry,
        state: RequestState
    ) async {
        do {
            let connection = try await io.connection(for: id, entry: entry)
            if state.isCancelled || loadingRequest.isCancelled { return }

            if let info = loadingRequest.contentInformationRequest {
                info.contentType = Self.contentType(for: info)
                info.contentLength = connection.byteSize
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = false
            }

            guard let dataRequest = loadingRequest.dataRequest else {
                loadingRequest.finishLoading()
                return
            }

            let range = requestedRange(for: loadingRequest,
                                       dataRequest: dataRequest,
                                       totalSize: connection.byteSize)
            var cursor = range.offset
            var remaining = range.length

            while remaining > 0 {
                if state.isCancelled || loadingRequest.isCancelled { return }
                let slice = Int(min(remaining, Int64(Self.maxReadSize)))
                let data = try await io.read(id: id, entry: entry, offset: cursor, length: slice)
                if state.isCancelled || loadingRequest.isCancelled { return }
                if data.isEmpty { break }
                dataRequest.respond(with: data)
                cursor += Int64(data.count)
                remaining -= Int64(data.count)
                if data.count < slice { break }
            }

            if state.isCancelled || loadingRequest.isCancelled { return }
            loadingRequest.finishLoading()
        } catch {
            if state.isCancelled || loadingRequest.isCancelled { return }
            loadingRequest.finishLoading(with: error)
        }
    }

    private func requestedRange(
        for loadingRequest: AVAssetResourceLoadingRequest,
        dataRequest: AVAssetResourceLoadingDataRequest,
        totalSize: Int64
    ) -> (offset: Int64, length: Int64) {
        if let header = loadingRequest.request.value(forHTTPHeaderField: "Range"),
           let parsed = Self.parseRangeHeader(header, totalSize: totalSize) {
            return (parsed.start, parsed.end - parsed.start + 1)
        }
        let offset = max(0, min(dataRequest.requestedOffset, totalSize))
        let length: Int64
        if dataRequest.requestsAllDataToEndOfResource {
            length = max(0, totalSize - offset)
        } else {
            length = max(0, min(Int64(dataRequest.requestedLength), totalSize - offset))
        }
        return (offset, length)
    }

    // MARK: - URL mapping

    private static func makeURL(id: UUID, endpoint: SMBEndpoint) -> URL {
        let host = endpoint.server.host ?? "smb"
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = endpoint.server.port
        components.path = "/\(id.uuidString).mp4"
        if let url = components.url { return url }
        return URL(string: "\(scheme)://\(host)/\(id.uuidString).mp4")!
    }

    private func entry(for url: URL?) -> (UUID, Entry)? {
        guard let url, url.scheme?.lowercased() == Self.scheme else { return nil }
        var name = url.lastPathComponent
        if name.lowercased().hasSuffix(".mp4") { name.removeLast(4) }
        guard let id = UUID(uuidString: name) else { return nil }
        lock.lock()
        let entry = entries[id]
        lock.unlock()
        guard let entry else { return nil }
        return (id, entry)
    }

    // MARK: - Range parsing

    /// Parses an HTTP `Range: bytes=start-end` (also `bytes=start-` and
    /// `bytes=-suffix`) header into an inclusive byte range clamped to the file.
    static func parseRangeHeader(_ header: String, totalSize: Int64) -> (start: Int64, end: Int64)? {
        guard totalSize > 0 else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = trimmed.dropFirst("bytes=".count)
        guard let first = spec.split(separator: ",").first else { return nil }
        let parts = first.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let startText = parts[0].trimmingCharacters(in: .whitespaces)
        let endText = parts[1].trimmingCharacters(in: .whitespaces)

        if startText.isEmpty {
            guard let suffix = Int64(endText), suffix > 0 else { return nil }
            let start = max(0, totalSize - suffix)
            return (start, totalSize - 1)
        }
        guard let start = Int64(startText), start >= 0, start < totalSize else { return nil }
        let end: Int64
        if endText.isEmpty {
            end = totalSize - 1
        } else {
            guard let parsed = Int64(endText), parsed >= start else { return nil }
            end = min(parsed, totalSize - 1)
        }
        guard end >= start else { return nil }
        return (start, end)
    }

    private static func contentType(for info: AVAssetResourceLoadingContentInformationRequest) -> String {
        let preferred = [UTType.mpeg4Movie.identifier, AVFileType.mp4.rawValue]
        if let allowed = info.allowedContentTypes, !allowed.isEmpty {
            for type in preferred where allowed.contains(type) { return type }
            return allowed[0]
        }
        return preferred[0]
    }

    // MARK: - Cancellation flag

    private final class RequestState: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
    }
}

/// Owns the per-proxy SMB connections and serializes every read, so
/// `SMBConnection` only ever sees one request in flight at a time.
private actor SMBIO {
    private var connections: [UUID: SMBConnection] = [:]
    private var connecting: [UUID: Task<SMBConnection, Error>] = [:]
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func connection(for id: UUID, entry: SMBAssetProxy.Entry) async throws -> SMBConnection {
        if let existing = connections[id] { return existing }
        if let pending = connecting[id] { return try await pending.value }

        let endpoint = entry.endpoint
        let task = Task {
            try await SMBConnection.connect(
                server: endpoint.server,
                share: endpoint.share,
                path: entry.path,
                user: endpoint.username,
                password: endpoint.password,
                domain: endpoint.domain
            )
        }
        connecting[id] = task
        do {
            let connection = try await task.value
            connecting[id] = nil
            connections[id] = connection
            return connection
        } catch {
            connecting[id] = nil
            throw error
        }
    }

    func read(id: UUID, entry: SMBAssetProxy.Entry, offset: Int64, length: Int) async throws -> Data {
        await acquire()
        defer { release() }
        let connection = try await connection(for: id, entry: entry)
        return try await connection.read(at: offset, length: length)
    }

    func closeAll() {
        let open = Array(connections.values)
        connections.removeAll()
        connecting.removeAll()
        for connection in open { connection.close() }
    }

    private func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
