import Foundation
import XCTest
@testable import PurrCoreCore

final class ServiceProbeRouteTests: XCTestCase {
    func testRootOnlyDNSOriginRejectsAmbiguousOrUnsafeAuthority() {
        XCTAssertEqual(ServiceRoute.httpsProbeURL(host: "WORK-2.tail.test")?.absoluteString, "https://work-2.tail.test")
        XCTAssertEqual(ServiceRoute.httpsProbeURL(host: "a.test", port: 9443)?.absoluteString, "https://a.test:9443")
        for host in ["", "*.example.test", "with_underscore.test", "two..test", ".test", "node.test.",
                     "-x.test", "a-.test", "x.test:443", "user@x.test", "https://x.test", "a.test/",
                     "a.test?q=secret", "a.test#frag", "a.test%00", "a.test\\n", "a.test\u{0}",
                     "127.0.0.1", "127.1", "0x7f.0x1", "[::1]", String(repeating: "x", count: 64) + ".test"] {
            XCTAssertNil(ServiceRoute.httpsProbeURL(host: host), host)
        }
        XCTAssertNil(ServiceRoute.httpsProbeURL(host: "a.test", port: 0))
        XCTAssertNil(ServiceRoute.httpsProbeURL(host: "a.test", port: 65536))
    }

    func testServeAndFunnelUseOnlyConfirmedTLSWebFrontendsNotBackendSchemeOrPort() throws {
        let config = #"""
        {"TCP":{"443":{"HTTP":true},"9443":{"HTTPS":true},"999":{"TCPForward":"127.0.0.1:5000"}},
        "AllowFunnel":{"funnel.hidden.test:8443":true,"tcp.hidden.test:999":true},
        "Web":{"serve.hidden.test:9443":{"Handlers":{"/ignored":{"Proxy":"http://127.0.0.1:4010"}}},
               "clear.hidden.test:443":{"Handlers":{"/":{"Proxy":"https://127.0.0.1:4011"}}},
               "user@hidden.test:9443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:4012"}}},
               "funnel.hidden.test:8443":{"Handlers":{"/":{"Proxy":"localhost:4013"}}}}}
        """#
        let output = ServiceProbeSession.Output(status: 0, stdout: config, stderr: "")
        let (s, serve) = NetworkServicesCollector.parseRoutes(output, kind: .serve)
        let (f, funnel) = NetworkServicesCollector.parseRoutes(output, kind: .funnel)
        XCTAssertEqual(s, .available); XCTAssertEqual(f, .available)
        XCTAssertEqual(serve.compactMap(\.probeURL).map(\.absoluteString), ["https://serve.hidden.test:9443"])
        XCTAssertEqual(funnel.compactMap(\.probeURL).map(\.absoluteString), ["https://funnel.hidden.test:8443"])
        XCTAssertNil(funnel.first { $0.frontendPort == 999 }?.probeURL)
        XCTAssertEqual(serve.first { $0.target?.port == 4010 }?.browserURL?.absoluteString, "http://127.0.0.1:4010")
        XCTAssertFalse(String(reflecting: serve + funnel).contains("hidden.test"))
    }

    func testCloudflarePairsOnlySiblingFieldsAndNoProbeHostAppearsInDefaultRepresentations() throws {
        let config = """
        ingress:
          - service: http://127.0.0.1:4178
            hostname: 'frontend.hidden.test'
          - hostname: '*.hidden.test'
            service: http://localhost:5000
          - service: http://localhost:5001
            originRequest:
              hostname: nested.hidden.test
          - hostname: unrelated.hidden.test
            service: https://unlisted.private.test
          - hostname: a.hidden.test
            hostname: b.hidden.test
            service: http://localhost:5002
        """
        let routes = NetworkServiceTunnels.ingress(config)
        XCTAssertEqual(routes.compactMap(\.target?.port), [4178, 5000, 5001, 5002])
        XCTAssertEqual(routes.compactMap(\.probeURL).map(\.absoluteString), ["https://frontend.hidden.test"])
        let route = try XCTUnwrap(routes.first)
        XCTAssertEqual(route.browserURL?.absoluteString, "http://127.0.0.1:4178")
        let nested = ServiceTunnel(process: .init(reportedName: "cloudflared"), routes: routes)
        var printed = ""
        dump(nested, to: &printed)
        for representation in [String(describing: route), String(reflecting: route), String(reflecting: nested), printed] {
            XCTAssertFalse(representation.contains("hidden.test"))
            XCTAssertFalse(representation.contains("probeURL"))
        }
        XCTAssertFalse(Mirror(reflecting: route).children.contains { $0.label == "probeURL" })
        XCTAssertNil(ServiceRoute(kind: .sshRemote, target: route.target).probeURL)
    }
}
