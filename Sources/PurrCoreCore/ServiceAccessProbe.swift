import Darwin
import Foundation

public enum ServiceCheckOutcome: Equatable, Sendable {
    case http(Int, Int), connected(Int), timeout, tls, dns, refused, failed, cancelled
}

/// One explicit user check. No discovery, retries, redirects, or persistence.
public enum ServiceAccessProbe {
    public static func https(_ url: URL) async -> ServiceCheckOutcome {
        await https(url, configuration: headConfiguration())
    }

    static func headConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 4
        return config
    }

    static func https(_ url: URL, configuration: URLSessionConfiguration) async -> ServiceCheckOutcome {
        guard !Task.isCancelled else { return .cancelled }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/",
              let origin = ServiceRoute.httpsProbeURL(host: host, port: parts.port ?? 443) else { return .failed }
        let session = URLSession(configuration: configuration, delegate: HeadDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: origin, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        let start = DispatchTime.now()
        do {
            // URLSession's structured async API cancels its data task when the caller cancels.
            let (_, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return .cancelled }
            guard let http = response as? HTTPURLResponse else { return .failed }
            return .http(http.statusCode, milliseconds(since: start))
        } catch {
            if Task.isCancelled { return .cancelled }
            return httpFailure(error)
        }
    }

    final class HeadDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Normal certificate verification only. Do not send Basic, proxy, client-certificate
            // or integrated credentials, even when the OS offers a default credential.
            completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                              ? .performDefaultHandling : .rejectProtectionSpace, nil)
        }
    }

    static func httpFailure(_ error: Error) -> ServiceCheckOutcome {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return .failed }
        switch URLError.Code(rawValue: error.code) {
        case .cancelled: return .cancelled
        case .timedOut: return .timeout
        case .cannotFindHost, .dnsLookupFailed: return .dns
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired: return .tls
        case .cannotConnectToHost:
            if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError,
               cause.domain == NSPOSIXErrorDomain, cause.code == Int(ECONNREFUSED) { return .refused }
            return .failed
        default: return .failed
        }
    }

    private static func milliseconds(since start: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }

    // Only numeric, local/LAN/tailnet addresses. Never call a hostname resolver.
    static func acceptsTCP(_ host: String, localIPs: Set<String>) -> Bool {
        guard !host.contains("%"), !host.utf8.contains(0), let canonical = NetworkServicesInspector.numericAddress(host),
              canonical != "::", canonical != "0.0.0.0" else { return false }
        if canonical.contains(":") {
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, canonical, &v6) == 1 else { return false }
            return withUnsafeBytes(of: &v6) { bytes in
                guard bytes[0] != 0xff, !canonical.hasPrefix("::ffff:") else { return false }
                return canonical == "::1" || bytes[0] & 0xfe == 0xfc ||
                       (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) || localIPs.contains(canonical)
            }
        }
        let bytes = canonical.split(separator: ".").compactMap { UInt8($0) }
        guard bytes.count == 4, bytes[0] > 0, bytes[0] < 224 else { return false }
        return bytes[0] == 127 || bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
               (bytes[0] == 192 && bytes[1] == 168) || (bytes[0] == 100 && (64...127).contains(bytes[1])) ||
               (bytes[0] == 169 && bytes[1] == 254) || localIPs.contains(canonical)
    }

    public static func tcp(_ endpoint: ServiceEndpoint) async -> ServiceCheckOutcome {
        guard !Task.isCancelled else { return .cancelled }
        guard let port = UInt16(exactly: endpoint.port), port > 0,
              acceptsTCP(endpoint.host, localIPs: Set(NetworkServicesInspector.interfaces().keys)) else { return .failed }
        let v6 = endpoint.host.contains(":")
        let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return .failed }
        defer { close(fd) }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) >= 0, fcntl(fd, F_SETFL, O_NONBLOCK) >= 0 else { return .failed }
        let start = DispatchTime.now()
        guard !Task.isCancelled else { return .cancelled }
        let result: Int32
        if v6 {
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, endpoint.host, &addr.sin6_addr) == 1 else { return .failed }
            let size = socklen_t(addr.sin6_len)
            result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) }
            }
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            guard inet_pton(AF_INET, endpoint.host, &addr.sin_addr) == 1 else { return .failed }
            let size = socklen_t(addr.sin_len)
            result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) }
            }
        }
        if result == 0 { return Task.isCancelled ? .cancelled : .connected(milliseconds(since: start)) }
        guard errno == EINPROGRESS || errno == EINTR else { return socketFailure(errno) }
        var watcher = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        while !Task.isCancelled {
            guard milliseconds(since: start) < 1500 else { return .timeout }
            let ready = poll(&watcher, 1, 0)
            if ready > 0 {
                var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0 else { return .failed }
                return Task.isCancelled ? .cancelled : error == 0 ? .connected(milliseconds(since: start)) : socketFailure(error)
            }
            if ready < 0 && errno != EINTR { return .failed }
            // Suspends instead of holding a worker in poll and wakes immediately on cancellation.
            do { try await Task.sleep(nanoseconds: 10_000_000) } catch { return .cancelled }
        }
        return .cancelled
    }

    private static func socketFailure(_ code: Int32) -> ServiceCheckOutcome {
        switch code { case ECONNREFUSED: .refused; case ETIMEDOUT: .timeout; default: .failed }
    }
}
