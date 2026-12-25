import Foundation
@testable import iPadPlayer

final class FakeTranslator: Translator, @unchecked Sendable {
    var delayNanos: UInt64 = 0
    private let lock = NSLock()
    private var _requested: [String] = []
    var requested: [String] { lock.lock(); defer { lock.unlock() }; return _requested }

    func translate(_ text: String) async throws -> String {
        lock.lock(); _requested.append(text); lock.unlock()
        if delayNanos > 0 { try? await Task.sleep(nanoseconds: delayNanos) }
        return "译:\(text)"
    }
}
