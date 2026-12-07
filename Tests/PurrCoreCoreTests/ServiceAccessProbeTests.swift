import Darwin
import Foundation
import XCTest
@testable import PurrCoreCore

private final class FakeHeadProtocol: URLProtocol {
    static let lock = NSLock()
    static var requests: [URLRequest] = []
    static var status = 200
    static var hold = false
    static var started: XCTestExpectation?
    static var stopped: XCTestExpectation?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (code, pending, started) = Self.lock.withLock {
            Self.requests.append(request)
            return (Self.status, Self.hold, Self.started)
        }
        started?.fulfill()
        if pending { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { Self.lock.withLock { Self.stopped }?.fulfill() }
}

final class ServiceAccessProbeTests: XCTestCase {
    private func isolatedConfig() -> URLSessionConfiguration {
        let config = ServiceAccessProbe.headConfiguration()
        config.protocolClasses = [FakeHeadProtocol.self]
        FakeHeadProtocol.lock.withLock {
            FakeHeadProtocol.requests = []
            FakeHeadProtocol.status = 200
            FakeHeadProtocol.hold = false
            FakeHeadProtocol.started = nil
            FakeHeadProtocol.stopped = nil
        }
        return config
    }

    func testOneAnonymousHEADAndHTTPStatusesWithoutNetwork() async {
        let config = isolatedConfig()
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertEqual(config.timeoutIntervalForRequest, 4)
        XCTAssertEqual(config.timeoutIntervalForResource, 4)
        let url = URL(string: "https://service.invalid/")!
        for code in [200, 302, 401, 403, 502] {
            FakeHeadProtocol.lock.withLock { FakeHeadProtocol.status = code }
            let outcome = await ServiceAccessProbe.https(url, configuration: config)
            guard case .http(let actual, let ms) = outcome else { return XCTFail("Expected HTTP status") }
            XCTAssertEqual(actual, code)
            XCTAssertGreaterThanOrEqual(ms, 0)
        }
        let requests = FakeHeadProtocol.lock.withLock { FakeHeadProtocol.requests }
        XCTAssertEqual(requests.count, 5)
        for request in requests {
            XCTAssertEqual(request.url?.host, url.host)
            XCTAssertTrue(request.url?.path.isEmpty == true || request.url?.path == "/")
            XCTAssertEqual(request.httpMethod, "HEAD")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url) // never resumed
        ServiceAccessProbe.HeadDelegate().urlSession(session, task: task, willPerformHTTPRedirection:
            HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: nil)!,
            newRequest: URLRequest(url: URL(string: "https://other.invalid/private")!)) { XCTAssertNil($0) }
    }

    func testUnsafeURLsDoNotReachTransport() async {
        let config = isolatedConfig()
        for value in ["http://service.invalid", "https://u:pw@service.invalid", "https://service.invalid/?token=value",
                      "https://127.0.0.1", "https://service.invalid/#fragment", "https://service.invalid/secret", "https://service.invalid:0/"] {
            let outcome = await ServiceAccessProbe.https(URL(string: value)!, configuration: config)
            XCTAssertEqual(outcome, .failed)
        }
        XCTAssertTrue(FakeHeadProtocol.lock.withLock { FakeHeadProtocol.requests.isEmpty })
    }

    func testHTTPCancellationStopsInFlightRequest() async {
        let config = isolatedConfig()
        let started = expectation(description: "test protocol received HEAD")
        let stopped = expectation(description: "test protocol cancelled")
        FakeHeadProtocol.lock.withLock {
            FakeHeadProtocol.hold = true
            FakeHeadProtocol.started = started
            FakeHeadProtocol.stopped = stopped
        }
        defer {
            FakeHeadProtocol.lock.withLock {
                FakeHeadProtocol.started = nil
                FakeHeadProtocol.stopped = nil
                FakeHeadProtocol.hold = false
            }
        }
        let task = Task { await ServiceAccessProbe.https(URL(string: "https://service.invalid")!, configuration: config) }
        await fulfillment(of: [started], timeout: 1)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
        await fulfillment(of: [stopped], timeout: 1)
    }

    func testErrorsDropAllPrivateDiagnosticText() {
        for (code, expected) in [(URLError.Code.timedOut, ServiceCheckOutcome.timeout),
                                 (.dnsLookupFailed, .dns), (.secureConnectionFailed, .tls),
                                 (.serverCertificateUntrusted, .tls), (.cancelled, .cancelled), (.badURL, .failed)] {
            let err = NSError(domain: NSURLErrorDomain, code: code.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: "token=test and private hostname"])
            XCTAssertEqual(ServiceAccessProbe.httpFailure(err), expected)
        }
    }

    func testTCPChecksOnlyNumericLocalOrPrivateDestinations() {
        for invalid in ["localhost", "private.invalid", "*", "0.0.0.0", "::", "::ffff:8.8.8.8",
                        "255.255.255.255", "ff02::1", "8.8.8.8", "100.128.0.1", "127.0.0.1\0secret"] {
            XCTAssertFalse(ServiceAccessProbe.acceptsTCP(invalid, localIPs: []), invalid)
        }
        for valid in ["::1", "127.3.2.1", "10.0.0.7", "192.168.3.4", "172.16.0.1", "fd7a:115c:a1e0::3",
                      "100.64.0.1", "100.127.255.254"] {
            XCTAssertTrue(ServiceAccessProbe.acceptsTCP(valid, localIPs: []), valid)
        }
        XCTAssertTrue(ServiceAccessProbe.acceptsTCP("192.0.2.3", localIPs: ["192.0.2.3"]))
    }

    func testRealLoopbackTCPConnectionAndRefusal() async throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var didClose = false
        defer { if !didClose { close(fd) } }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        var size = socklen_t(addr.sin_len)
        let bound = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        try XCTSkipUnless(bound, "Loopback is unavailable")
        let endpoint = ServiceEndpoint(host: "127.0.0.1", port: Int(UInt16(bigEndian: addr.sin_port)))
        // Darwin may silently drop SYNs for bound-but-not-listening sockets. A closed
        // ephemeral port instead returns ECONNREFUSED (tested after the successful check).
        XCTAssertEqual(listen(fd, 1), 0)
        let connected = await ServiceAccessProbe.tcp(endpoint)
        guard case .connected(let ms) = connected else { return XCTFail("Expected a loopback connection") }
        XCTAssertTrue((0...1500).contains(ms))
        let peer = accept(fd, nil, nil)
        XCTAssertGreaterThanOrEqual(peer, 0)
        defer { close(peer) }
        // The peer's FIN may arrive after connect() has returned and our client fd has closed.
        var event = pollfd(fd: peer, events: Int16(POLLIN), revents: 0)
        XCTAssertGreaterThan(poll(&event, 1, 1500), 0, "Expected peer closure")
        var byte: UInt8 = 0
        XCTAssertEqual(recv(peer, &byte, 1, MSG_DONTWAIT), 0, "Connection closed without sending data")
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ServiceAccessProbe.tcp(endpoint)
        }.value
        XCTAssertEqual(cancelled, .cancelled)
        close(fd)
        didClose = true
        let refused = await ServiceAccessProbe.tcp(endpoint)
        XCTAssertEqual(refused, .refused)
    }
}
