import Darwin
import XCTest
@testable import PurrCoreCore

final class NetworkServicesInspectorTests: XCTestCase {
    private typealias Inspector = NetworkServicesInspector
    private let header = "Proto Recv-Q Send-Q  Local Address  Foreign Address  (state)  rxbytes txbytes rhiwat shiwat process:pid eprocess:epid state options"

    func testTCPFiltersStatesButKeepsSystemOwnersAndProcessNamesWithSpaces() {
        let input = """
        Active Internet connections (including servers)
        \(header)
        tcp46 0 0 *.22 *.* LISTEN 0 0 131072 131072 launchd:1 launchd:1 0080 0
        tcp4  0 0 127.9.8.7.631 *.* LISTEN 0 0 131072 131072 cupsd:57 0 0080 0
        tcp6  0 0 ::1.3000 *.* LISTEN 0 0 131072 131072 Code Helper:391 Some Other:99 0080 0
        tcp4  0 0 127.0.0.1.443 127.0.0.1.50000 ESTABLISHED 0 0 131072 131072 ssh:100 0 0080 0
        """
        let result = Inspector.parseNetstat(input, kind: .tcpListener)
        XCTAssertEqual(result.state, .available)
        XCTAssertEqual(result.listeners.map(\.process.pid), [1, 57, 391])
        XCTAssertEqual(result.listeners.map(\.process.reportedName), ["launchd", "cupsd", "Code Helper"])
        XCTAssertEqual(result.listeners.map(\.binding), [.all(.dual), .loopback, .loopback])
        XCTAssertEqual(result.listeners.map(\.endpoint.address), ["*:22", "127.9.8.7:631", "[::1]:3000"])
    }

    func testNumericAndUnavailablePIDsAreNotConfusedWithCountersOrEffectiveOwner() {
        let input = """
        Proto Recv-Q Send-Q Local Address Foreign Address (state) rhiwat shiwat pid epid state options
        tcp4 0 0 192.168.1.25.80 *.* LISTEN 131072 131072 321 111 0 0
        tcp4 0 0 *.443 *.* LISTEN 131072 131072 -1 222 0 0
        """
        let result = Inspector.parseNetstat(input, kind: .tcpListener)
        XCTAssertEqual(result.state, .available)
        XCTAssertEqual(result.listeners.map(\.process.pid), [321, nil])
        XCTAssertEqual(result.listeners[0].endpoint.address, "192.168.1.25:80")
        XCTAssertFalse(result.listeners[1].process.canTerminate)
        let numeric = Inspector.parseNetstat("tcp4 0 0 *.22 *.* LISTEN 131072 131072 1 0 0080 0", kind: .tcpListener)
        XCTAssertEqual(numeric.state, .failed) // A recoverable row does not establish a complete inventory.
        XCTAssertEqual(numeric.listeners.first?.process.pid, 1)
    }

    func testReusePortSocketsRetainSeparateIdentities() {
        let row = "tcp4 0 0 *.8080 *.* LISTEN 0 0 131072 131072 server:391 0 0 0"
        let result = Inspector.parseNetstat([header, row, row].joined(separator: "\n"), kind: .tcpListener)
        XCTAssertEqual(result.listeners.count, 2)
        XCTAssertEqual(Set(result.listeners.map(\.id)).count, 2)
    }

    func testUDPHasNoTCPStateColumnAndNeverIncrementsTCPCount() {
        let input = """
        \(header)
        udp4 0 0 *.5353 *.* 0 0 131072 131072 mDNSResponder:88 0 0 0
        udp6 0 0 fe80::42%en0.319 *.* 0 0 0 0 445 0 0 0
        udp4 0 0 *.* *.* 0 0 0 0 445 0 0 0
        """
        let result = Inspector.parseNetstat(input, kind: .udpBound)
        XCTAssertEqual(result.state, .available)
        XCTAssertEqual(result.listeners.map(\.kind), [.udpBound, .udpBound])
        XCTAssertEqual(result.listeners.map(\.process.pid), [88, 445])
        XCTAssertEqual(result.listeners.last?.endpoint.address, "[fe80::42%en0]:319")
        let snapshot = NetworkServicesSnapshot(date: Date(), listeners: result.listeners, tunnels: [],
                                               tcpState: .available, udpState: .available, firewall: .unavailable,
                                               tailscale: .stopped, serveState: .notRequested, funnelState: .notRequested,
                                               passiveState: .notRequested)
        XCTAssertEqual(snapshot.tcpCount, 0)
    }

    func testProbeDistinguishesFailedMalformedDeniedAndEmpty() {
        XCTAssertEqual(Inspector.parseNetstat("", kind: .tcpListener, status: 1).state, .failed)
        XCTAssertEqual(Inspector.parseNetstat("unexpected diagnostic", kind: .tcpListener).state, .failed)
        XCTAssertEqual(Inspector.parseNetstat("tcp4 malformed", kind: .tcpListener).state, .failed)
        XCTAssertEqual(Inspector.parseNetstat("", kind: .tcpListener, stderr: "netstat: sysctl: Operation not permitted").state, .denied)
        XCTAssertEqual(Inspector.parseNetstat("Operation not permitted", kind: .tcpListener).state, .denied)
        XCTAssertEqual(Inspector.parseNetstat("netstat: Permission denied", kind: .udpBound).state, .denied)
        XCTAssertEqual(Inspector.parseNetstat("netstat: other failure", kind: .tcpListener).state, .failed)
        for missing in ["", "  \n", "Active Internet connections (including servers)"] {
            XCTAssertEqual(Inspector.parseNetstat(missing, kind: .tcpListener).state, .failed)
            XCTAssertEqual(Inspector.parseNetstat(missing, kind: .udpBound).state, .failed)
        }
        for empty in [header, "Active Internet connections (including servers)\n\(header)"] {
            let result = Inspector.parseNetstat(empty, kind: .tcpListener)
            XCTAssertEqual(result.state, .available)
            XCTAssertTrue(result.listeners.isEmpty)
        }
    }

