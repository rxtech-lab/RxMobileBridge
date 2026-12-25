import CryptoKit
import Foundation
import OSLog

/// Serializes disk operations per peer/session so delayed writes cannot undo newer saves or unpairs.
public final class AgentHistoryCache: Sendable {
    private let io = DispatchQueue(label: "app.rxlab.RxMobileBridge.agent-history", qos: .utility)
    private let root: URL

    public init(
        root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentHistory", isDirectory: true)
    ) {
        self.root = root
    }

    private func file(peer: String, session: String?) -> URL {
        let name = session.map { SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined() } ?? "hub"
        return root.appendingPathComponent(peer, isDirectory: true).appendingPathComponent(name + ".json")
    }

    public func load<T: Decodable & Sendable>(_ type: T.Type, peer: String, session: String? = nil) async -> T? {
        await withCheckedContinuation { continuation in
            io.async {
                let value = (try? Data(contentsOf: self.file(peer: peer, session: session)))
                    .flatMap { try? JSONDecoder().decode(type, from: $0) }
                continuation.resume(returning: value)
            }
        }
    }

    public func save<T: Encodable & Sendable>(_ value: T, peer: String, session: String? = nil) {
        io.async {
            let url = self.file(peer: peer, session: session)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                #if os(iOS)
                let options: Data.WritingOptions = [.atomic, .completeFileProtection]
                #else
                let options: Data.WritingOptions = [.atomic]
                #endif
                try JSONEncoder().encode(value).write(to: url, options: options)
            } catch {
                Logger(subsystem: "app.rxlab.RxMobileBridge", category: "AgentHistory")
                    .error("Could not save agent history: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func remove(peer: String, session: String) {
        io.async { try? FileManager.default.removeItem(at: self.file(peer: peer, session: session)) }
    }

    public func removeAll(peer: String) {
        io.async { try? FileManager.default.removeItem(at: self.root.appendingPathComponent(peer, isDirectory: true)) }
    }

    public func removeAll() {
        io.async { try? FileManager.default.removeItem(at: self.root) }
    }

    public func flush() async {
        await withCheckedContinuation { continuation in
            io.async { continuation.resume() }
        }
    }
}
