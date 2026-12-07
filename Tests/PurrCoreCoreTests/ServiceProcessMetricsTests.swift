import Darwin
import XCTest
@testable import PurrCoreCore

final class ServiceProcessMetricsTests: XCTestCase {
    func testNettopKeepOnlyPIDAndCounters() throws {
        let input = """
        ,bytes_in,bytes_out,
        python3.14.50240,100,200,
        Google Chrome H.22253,10,20,
        idle.12,0,0,
        Secret,Private Name.34,18446744073709551615,2,
        invalid.-1,2,3,
        invalid.0,2,3,
        overflow.2147483648,4,4,
        no-pid,123,456,
        fractional.500,2.50,88,
        signed.501,+2,99,
        huge.502,0,18446744073709551616,
        bad.503,0,-1,
        """
        let data = try XCTUnwrap(ServiceProcessMetrics.parseNettop(input))
        XCTAssertEqual(Set(data.keys), [50240, 22253, 12, 34])
        XCTAssertEqual(data[50240], .init(bytesIn: 100, bytesOut: 200))
        XCTAssertEqual(data[22253], .init(bytesIn: 10, bytesOut: 20))
        XCTAssertEqual(data[12], .init(bytesIn: 0, bytesOut: 0))
        XCTAssertEqual(data[34]?.total, .max)
        XCTAssertFalse(String(describing: data).contains("Secret"))
        XCTAssertNil(ServiceProcessMetrics.parseNettop("failure"))
        XCTAssertNil(ServiceProcessMetrics.parseNettop(""))
        XCTAssertEqual(ServiceProcessMetrics.parseNettop(",bytes_in,bytes_out,")?.count, 0)
        XCTAssertEqual(ServiceProcessMetrics.parseNettop(",bytes_out,bytes_in,\np.1,50,40,")?[1],
                       .init(bytesIn: 40, bytesOut: 50))
    }

    func testMemoryAndEstablishedIgnoreAliasesAndRejectReusedPIDs() throws {
        let process = NetworkServicesInspector.process(pid: getpid())
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(listener, 0)
        defer { close(listener) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, size) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &size) == 0
            }
        }
        try XCTSkipUnless(bound, "Local TCP test sockets unavailable")
        let initial = ServiceProcessMetrics.fast(process, cancelled: { false })
        XCTAssertGreaterThan(try XCTUnwrap(initial.memoryBytes), 0)
        let before = try XCTUnwrap(initial.establishedConnections)
        let client = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(client, 0)
        defer { close(client) }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(client, $0, size) == 0 }
        }
        guard connected else { return XCTFail("Could not connect local socket") }
        let server = accept(listener, nil, nil)
        XCTAssertGreaterThanOrEqual(server, 0)
        defer { close(server) }
        let alias = dup(server)
        XCTAssertGreaterThanOrEqual(alias, 0)
        defer { close(alias) }
        let after = ServiceProcessMetrics.fast(process, cancelled: { false })
        XCTAssertEqual(after.establishedConnections, before + 2, "Count both established socket endpoints but never duplicate descriptors")
        var stale = process
        stale.startTime = (process.startTime ?? 0) + 1
        XCTAssertFalse(ServiceProcessMetrics.matchesIdentity(stale))
        XCTAssertNil(ServiceProcessMetrics.fast(stale, cancelled: { false }).memoryBytes)
        XCTAssertNil(ServiceProcessMetrics.fast(stale, cancelled: { false }).establishedConnections)
        XCTAssertNil(ServiceProcessMetrics.fast(process, cancelled: { true }).establishedConnections)
    }
}
