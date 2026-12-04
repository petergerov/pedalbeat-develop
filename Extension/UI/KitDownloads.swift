import CryptoKit
import Foundation
import os

/// The sampled kits PedalBeat can download: free drum and bass kits in a GitHub release, listed in its
/// `catalog.json` (name, kind, size, SHA-256). `Tools/publish-kits.sh` uploads them. The Kit and Bass menus show
/// the ones not installed under Get More Kits / Get More Basses; a downloaded kit is imported like a kit picked from Files.
struct KitCatalog: Decodable, Sendable {
    struct Item: Decodable, Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        /// "drums" or "bass".
        let kind: String
        let file: String
        let bytes: Int
        let sha256: String

        var isBass: Bool { kind == "bass" }
        var url: URL { KitCatalog.base.appendingPathComponent(file) }
        var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    }

    /// Files of models that are downloaded when first needed (the Solitito chord model, `SolititoModel`).
    struct ModelFile: Decodable, Sendable {
        let model: String
        let file: String
        let bytes: Int
        let sha256: String

        var url: URL { KitCatalog.base.appendingPathComponent(file) }
    }

    let kits: [Item]
    let models: [ModelFile]?

    static func fetch() async throws -> KitCatalog {
        let (data, response) = try await URLSession.shared.data(from: catalogURL)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw KitDownloadError.http(status) }
        return try JSONDecoder().decode(KitCatalog.self, from: data)
    }

    static let base = URL(string: "https://github.com/petergerov/pedalbeat-resources/releases/download/1.0.0/")!
    static var catalogURL: URL { base.appendingPathComponent("catalog.json") }
}

enum KitDownloadError: LocalizedError {
    case http(Int)
    case checksum

    var errorDescription: String? {
        switch self {
        case .http(let code): "The server answered \(code)."
        case .checksum: "The download is damaged (its checksum doesn't match)."
        }
    }
}

/// Downloads one kit to a temporary .pbkit, reporting progress, and checks its SHA-256.
final class KitDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let lock = NSLock()

    init(progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    func run(_ item: KitCatalog.Item) async throws -> URL {
        try await run(url: item.url, sha256: item.sha256)
    }

    func run(url: URL, sha256: String) async throws -> URL {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let file: URL = try await withCheckedThrowingContinuation { c in
            lock.withLock { continuation = c }
            session.downloadTask(with: url).resume()
        }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hex == sha256 else {
            try? FileManager.default.removeItem(at: file)
            throw KitDownloadError.checksum
        }
        return file
    }

    private func finish(_ result: Result<URL, Error>) {
        let c: CheckedContinuation<URL, Error>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { return finish(.failure(KitDownloadError.http(status))) }
        // The file at `location` is gone when this returns: move it first.
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pbkit")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(dest))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}

/// Downloads the Solitito chord model when the Solitito Guitar profile first needs it (`SolititoModel.onMissing`).
enum SolititoDownload {
    private static let log = Logger(subsystem: "com.pedalbeat.au", category: "models")

    static func start() {
        Task.detached(priority: .utility) {
            do {
                let files = (try await KitCatalog.fetch().models ?? []).filter { $0.model == "solitito" }
                guard Set(files.map(\.file)).isSuperset(of: SolititoModel.files) else {
                    log.error("The kit catalog has no Solitito model")
                    return
                }
                let dir = SolititoModel.directory
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for f in files {
                    let tmp = try await KitDownload { _ in }.run(url: f.url, sha256: f.sha256)
                    let dest = dir.appendingPathComponent(f.file)
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                }
                log.notice("Solitito model downloaded (\(files.map(\.bytes).reduce(0, +)) bytes)")
                SolititoModel.didInstall()
            } catch {
                log.error("Solitito model download failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
