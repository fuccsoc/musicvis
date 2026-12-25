import CryptoKit
import Foundation

public final class ArtworkCache: @unchecked Sendable {
    private static let maxCachedFiles = 200
    private static let downloadRetryInterval: TimeInterval = 30

    public let cacheDirectory: URL
    private let lock = NSLock()
    private var artworkPaths: [String: String] = [:]
    private var downloadStartedAt: [String: TimeInterval] = [:]
    private let onArtworkReady: (@Sendable () -> Void)?

    public init(cacheDirectory: URL? = nil, onArtworkReady: (@Sendable () -> Void)? = nil) {
        self.cacheDirectory = cacheDirectory
            ?? SettingsStore.defaultDirectoryURL
                .appendingPathComponent("cache", isDirectory: true)
                .appendingPathComponent("artwork", isDirectory: true)
        self.onArtworkReady = onArtworkReady
    }

    private func fileExtension(for mimeType: String?) -> String {
        guard let mime = mimeType?.lowercased() else { return "jpg" }
        if mime.contains("png") { return "png" }
        if mime.contains("webp") { return "webp" }
        return "jpg"
    }

    private func sha1Hex(_ input: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func writeArtwork(trackId: String, data: Data, mimeType: String?) throws -> String {
        let hash = sha1Hex(trackId)
        let ext = fileExtension(for: mimeType)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let target = cacheDirectory.appendingPathComponent("mediaremote-\(hash).\(ext)")
        try data.write(to: target, options: .atomic)
        lock.lock()
        artworkPaths[trackId] = target.path
        lock.unlock()
        return target.path
    }

    public func resolveArtworkPath(for track: SourceTrack) -> String? {
        lock.lock()
        let cached = artworkPaths[track.id]
        lock.unlock()

        if let cached, FileManager.default.fileExists(atPath: cached) {
            return cached
        }

        if let base64 = track.artworkDataBase64, !base64.isEmpty, let data = Data(base64Encoded: base64) {
            do {
                let target = try writeArtwork(trackId: track.id, data: data, mimeType: track.artworkMimeType)
                MusicvisLogger.debug("artwork", "saved path=\"\(target)\" mime=\"\(track.artworkMimeType ?? "")\"")
                return target
            } catch {
                MusicvisLogger.log("warn", "Artwork save failed: \(error.localizedDescription)")
                return nil
            }
        }

        if let urlString = track.artworkUrl, !urlString.isEmpty {
            downloadArtwork(trackId: track.id, urlString: urlString)
        }

        return nil
    }

    private func downloadArtwork(trackId: String, urlString: String) {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        let lastAttempt = downloadStartedAt[trackId] ?? -.infinity
        if now - lastAttempt < Self.downloadRetryInterval {
            lock.unlock()
            return
        }
        downloadStartedAt[trackId] = now
        lock.unlock()

        guard let url = URL(string: urlString), url.scheme == "https", url.host == "i.scdn.co" else {
            return
        }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: url, timeoutInterval: 5)
                request.cachePolicy = .returnCacheDataElseLoad
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
                    return
                }
                let mime = http.value(forHTTPHeaderField: "Content-Type")
                _ = try self.writeArtwork(trackId: trackId, data: data, mimeType: mime)
                self.clearDownloadStart(for: trackId)
                self.onArtworkReady?()
            } catch {
                MusicvisLogger.debug("artwork", "download failed: \(error.localizedDescription)")
            }
        }
    }

    private func clearDownloadStart(for trackId: String) {
        lock.withLock {
            _ = downloadStartedAt.removeValue(forKey: trackId)
        }
    }

    public func pruneCache() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let sorted = urls.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for url in sorted.dropFirst(Self.maxCachedFiles) {
            try? fm.removeItem(at: url)
        }
    }
}
