import CoreGraphics
import Foundation
import PurrCoreCore
import XCTest

final class HardwareInspectorTests: XCTestCase {
    func testParsesReal256ByteMiMonitorEDIDAndRejectsBadChecksum() {
        // Real 256-byte EDID captured from Apple Silicon IORegistry (Mi Monitor, XMI, 1920x1080 @ 100Hz + 75Hz + 60Hz).
        let hex =
            "00ffffffffffff0061a9a1270101010132220103803c21782aa201ad4f46a9270e5054a5cb0081809500a9c0d1c001010101010101016a5e00a0a0a029503020350055502100001a000000fc004d69204d6f6e69746f720a2020000000ff0036333035393130303133363038000000fd0030641ca03c000a2020202020200173" +
            "02033af149010312130414051f9023097f078301000067030c00100038446dd85dc401788000000000000000e305c000e6060701626200e200caf27600a0a0a034503020350055502100001a5aa000a0a0a046503040350055502100001e000000000000000000000000000000000000000000000000000000000000000000c5"
        let data = Data(hexString: hex)!
        let parsed = EDIDParser.parse(data)

        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.manufacturerID, "XMI")
        XCTAssertEqual(parsed?.productName, "Mi Monitor")
        XCTAssertEqual(parsed?.rangeMinHz, 48)
        XCTAssertEqual(parsed?.rangeMaxHz, 100)
        // The real Mi Monitor EDID declares 2560x1440 DTDs (60Hz / 75Hz / 100Hz across base + CTA-861).
        let maxQHD = parsed?.maxDeclaredHz(width: 2560, height: 1440) ?? 0
        XCTAssertGreaterThanOrEqual(maxQHD, 99.0)
        XCTAssertLessThanOrEqual(maxQHD, 101.0)

