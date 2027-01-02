import Foundation

enum SecureFontDownloadError: LocalizedError {
    case invalidURL
    case unavailable
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a direct HTTPS link to a .ttf or .otf font."
        case .unavailable: return "The font could not be downloaded. Check the link and try again."
        case .tooLarge: return "The font is larger than the allowed limit."
        }
    }
}

/// Download only from an explicitly entered HTTPS URL, without cookies or redirects.
/// The byte limit is enforced while reading, not only after loading the response.
enum SecureFontDownloader {
    static func validatedURL(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 4_096,
              let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let url = parts.url,
              ["ttf", "otf"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    static func download(_ raw: String, maxBytes: Int) async throws -> (name: String, data: Data) {
        guard maxBytes > 0, let url = validatedURL(raw) else { throw SecureFontDownloadError.invalidURL }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do { (bytes, response) = try await session.bytes(from: url) }
        catch { throw SecureFontDownloadError.unavailable }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SecureFontDownloadError.unavailable
        }
        if response.expectedContentLength > Int64(maxBytes) { throw SecureFontDownloadError.tooLarge }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < maxBytes else { throw SecureFontDownloadError.tooLarge }
                data.append(byte)
            }
        } catch let error as SecureFontDownloadError { throw error }
        catch { throw SecureFontDownloadError.unavailable }
        guard !data.isEmpty else { throw SecureFontDownloadError.unavailable }
        return (url.lastPathComponent, data)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
