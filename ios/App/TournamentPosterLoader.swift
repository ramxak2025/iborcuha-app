import Foundation
import ImageIO
import os

enum TournamentPosterVariant: String, Sendable {
    case thumbnail, fullSize

    fileprivate var maxPixelSize: Int {
        switch self {
        case .thumbnail: 720
        case .fullSize: 2400
        }
    }
}

actor TournamentPosterLoader {
    static let shared = TournamentPosterLoader()

    private static let maximumBytes = 6 * 1024 * 1024
    private static let supportedMIMETypes: Set<String> = ["image/jpeg", "image/png", "image/webp"]
    private static let supportedImageTypes: Set<String> = ["public.jpeg", "public.png", "org.webmproject.webp"]

    private let session: URLSession
    private static let decoded = {
        let cache = NSCache<NSString, CachedPoster>()
        cache.countLimit = 48
        cache.totalCostLimit = 32 * 1024 * 1024
        return OSAllocatedUnfairLock(uncheckedState: cache)
    }()

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpMaximumConnectionsPerHost = 4
        let cacheDirectory = URL.cachesDirectory.appending(path: "TournamentPosters", directoryHint: .isDirectory)
        configuration.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 24 * 1024 * 1024,
                                          directory: cacheDirectory)
        session = URLSession(configuration: configuration)
    }

    static func cachedImage(for url: URL, variant: TournamentPosterVariant) -> CGImage? {
        decoded.withLock { cache in
            let key = "\(variant.rawValue):\(url.absoluteString)" as NSString
            guard let item = cache.object(forKey: key), item.expiresAt > .now else { return nil }
            return item.image
        }
    }

    func image(for url: URL, variant: TournamentPosterVariant) async throws -> CGImage {
        guard let asset = Asset(url: url) else { throw PosterError.unsupportedURL }
        try Task.checkCancellation()
        if let cached = Self.cachedImage(for: url, variant: variant) { return cached }

        let data = try await Self.fetch(url, asset: asset, session: session)
        try Task.checkCancellation()
        let image = try Self.downsample(data, maxPixelSize: variant.maxPixelSize)
        try Task.checkCancellation()
        Self.decoded.withLock { cache in
            let key = "\(variant.rawValue):\(url.absoluteString)" as NSString
            cache.setObject(CachedPoster(image: image), forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image
    }

    private static func fetch(_ url: URL, asset: Asset, session: URLSession) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request(url), delegate: RedirectPolicy(asset))
        do {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let finalURL = http.url, Asset(url: finalURL) == asset,
                  let mime = http.mimeType, supportedMIMETypes.contains(mime.lowercased()) else {
                throw PosterError.invalidResponse
            }
            guard http.expectedContentLength <= maximumBytes else { throw PosterError.tooLarge }
            var data = Data()
            data.reserveCapacity(Int(max(0, http.expectedContentLength)))
            for try await byte in bytes {
                guard data.count < maximumBytes else { throw PosterError.tooLarge }
                if data.count.isMultiple(of: 16 * 1024) { try Task.checkCancellation() }
                data.append(byte)
            }
            return data
        } catch {
            bytes.task.cancel()
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue("image/webp, image/jpeg, image/png", forHTTPHeaderField: "Accept")
        return request
    }

    private static func downsample(_ data: Data, maxPixelSize: Int) throws -> CGImage {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let type = CGImageSourceGetType(source), supportedImageTypes.contains(type as String),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...10_000).contains(width), (1...10_000).contains(height), width * height <= 24_000_000 else {
            throw PosterError.invalidImage
        }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw PosterError.invalidImage }
        return image
    }

    private struct Asset: Equatable, Sendable {
        enum Origin: Sendable { case shaka, matoriShaka, acbjj }

        let origin: Origin
        let identity: String

        init?(url: URL) {
            guard url.absoluteString.utf8.count <= 2048,
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == "https", let host = components.host?.lowercased(),
                  components.percentEncodedHost?.lowercased() == host, components.user == nil, components.password == nil,
                  components.port == nil || components.port == 443,
                  components.query == nil, components.fragment == nil else { return nil }
            let path = components.percentEncodedPath
            guard path.range(of: #"%(?:00|2f|5c)"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
            switch host {
            case "shakasports.com" where path.range(of: #"^/images/(?:rsz_)?[0-9]{9,14}_[^/]+\.(?:jpe?g|png|webp)$"#,
                                                    options: [.regularExpression, .caseInsensitive]) != nil:
                origin = .shaka
                identity = path
            case "62.217.182.252" where components.path.range(
                of: #"^/api/v1/tournaments/shaka:[0-9a-f]{64}/poster/[0-9a-f]{64}$"#, options: .regularExpression
            ) != nil:
                origin = .matoriShaka
                identity = components.path
            case "acbjj.com" where path.range(of: #"^/acbjj[0-9]+/[a-z0-9_-]+\.(?:jpe?g|png|webp)$"#,
                                               options: [.regularExpression, .caseInsensitive]) != nil:
                origin = .acbjj
                identity = path
            default: return nil
            }
        }
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        private let initial: Asset
        private let redirects = OSAllocatedUnfairLock(initialState: 0)

        init(_ initial: Asset) { self.initial = initial }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let originURL = response.url, Asset(url: originURL) == initial,
                  let url = newRequest.url, Asset(url: url) == initial else {
                completionHandler(nil)
                return
            }
            let withinLimit = redirects.withLock { count in
                count += 1
                return count <= 3
            }
            completionHandler(withinLimit ? TournamentPosterLoader.request(url) : nil)
        }
    }

    private final class CachedPoster {
        let image: CGImage
        let expiresAt = Date.now.addingTimeInterval(30 * 60)

        init(image: CGImage) { self.image = image }
    }

    private enum PosterError: Error {
        case unsupportedURL, invalidResponse, tooLarge, invalidImage
    }
}