        // Corrupt 1 byte -> base checksum must fail cleanly.
        var bad = data
        bad[20] ^= 0xFF
        XCTAssertNil(EDIDParser.parse(bad))
    }

    func testDecodesRealEMarkerSOPpVDO100WAnd240WEPR() {
        let vdo100W = Data([0x41, 0x48, 0x08, 0x00]) // 5A (bits 6:5 = 2), 20V (bits 10:9 = 0), USB 3.2 Gen 1 (bits 2:0 = 1)
        let vdos = [Data([0x00, 0x00, 0x00, 0x18]), Data(count: 4), Data(count: 4), vdo100W]
        let parsed = EMarkerCapability.parse(vdos: vdos, productTypeDescription: "Passive Cable", specRevision: 3)

        XCTAssertEqual(parsed?.maxCurrentAmps, 5)
        XCTAssertEqual(parsed?.maxVoltageVolts, 20)
        XCTAssertEqual(parsed?.maxRatedWatts, 100)
        XCTAssertEqual(parsed?.speedDescription, "USB 3.2 Gen 1 (5 Gbps)")

        // 5A (bits 6:5 = 2 -> 0x40), 50V EPR (bits 10:9 = 3 -> 0x0600), USB4 Gen 3 (3)
        let eprVal: UInt32 = 3 | (2 << 5) | (3 << 9)
        let eprData = Data([
            UInt8(eprVal & 0xFF),
            UInt8((eprVal >> 8) & 0xFF),
            UInt8((eprVal >> 16) & 0xFF),
            UInt8((eprVal >> 24) & 0xFF)
        ])
        let parsedEPR = EMarkerCapability.parse(
            vdos: [Data(count: 4), Data(count: 4), Data(count: 4), eprData],
            productTypeDescription: "Passive Cable",
            specRevision: 3
        )
        XCTAssertEqual(parsedEPR?.maxRatedWatts, 240)
        XCTAssertEqual(parsedEPR?.speedDescription, "USB4 Gen 3 (40 Gbps)")
    }

    func testTypeCPinoutHighlightsOnlyWhenOrientationAndTransportsAreKnown() {
        let unknownPort = USBCPortInspection(
            id: "u1", name: "Port-USB-C@2", portKind: .usbC, portNumber: 2,
            isConnected: true, plugOrientation: nil, activeTransports: ["CC", "USB3"],
            activeCable: nil, opticalCable: nil, dpMode: .none, dpLinkSummary: nil,
            dpDisplayName: nil, emarker: nil, connectedDeviceNames: []
        )
        let unknownRows = TypeCPinoutMapper.rows(for: unknownPort)
        XCTAssertTrue(unknownRows.top.allSatisfy { !$0.isActive })
        XCTAssertTrue(unknownRows.bottom.allSatisfy { !$0.isActive })

        let dpFlipped = USBCPortInspection(
            id: "u2", name: "Port-USB-C@1", portKind: .usbC, portNumber: 1,
            isConnected: true, plugOrientation: .flipped, activeTransports: ["CC", "DisplayPort"],
            activeCable: false, opticalCable: false, dpMode: .dpAltMode, dpLinkSummary: "HBR3 × 4",
            dpDisplayName: "GB27V1", emarker: nil, connectedDeviceNames: []
        )
        let flippedRows = TypeCPinoutMapper.rows(for: dpFlipped)
        // Flipped orientation activates CC2 on B5 and all 4 DP pairs + AUX.
        XCTAssertTrue(flippedRows.bottom.first(where: { $0.id == "B5" })?.role == .cc)
        XCTAssertTrue(flippedRows.top.first(where: { $0.id == "A2" })?.role == .displayPort)
        XCTAssertTrue(flippedRows.top.first(where: { $0.id == "A8" })?.role == .sbuAux)
    }

    func testDockComparisonDetectsUnlockedRefreshRate() {
        let dockDisplay = DisplayInspection(
            id: "d1", displayID: 1, name: "GB27V1", isBuiltIn: false,
            physicalWidth: 3840, physicalHeight: 2160, activeHz: 144,
            macOSMaxOfferedHz: 144, edidMaxHz: 160, edidRangeMaxHz: 160,
            linkSummary: "HBR3 × 4", supportsHDR: true, supportsVRR: true, connectionDescription: "USB-C"
        )
        let directDisplay = DisplayInspection(
            id: "d1", displayID: 1, name: "GB27V1", isBuiltIn: false,
            physicalWidth: 3840, physicalHeight: 2160, activeHz: 160,
            macOSMaxOfferedHz: 160, edidMaxHz: 160, edidRangeMaxHz: 160,
            linkSummary: "HBR3 × 4", supportsHDR: true, supportsVRR: true, connectionDescription: "USB-C"
        )
        let diff = DockComparisonResult.compare(
            baseline: DockComparisonSnapshot(from: dockDisplay),
            current: DockComparisonSnapshot(from: directDisplay),
            cableAlsoChanged: false
        )
        if case let .directUnlockedHigherMode(beforeHz, afterHz, _) = diff.outcome {
            XCTAssertEqual(beforeHz, 144)
            XCTAssertEqual(afterHz, 160)
        } else {
            XCTFail("Expected directUnlockedHigherMode")
        }
    }

    func testPeripheralBatteryCachePreservesAgeAndDisconnection() {
        let suiteName = "PurrCoreTests.Battery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let cache = PeripheralBatteryCache(defaults: defaults, storageKey: "test.cache")

        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let t2 = Date(timeIntervalSince1970: 3_000)
        let t3 = Date(timeIntervalSince1970: 4_000)

        let dev80 = PeripheralBatteryItem(id: "mouse", name: "G304", transport: "BLE", batteryPercent: 80, isConnected: true, reportChangedAt: nil, lastSeenAt: t0)
        let r0 = cache.merge(liveDevices: [dev80], now: t0)
        XCTAssertNil(r0.first?.reportChangedAt, "Initial reading age is unknown until a delta occurs")

        let dev79 = PeripheralBatteryItem(id: "mouse", name: "G304", transport: "BLE", batteryPercent: 79, isConnected: true, reportChangedAt: nil, lastSeenAt: t1)
        let r1 = cache.merge(liveDevices: [dev79], now: t1)
        XCTAssertEqual(r1.first?.reportChangedAt, t1)

        // Repeated identical read must NOT reset reportChangedAt!
        let r2 = cache.merge(liveDevices: [dev79], now: t2)
        XCTAssertEqual(r2.first?.reportChangedAt, t1)
        XCTAssertEqual(r2.first?.lastSeenAt, t2)

        // Disconnection keeps last known percent (never turns into 0%).
        let r3 = cache.merge(liveDevices: [], now: t3)
        XCTAssertEqual(r3.first?.isConnected, false)
        XCTAssertEqual(r3.first?.batteryPercent, 79)
        XCTAssertEqual(r3.first?.reportChangedAt, t1)
    }

    func testDiagnosticVerdictFollowsAstraPriorityAndSilenceRules() {
        let now = Date()
        let calmSnap = SystemSnapshot(
            timestamp: now,
            cpuPercent: 18,
            coreCount: 1,
            perCoreCPU: [18],
            coreClusters: [],
            gpuPercent: 5,
            memory: MemorySnapshot(
                totalBytes: 16_000_000_000,
                usedBytes: 8_000_000_000,
                appBytes: 5_000_000_000,
                wiredBytes: 2_000_000_000,
                compressedBytes: 1_000_000_000,
                cachedBytes: 0,
                swapUsedBytes: 3_500_000_000,
                pressure: .normal
            ),
            network: ThroughputSnapshot(downloadBytesPerSecond: 0, uploadBytesPerSecond: 0),
            disk: ThroughputSnapshot(downloadBytesPerSecond: 0, uploadBytesPerSecond: 0),
            thermalState: .nominal,
            processes: [],
            availability: MetricAvailability()
        )

        // Swap 3.5 GB with NORMAL memory pressure -> cat stays silent (nil)!
        let silent = DiagnosticVerdictEngine.evaluate(
            snapshot: calmSnap,
            hardware: HardwareSnapshot(capturedAt: now, displays: [], ports: [], peripherals: [], builtInPower: .unavailableOnDesktop, externalPlug: nil),
            sustainedPressureSeconds: 0,
            sustainedHighCPUSeconds: 0,
            now: now
        )
        XCTAssertNil(silent)

        // Display where macOS offers 160Hz but 144Hz is active -> surfaces display verdict.
        let disp = DisplayInspection(
            id: "d1", displayID: 1, name: "GB27V1", isBuiltIn: false,
            physicalWidth: 3840, physicalHeight: 2160, activeHz: 144,
            macOSMaxOfferedHz: 160, edidMaxHz: 160, edidRangeMaxHz: 160,
            linkSummary: "HBR3 × 4", supportsHDR: true, supportsVRR: false, connectionDescription: "USB-C"
        )
        let hw = HardwareSnapshot(capturedAt: now, displays: [disp], ports: [], peripherals: [], builtInPower: .unavailableOnDesktop, externalPlug: nil)
        let dispVerdict = DiagnosticVerdictEngine.evaluate(
            snapshot: calmSnap,
            hardware: hw,
            sustainedPressureSeconds: 0,
            sustainedHighCPUSeconds: 0,
            now: now
        )
        XCTAssertEqual(dispVerdict?.destination, DiagnosticVerdictDestination.hardwareDisplays)
        if let kind = dispVerdict?.kind, case let .displayHigherModeInMacOS(_, currentHz, offeredHz) = kind {
            XCTAssertEqual(currentHz, 144)
            XCTAssertEqual(offeredHz, 160)
        } else {
            XCTFail("Expected displayHigherModeInMacOS")
        }
    }

    func testSinglePortraitPhotoAutoDetectsAsSinglePhotoInsteadOfSlicing() throws {
        // Draw a continuous cat silhouette occupying the center of a 300x400 portrait photo on beige background.
        let w = 300, h = 400
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(red: 0.92, green: 0.89, blue: 0.84, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.22, green: 0.16, blue: 0.12, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 55, y: 50, width: 190, height: 300))
        let img = ctx.makeImage()!

        let detected = PetSpriteProcessor.detectGrid(for: img)
        XCTAssertEqual(detected.columns, 1)
        XCTAssertEqual(detected.rows, 1)

        let processed = try PetSpriteProcessor.process(sourceFrames: [img], isAnimated: false, options: PetImportOptions(gridPreset: .auto))
        XCTAssertTrue(processed.detectedSinglePhoto)
        XCTAssertEqual(processed.frames.count, 8) // gentle bounce frames
    }

    func testVirtualDummyDisplayDetection() {
        // BetterDisplay virtual HiDPI dummy (vendor 0xF0F0) must always be filtered out.
        XCTAssertTrue(HardwareInspector.isVirtualDummyDisplay(vendorNumber: 0xF0F0, isBuiltIn: false, mirroredByOtherDisplay: true))
        XCTAssertTrue(HardwareInspector.isVirtualDummyDisplay(vendorNumber: 0xF0F0, isBuiltIn: false, mirroredByOtherDisplay: false))
        // Synthetic zero-vendor display mirrored by a physical monitor must be filtered out.
        XCTAssertTrue(HardwareInspector.isVirtualDummyDisplay(vendorNumber: 0x0000, isBuiltIn: false, mirroredByOtherDisplay: true))
        // Real external monitor (e.g. Xiaomi 0x61A9) and built-in Apple panel must never be filtered.
        XCTAssertFalse(HardwareInspector.isVirtualDummyDisplay(vendorNumber: 0x61A9, isBuiltIn: false, mirroredByOtherDisplay: false))
        XCTAssertFalse(HardwareInspector.isVirtualDummyDisplay(vendorNumber: 0x0610, isBuiltIn: true, mirroredByOtherDisplay: false))
    }

    func testResolveMacIdentityFormFactors() {
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "Mac16,10", hasBattery: false).formFactor, .macMini)
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "Mac15,12", hasBattery: true).formFactor, .macBook)
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "MacBookPro18,3", hasBattery: false).formFactor, .macBook)
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "Mac14,13", hasBattery: false).formFactor, .macStudio)
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "Mac16,2", hasBattery: false).formFactor, .iMac)
        XCTAssertEqual(HardwareInspector.resolveMacIdentity(model: "Mac14,8", hasBattery: false).formFactor, .macPro)
    }
}

private extension Data {
    init?(hexString: String) {
        let chars = Array(hexString)
        guard chars.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else { return nil }
            bytes.append(byte)
        }
        self.init(bytes)
    }
}
