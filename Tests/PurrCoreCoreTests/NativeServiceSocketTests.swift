import Darwin
import XCTest
@testable import PurrCoreCore

final class NativeServiceSocketTests: XCTestCase {
    private func localSocket(_ family: Int32, udp: Bool, wildcard: Bool = false) throws -> (fd: Int32, port: Int) {
        let fd = socket(family, udp ? SOCK_DGRAM : SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var storage = sockaddr_storage()
        let length: socklen_t = withUnsafeMutablePointer(to: &storage) { p in
            if family == AF_INET {
                return p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    $0.pointee.sin_family = sa_family_t(AF_INET)
                    $0.pointee.sin_addr = in_addr(s_addr: wildcard ? 0 : UInt32(INADDR_LOOPBACK).bigEndian)
                    return socklen_t($0.pointee.sin_len)
                }
            }
            return p.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                $0.pointee.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                $0.pointee.sin6_family = sa_family_t(AF_INET6)
                $0.pointee.sin6_addr = wildcard ? in6addr_any : in6addr_loopback
                return socklen_t($0.pointee.sin6_len)
            }
        }
        var addrLength = length
        let success = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, length) == 0 && (udp || listen(fd, 1) == 0) && getsockname(fd, $0, &addrLength) == 0
            }
        }
        guard success else {
            let code = errno
            close(fd)
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
        let port = withUnsafePointer(to: &storage) {
            family == AF_INET ? $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_port }
                : $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_port }
        }
        return (fd, Int(UInt16(bigEndian: port)))
    }

    func testNativeFallbackOnLocalIPv4IPv6TCPAndUDP() throws {
        let v4 = try localSocket(AF_INET, udp: false)
        defer { close(v4.fd) }
        let alias = dup(v4.fd)
        XCTAssertGreaterThanOrEqual(alias, 0)
        defer { if alias >= 0 { close(alias) } }
        let v6 = try localSocket(AF_INET6, udp: false)
        defer { close(v6.fd) }
        let udp4 = try localSocket(AF_INET, udp: true)
        defer { close(udp4.fd) }
        let udp6 = try localSocket(AF_INET6, udp: true)
        defer { close(udp6.fd) }
        let wildcard = try localSocket(AF_INET6, udp: true, wildcard: true)
        defer { close(wildcard.fd) }
        let both = NetworkServicesInspector.nativeSockets(tcp: true, udp: true, cancelled: { false })
        XCTAssertEqual(both.state, .userOnly)
        XCTAssertTrue(both.state.isUsable)
        XCTAssertTrue(both.listeners.allSatisfy { $0.process.uid == getuid() })
        let ours = both.listeners.filter { $0.process.pid == getpid() }
        XCTAssertTrue(ours.contains { $0.endpoint.port == wildcard.port && $0.endpoint.host == "*" && $0.kind == .udpBound })
        for (port, family, kind) in [(v4.port, ServiceFamily.ipv4, ServiceSocketKind.tcpListener),
                                     (v6.port, .ipv6, .tcpListener), (udp4.port, .ipv4, .udpBound), (udp6.port, .ipv6, .udpBound)] {
            let rows = ours.filter { $0.endpoint.port == port && $0.family == family && $0.kind == kind }
            XCTAssertEqual(rows.count, 1, "Duplicate file descriptors should yield one endpoint")
            XCTAssertEqual(rows.first?.binding, .loopback)
            XCTAssertEqual(rows.first?.endpoint.host, family == .ipv4 ? "127.0.0.1" : "::1")
            XCTAssertNotNil(rows.first?.process.startTime)
        }
        let tcp = NetworkServicesInspector.nativeSockets(tcp: true, udp: false, cancelled: { false })
        XCTAssertTrue(tcp.listeners.allSatisfy { $0.kind == .tcpListener })
    }

    func testMissingNetstatEvidenceIsNotAnEmptyInventoryAndCancellationDiscardsResults() {
        for text in ["", " \n ", "Active Internet connections (including servers)"] {
            XCTAssertEqual(NetworkServicesInspector.parseNetstat(text, kind: .tcpListener).state, .failed)
        }
        let partial = NetworkServicesInspector.parseNetstat("tcp4 0 0 *.22 *.* LISTEN 0 0 sshd:123", kind: .tcpListener)
        XCTAssertEqual(partial.state, .failed)
        XCTAssertEqual(partial.listeners.first?.process.pid, 123)
        let result = NetworkServicesInspector.nativeSockets(tcp: true, udp: false, cancelled: { true })
        XCTAssertFalse(result.state.isUsable)
        XCTAssertTrue(result.listeners.isEmpty)
    }
}