    func testBindingUsesOnlyConfirmedTailscaleSelfIPsAndExactInterfaces() {
        let ifs = ["192.168.1.20": "en0", "100.72.1.2": "utun3", "fe80::1%en0": "en0"]
        func binding(_ host: String, _ family: ServiceFamily = .ipv4, active: Set<String> = []) -> ServiceBinding {
            Inspector.binding(for: .init(host: host, port: 80), family: family, interfaces: ifs, tailscaleIPs: active)
        }
        XCTAssertEqual(binding("100.72.1.2"), .interface("utun3"))
        XCTAssertEqual(binding("100.72.1.2", active: ["100.72.1.2"]), .tailscale)
        XCTAssertEqual(binding("100.72.1.3", active: ["100.72.1.2"]), .address)
        XCTAssertEqual(binding("192.168.1.20"), .interface("en0"))
        XCTAssertEqual(binding("fe80:0:0:0:0:0:0:1%en0", .ipv6), .interface("en0"))
        XCTAssertEqual(binding("0.0.0.0"), .all(.ipv4))
        XCTAssertEqual(binding("::", .ipv6), .all(.ipv6))
        XCTAssertEqual(binding("*", .dual), .all(.dual))
        XCTAssertEqual(binding("127.255.0.2"), .loopback)
        XCTAssertEqual(binding("0:0:0:0:0:0:0:1", .ipv6), .loopback)
    }

    func testPIDReuseOwnerSelfAndMissingIdentityGuardsWithoutSendingSignal() {
        let pid = getpid() == 4242 ? Int32(4243) : 4242
        let expected = ServiceProcess(pid: pid, uid: getuid(), startTime: 123_000_001)
        XCTAssertEqual(Inspector.sameTarget(expected, expected), getuid() != 0)
        XCTAssertFalse(Inspector.sameTarget(expected, .init(pid: pid, uid: getuid(), startTime: 123_000_002)))
        XCTAssertFalse(Inspector.sameTarget(expected, .init(pid: pid + 1, uid: getuid(), startTime: expected.startTime)))
        XCTAssertFalse(Inspector.sameTarget(expected, .init(pid: pid, uid: 0, startTime: expected.startTime)))
        for blocked in [ServiceProcess(pid: 1, uid: getuid(), startTime: 1),
                        ServiceProcess(pid: getpid(), uid: getuid(), startTime: 1),
                        ServiceProcess(pid: pid, uid: 0, startTime: 1),
                        ServiceProcess(pid: pid, uid: getuid(), startTime: nil)] {
            XCTAssertFalse(blocked.canTerminate)
            XCTAssertFalse(Inspector.terminate(blocked))
        }
        let exited = Inspector.process(pid: Int32.max, reportedName: "sshd")
        XCTAssertEqual(exited.reportedName, "sshd")
        XCTAssertNil(exited.uid)
        XCTAssertNil(exited.binaryPath)
        XCTAssertNil(exited.startTime)
    }

    func testSelectionIdentityDistinguishesReusedPID() {
        let proc = ServiceProcess(pid: 100, reportedName: "ssh", uid: 501, startTime: 100_001)
        let first = ServiceListener(kind: .tcpListener, family: .ipv6, endpoint: .init(host: "::1", port: 3000),
                                    process: proc, binding: .loopback)
        var reused = first
        reused.process.startTime = 100_002
        XCTAssertNotEqual(first.id, reused.id)
        reused = first
        reused.routes = [.init(kind: .funnel, frontendPort: 443)]
        XCTAssertEqual(first.id, reused.id)
    }

    func testNetworkDaemonsHaveExplanationsSeparateFromReportedNames() {
        let humanizer = ProcessHumanizer()
        for name in ["tailscaled", "cloudflared", "sshd", "ssh", "ngrok", "bore", "frpc", "autossh",
                     "cupsd", "rapportd", "mediasharingd", "go2rtc", "caddy", "nginx", "haproxy",
                     "postgres", "redis-server", "socat", "mitmproxy", "wireguard-go", "zerotier-one", "tor"] {
            let process = ServiceProcess(reportedName: name)
            let descriptor = humanizer.describe(executableName: name, path: "")
            XCTAssertNotEqual(descriptor.explanation, "основной процесс", name)
            XCTAssertNotEqual(descriptor.explanation, process.reportedName)
            XCTAssertEqual(process.reportedName, name)
        }
    }

    func testWellKnownNotesRespectProtocolAndNeverGuessReachability() {
        XCTAssertEqual(Inspector.wellKnownPortNote(port: 5432, protocol: .tcpListener), "PostgreSQL")
        XCTAssertEqual(Inspector.wellKnownPortNote(port: 5353, protocol: .udpBound), "mDNS / Bonjour")
        XCTAssertNil(Inspector.wellKnownPortNote(port: 22, protocol: .udpBound))
        XCTAssertNil(Inspector.wellKnownPortNote(port: 65535, protocol: .tcpListener))
    }
}
