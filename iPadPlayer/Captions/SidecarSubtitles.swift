import Foundation

enum SidecarSubtitles {
    static func isSubtitleFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "srt" || ext == "vtt"
    }

    /// Finds subtitle files whose names contain the video stem, so files such as
    /// `Movie.en.srt` and `Movie.zh.srt` match `Movie.mp4`.
    static func candidates(videoName: String, subtitleNames: [String]) -> [String] {
        let stem = (videoName as NSString).deletingPathExtension
        guard !stem.isEmpty else { return [] }
        let needle = stem.lowercased()
        return subtitleNames
            .filter { name in
                let lower = name.lowercased()
                return isSubtitleFile(lower) && lower.contains(needle)
            }
            .sorted { lhs, rhs in
                let leftRank = rank(lhs, stem: needle)
                let rightRank = rank(rhs, stem: needle)
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs.localizedStandardCompare(rhs) == .orderedAscending
            }
    }

    static func cues(for item: VideoItem) async -> [Cue] {
        for path in item.sidecarSubtitlePaths {
            do {
                let data: Data
                if let endpoint = item.endpoint {
                    data = try await SMBRemoteFile.download(path: path, endpoint: endpoint)
                } else if let url = URL(string: path), let scheme = url.scheme?.lowercased(),
                          scheme == "http" || scheme == "https" {
                    let (body, _) = try await URLSession.shared.data(from: url)
                    data = body
                } else {
                    continue
                }
                let parsed = parse(data, path: path)
                if !parsed.isEmpty {
                    print("[SidecarSubtitles] loaded \(parsed.count) cues from \(path)")
                    return parsed
                }
            } catch {
                print("[SidecarSubtitles] failed to load \(path): \(error)")
            }
        }
        return []
    }

    static func parse(_ data: Data, path: String) -> [Cue] {
        guard let raw = decode(data) else { return [] }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var cues: [Cue] = []
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard let arrow = line.range(of: "-->") else {
                index += 1
                continue
            }
            let startText = String(line[..<arrow.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let endField = String(line[arrow.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            let endText = endField.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            guard let start = parseTime(startText), let end = parseTime(endText), end > start else {
                index += 1
                continue
            }
            index += 1
            var textLines: [String] = []
            while index < lines.count {
                let next = lines[index]
                if next.trimmingCharacters(in: .whitespaces).isEmpty {
                    index += 1
                    break
                }
                if next.contains("-->") { break }
                textLines.append(next)
                index += 1
            }
            let text = clean(textLines.joined(separator: "\n"))
            if !text.isEmpty {
                cues.append(Cue(start: start, end: end, text: text))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    private static func decode(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .utf16LittleEndian) { return text }
        if let text = String(data: data, encoding: .utf16BigEndian) { return text }
        return nil
    }

    private static func parseTime(_ value: String) -> Double? {
        let parts = value.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count else { return nil }
        if numbers.count == 3 {
            return numbers[0] * 3600 + numbers[1] * 60 + numbers[2]
        }
        return numbers[0] * 60 + numbers[1]
    }

    private static func clean(_ text: String) -> String {
        var result = text
        while let range = result.range(of: "<[^>]*>", options: .regularExpression) {
            result.removeSubrange(range)
        }
        while let range = result.range(of: "\\{[^}]*\\}", options: .regularExpression) {
            result.removeSubrange(range)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func rank(_ name: String, stem: String) -> Int {
        let lower = name.lowercased()
        let base = (lower as NSString).deletingPathExtension
        if base == stem { return 0 }
        let chineseTags = [".zh.", ".zh-", ".chs.", ".chi.", ".zho."]
        if chineseTags.contains(where: { lower.contains($0) }) || lower.hasSuffix(".zh") {
            return 1
        }
        let englishTags = [".en.", ".eng."]
        if englishTags.contains(where: { lower.contains($0) }) || lower.hasSuffix(".en") {
            return 2
        }
        return 3
    }
}
