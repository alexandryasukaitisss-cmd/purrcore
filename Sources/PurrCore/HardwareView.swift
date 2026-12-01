import AppKit
import PurrCoreCore
import SwiftUI

struct HardwareDashboard: View {
    @ObservedObject var model: AppModel
    @AppStorage(AppDefaults.appLanguage) private var appLanguage = AppLanguage.system.rawValue

    @State private var displaysExpanded = true
    @State private var portsExpanded = true
    @State private var peripheralsExpanded = true
    @State private var powerExpanded = true

    @State private var selectedPortID: String?
    @State private var dockCableChanged = false
    @State private var showHAConfig = false
    @State private var haBaseURL = ""
    @State private var haEntityID = ""
    @State private var haDisplayName = ""
    @State private var haToken = ""
    @State private var haEnabled = false

    private var hardware: HardwareSnapshot {
        model.hardware
    }

    private var activePortsCount: Int {
        hardware.ports.filter(\.isConnected).count
    }

    private var selectedPort: USBCPortInspection? {
        if let id = selectedPortID, let match = hardware.ports.first(where: { $0.id == id }) {
            return match
        }
        return hardware.ports.first(where: { $0.portKind == .usbC && $0.isConnected })
            ?? hardware.ports.first(where: { $0.portKind == .usbC })
            ?? hardware.ports.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summaryStrip
                displaysSection
                portsSection
                peripheralsSection
                powerSection
            }
            .padding(18)
        }
        .id(appLanguage)
        .onAppear {
            syncHAFieldsFromModel()
            applyRequestedFocus()
            model.refreshHardware(force: false)
        }
        .onChange(of: model.requestedHardwareFocus) { _, _ in
            applyRequestedFocus()
        }
    }

    private func applyRequestedFocus() {
        guard let focus = model.requestedHardwareFocus else { return }
        switch focus {
        case .displays: displaysExpanded = true
        case .ports: portsExpanded = true
        case .peripherals: peripheralsExpanded = true
        case .power: powerExpanded = true
        }
        model.requestedHardwareFocus = nil
    }

    private func syncHAFieldsFromModel() {
        haEnabled = model.haPowerConfig.enabled
        haBaseURL = model.haPowerConfig.baseURL
        haEntityID = model.haPowerConfig.entityID
        haDisplayName = model.haPowerConfig.displayName
        haToken = HomeAssistantTokenStore.loadToken()
    }

    // MARK: - Top Summary Strip (Matches OverviewDashboard Ledger Style)

    private var summaryStrip: some View {
        HStack(spacing: 0) {
            summaryCell(
                title: tr("Дисплеи"),
                value: displaySummaryValue,
                subtitle: displaySummarySubtitle
            )
            summaryDivider
            summaryCell(
                title: tr("Порты"),
                value: "\(activePortsCount) / \(hardware.ports.count)",
                subtitle: activePortsCount > 0 ? tr("активных подключений") : tr("нет активных портов")
            )
            summaryDivider
            summaryCell(
                title: tr("Периферия"),
                value: peripheralSummaryValue,
                subtitle: peripheralSummarySubtitle
            )
            summaryDivider
            summaryCell(
                title: tr("Питание"),
                value: powerSummaryValue,
                subtitle: powerSummarySubtitle
            )
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
    }

    private func summaryCell(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var displaySummaryValue: String {
        guard let primary = hardware.displays.first(where: { !$0.isBuiltIn }) ?? hardware.displays.first else {
            return "—"
        }
        if let hz = primary.activeHz {
            return "\(primary.physicalWidth)×\(primary.physicalHeight) · \(formatHz(hz))"
        }
        return "\(primary.physicalWidth)×\(primary.physicalHeight)"
    }

    private var displaySummarySubtitle: String {
        guard let primary = hardware.displays.first(where: { !$0.isBuiltIn }) ?? hardware.displays.first else {
            return tr("Нет данных")
        }
        switch primary.diagnosis {
        case let .higherModeInMacOS(_, offered):
            return tr("macOS предлагает до %@", formatHz(offered))
        case let .edidExceedsMacOS(edid, _):
            return tr("EDID до %@ — проверь цепочку", formatHz(edid))
        case .optimal:
            return primary.linkSummary ?? primary.name
        case .unknown:
            return primary.name
        }
    }

    private var peripheralSummaryValue: String {
        let withPct = hardware.peripherals.compactMap { item -> (String, Int)? in
            guard item.isConnected, let pct = item.batteryPercent else { return nil }
            return (item.name, pct)
        }
        if let lowest = withPct.min(by: { $0.1 < $1.1 }) {
            return "\(lowest.1)%"
        }
        let connected = hardware.peripherals.filter(\.isConnected).count
        return connected > 0 ? "\(connected)" : "—"
    }

    private var peripheralSummarySubtitle: String {
        let withPct = hardware.peripherals.compactMap { item -> (String, Int)? in
            guard item.isConnected, let pct = item.batteryPercent else { return nil }
            return (item.name, pct)
        }
        if let lowest = withPct.min(by: { $0.1 < $1.1 }) {
            return lowest.0
        }
        return hardware.peripherals.isEmpty ? tr("Нет беспроводных устройств") : tr("заряд не передаётся")
    }

    private var powerSummaryValue: String {
        switch hardware.builtInPower {
        case let .batteryFlow(watts, _, _):
            return String(format: "%.1f %@", watts, tr("Вт"))
        case .unavailableOnDesktop, .unavailable:
            if let plug = hardware.externalPlug, plug.errorMessage == nil {
                return String(format: "%.1f %@", plug.watts, tr("Вт"))
            }
            return "—"
        }
    }

    private var powerSummarySubtitle: String {
        switch hardware.builtInPower {
        case let .batteryFlow(_, isCharging, _):
            return isCharging ? tr("Батарея заряжается") : tr("Батарея отдаёт")
        case .unavailableOnDesktop, .unavailable:
            if let plug = hardware.externalPlug, plug.errorMessage == nil {
                return plug.label
            }
            return tr("Нет встроенного датчика")
        }
    }

    // MARK: - Section 1: Displays («Куда делись 16 Гц?» + «Проверка дока» A/B)

    private var displaysSection: some View {
        collapsibleCard(
            title: tr("Дисплеи и частота"),
            symbol: "display",
            badge: "\(hardware.displays.count)",
            isExpanded: $displaysExpanded
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if hardware.displays.isEmpty {
                    Text(tr("Активные дисплеи не обнаружены."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(hardware.displays) { display in
                        displayRow(display)
                        if display.id != hardware.displays.last?.id {
                            Divider()
                        }
                    }

                    if let baseline = model.dockBaseline,
                       let currentDisplay = matchingDisplay(for: baseline)
                    {
                        Divider()
                        dockComparisonCard(baseline: baseline, current: currentDisplay)
                    }
                }
            }
        }
    }

    private func displayRow(_ display: DisplayInspection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(display.name)
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(display.physicalWidth)×\(display.physicalHeight)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let link = display.linkSummary {
                    badgePill(link, tint: .secondary)
                }
                if display.supportsHDR == true {
                    badgePill("HDR", tint: .secondary)
                }
                if display.supportsVRR == true {
                    badgePill("VRR", tint: .secondary)
                }
                Spacer()
                if !display.isBuiltIn {
                    Button(tr("Запомнить (A)")) {
                        model.saveDockBaseline(for: display)
                    }
                    .controlSize(.small)
                    .help(tr("Сохранить текущее подключение (например, через док), затем переподключить монитор напрямую для сравнения"))
                }
            }

            HStack(spacing: 18) {
                metricColumn(
                    label: tr("Заявлено EDID"),
                    value: display.edidMaxHz.map(formatHz) ?? tr("недоступно")
                )
                metricColumn(
                    label: tr("Предложено macOS"),
                    value: display.macOSMaxOfferedHz.map(formatHz) ?? tr("недоступно")
                )
                metricColumn(
                    label: tr("Выбрано сейчас"),
                    value: display.activeHz.map { hz in
                        display.supportsVRR == true ? "\(formatHz(hz)) (VRR)" : formatHz(hz)
                    } ?? tr("недоступно")
                )
            }

            displayDiagnosisLine(display)
        }
    }

    @ViewBuilder
    private func displayDiagnosisLine(_ display: DisplayInspection) -> some View {
        switch display.diagnosis {
        case let .higherModeInMacOS(currentHz, offeredHz):
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.blue)
                Text(tr("Выбрано %@, но macOS уже предлагает %@ при этом же разрешении — кабель менять не нужно.", formatHz(currentHz), formatHz(offeredHz)))
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer(minLength: 6)
                Button(tr("Настройки дисплеев")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.mini)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case let .edidExceedsMacOS(edidHz, offeredHz):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(tr("EDID монитора заявляет %@, но macOS на этом подключении предлагает до %@. Проверь через «Запомнить (A)» в обход дока или с другим кабелем.", formatHz(edidHz), formatHz(offeredHz)))
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .optimal:
            EmptyView()
        case .unknown:
            Text(tr("Драйвер не отдал полный EDID для этого подключения."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func matchingDisplay(for baseline: DockComparisonSnapshot) -> DisplayInspection? {
        hardware.displays.first(where: { $0.name == baseline.displayName })
            ?? hardware.displays.first(where: { !$0.isBuiltIn })
            ?? hardware.displays.first
    }

    private func dockComparisonCard(baseline: DockComparisonSnapshot, current: DisplayInspection) -> some View {
        let currentSnap = DockComparisonSnapshot(from: current)
        let result = DockComparisonResult.compare(
            baseline: baseline,
            current: currentSnap,
            cableAlsoChanged: dockCableChanged
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(tr("Проверка дока (A → B)"), systemImage: "arrow.left.arrow.right")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Toggle(tr("Кабель тоже менялся"), isOn: $dockCableChanged)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.caption)
                Button(tr("Сбросить A")) {
                    model.clearDockBaseline()
                }
                .controlSize(.mini)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Снимок A · %@", relativeAgeString(since: baseline.capturedAt)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(baseline.physicalWidth)×\(baseline.physicalHeight) · \(baseline.macOSMaxOfferedHz.map(formatHz) ?? "—")\(baseline.linkSummary.map { " · \($0)" } ?? "")")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                }
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Сейчас (B)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(currentSnap.physicalWidth)×\(currentSnap.physicalHeight) · \(currentSnap.macOSMaxOfferedHz.map(formatHz) ?? "—")\(currentSnap.linkSummary.map { " · \($0)" } ?? "")")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                }
            }

            Text(dockOutcomeText(result))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func dockOutcomeText(_ result: DockComparisonResult) -> String {
        switch result.outcome {
        case let .directUnlockedHigherMode(beforeHz, afterHz, whereChanged):
            let cableNote = result.cableAlsoChanged ? tr(" (кабель также менялся)") : ""
            return tr("Сейчас доступно %@ вместо %@ (изменилось: %@)%@. В обход прежней цепочки режим появился.", formatHz(afterHz), formatHz(beforeHz), whereChanged, cableNote)
        case let .baselineHadHigherMode(beforeHz, afterHz):
            return tr("В снимке A было доступно %@, сейчас — %@.", formatHz(beforeHz), formatHz(afterHz))
        case .identical:
            return tr("Максимальная частота на этом разрешении не изменилась. Переподключи монитор напрямую и нажми «Обновить».")
        case .mismatchWarning:
            return tr("Сравниваются разные разрешения — для честной проверки выстави одинаковое разрешение, HDR и VRR.")
        }
    }

    // MARK: - Section 2: USB-C / Thunderbolt Ports & Honest Mode Pinout

    private var portsSection: some View {
        collapsibleCard(
            title: tr("Порты USB-C / Thunderbolt"),
            symbol: "cable.connector.horizontal",
            badge: "\(activePortsCount)/\(hardware.ports.count)",
            isExpanded: $portsExpanded
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if hardware.ports.isEmpty {
                    Text(tr("На этом Mac свойства IOPort не опубликованы драйвером."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(hardware.ports) { port in
                                portChip(port, isSelected: selectedPort?.id == port.id)
                            }
                        }
                    }

                    if let port = selectedPort {
                        Divider()
                        selectedPortDetails(port)
                    }
                }
            }
        }
    }

    private func portChip(_ port: USBCPortInspection, isSelected: Bool) -> some View {
        Button {
            selectedPortID = port.id
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(port.isConnected ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(portDisplayTitle(port))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                    Text(portShortSummary(port))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func selectedPortDetails(_ port: USBCPortInspection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                metricColumn(
                    label: tr("Статус"),
                    value: port.isConnected ? tr("Подключён") : tr("Свободен")
                )
                metricColumn(
                    label: tr("Транспорты"),
                    value: port.activeTransports.isEmpty ? "—" : port.activeTransports.joined(separator: " · ")
                )
                if port.portKind == .usbC {
                    metricColumn(
                        label: tr("Ориентация штекера"),
                        value: orientationText(port.plugOrientation)
                    )
                }
                if port.dpMode != .none {
                    metricColumn(
                        label: tr("Видео"),
                        value: dpModeText(port)
                    )
                }
            }

            if !port.connectedDeviceNames.isEmpty || port.dpDisplayName != nil {
                let devices = ([port.dpDisplayName].compactMap { $0 } + port.connectedDeviceNames)
                HStack(spacing: 6) {
                    Text(tr("Устройства:"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(devices.joined(separator: " · "))
                        .font(.caption.weight(.medium))
                }
            }

            if let emarker = port.emarker {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(emarkerSummary(emarker))
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else if port.isConnected && port.portKind == .usbC {
                Text(tr("Ответ E-Marker (SOP') не получен — это не означает автоматически лимит 60 Вт или неисправность кабеля."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if port.portKind == .usbC {
                typeCPinoutDiagram(for: port)
            }
        }
    }

    private func typeCPinoutDiagram(for port: USBCPortInspection) -> some View {
        let rows = TypeCPinoutMapper.rows(for: port)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("Схема контактов USB-C (по спецификации, не электрический пробник)"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if port.isConnected && port.plugOrientation == nil {
                    Text(tr("Ориентация неизвестна — пары не выделены"))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            VStack(spacing: 4) {
                pinRowView(rows.top)
                pinRowView(rows.bottom)
            }
            .padding(8)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }

            HStack(spacing: 12) {
                legendDot(.vbus, "VBUS")
                legendDot(.cc, "CC / VCONN")
                legendDot(.displayPort, "DisplayPort")
                legendDot(.usb3, "USB3")
                legendDot(.usb4, "USB4")
                legendDot(.usb2, "USB2")
                legendDot(.sbuAux, "AUX / SBU")
            }
        }
    }

    private func pinRowView(_ pins: [TypeCPinSpec]) -> some View {
        HStack(spacing: 3) {
            ForEach(pins) { pin in
                VStack(spacing: 1) {
                    Text(pin.pinName)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(pin.signalLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(pin.isActive ? pinColor(pin.role) : .secondary.opacity(0.55))
                }
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(pin.isActive ? pinColor(pin.role).opacity(0.14) : Color.primary.opacity(0.03))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(pin.isActive ? pinColor(pin.role).opacity(0.35) : Color.primary.opacity(0.06), lineWidth: 0.75)
                }
            }
        }
    }

    private func legendDot(_ role: TypeCPinRole, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(pinColor(role))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    private func pinColor(_ role: TypeCPinRole) -> Color {
        switch role {
        case .gnd: .secondary
        case .vbus: .red
        case .cc, .vconn: .orange
        case .usb2: .teal
        case .usb3: .blue
        case .displayPort: .green
        case .usb4: .indigo
        case .sbuAux: .purple
        case .inactive: .secondary
        }
    }

    // MARK: - Section 3: Peripheral Batteries with Honest Freshness

    private var peripheralsSection: some View {
        collapsibleCard(
            title: tr("Батареи периферии"),
            symbol: "battery.75percent",
            badge: "\(hardware.peripherals.count)",
            isExpanded: $peripheralsExpanded
        ) {
            if hardware.peripherals.isEmpty {
                Text(tr("Подключённые беспроводные устройства (HID / Bluetooth) не найдены."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(hardware.peripherals) { device in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(device.isConnected ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(peripheralSubtitle(device))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let pct = device.batteryPercent {
                                Text("\(pct)%")
                                    .font(.system(size: 13, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(pct <= 15 ? .orange : .primary)
                            } else {
                                Text(tr("не передаётся"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if device.id != hardware.peripherals.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func peripheralSubtitle(_ device: PeripheralBatteryItem) -> String {
        if !device.isConnected {
            let age = relativeAgeString(since: device.lastSeenAt)
            return device.batteryPercent != nil
                ? tr("отключено · последнее известное · %@", age)
                : tr("отключено · %@", age)
        }
        if device.batteryPercent == nil {
            return "\(device.transport) · " + tr("устройство не публикует процент заряда в IOKit")
        }
        if let changedAt = device.reportChangedAt {
            return "\(device.transport) · " + tr("отчёт обновлён %@", relativeAgeString(since: changedAt))
        }
        return "\(device.transport) · " + tr("давность измерения неизвестна")
    }

    // MARK: - Section 4: Honest Power & Optional Home Assistant Smart Plug

    private var powerSection: some View {
        collapsibleCard(
            title: tr("Питание (честные ватты)"),
            symbol: "bolt",
            badge: nil,
            isExpanded: $powerExpanded
        ) {
            VStack(alignment: .leading, spacing: 10) {
                switch hardware.builtInPower {
                case let .batteryFlow(watts, isCharging, adapterWatts):
                    HStack(spacing: 18) {
                        metricColumn(
                            label: isCharging ? tr("Батарея заряжается") : tr("Батарея отдаёт"),
                            value: String(format: "%.1f %@", watts, tr("Вт"))
                        )
                        if let adapterWatts {
                            metricColumn(
                                label: tr("Номинал адаптера"),
                                value: "\(adapterWatts) \(tr("Вт"))"
                            )
                        }
                    }
                    Text(tr("Значение рассчитано из одного снимка напряжения и тока батареи (V × I)."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .unavailableOnDesktop:
                    Text(tr("Встроенное измерение энергопотребления на настольном Mac недоступно без root — PurrCore не суммирует CPU+GPU под видом расхода всего Mac."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .unavailable:
                    Text(tr("Встроенный датчик питания недоступен."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Внешняя розетка Home Assistant (опционально)"))
                            .font(.system(size: 12, weight: .medium))
                        if let plug = hardware.externalPlug {
                            if let err = plug.errorMessage {
                                Text(haErrorText(err))
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text(tr("%@ · %.1f Вт · пик 60 с: %.1f Вт · %@", plug.label, plug.watts, plug.peak60sWatts, relativeAgeString(since: plug.fetchedAt)))
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                        } else {
                            Text(tr("Показывает мощность у розетки отдельной строкой, не подменяя мощность Mac."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(showHAConfig ? tr("Скрыть") : tr("Настроить")) {
                        showHAConfig.toggle()
                    }
                    .controlSize(.small)
                }

                if showHAConfig {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(tr("Читать датчик мощности из Home Assistant"), isOn: $haEnabled)
                            .controlSize(.small)
                        HStack(spacing: 8) {
                            TextField("http://homeassistant.local:8123", text: $haBaseURL)
                                .textFieldStyle(.roundedBorder)
                            TextField("sensor.desk_plug_power", text: $haEntityID)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack(spacing: 8) {
                            TextField(tr("Подпись (например, Розетка стола)"), text: $haDisplayName)
                                .textFieldStyle(.roundedBorder)
                            SecureField(tr("Токен HA (в Keychain)"), text: $haToken)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Spacer()
                            Button(tr("Сохранить и проверить")) {
                                let cfg = HomeAssistantPlugConfig(
                                    enabled: haEnabled,
                                    baseURL: haBaseURL,
                                    entityID: haEntityID,
                                    displayName: haDisplayName
                                )
                                model.saveHomeAssistantPowerConfig(cfg, token: haToken)
                                showHAConfig = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
    }

    // MARK: - Shared UI Helpers

    private func collapsibleCard<Content: View>(
        title: String,
        symbol: String,
        badge: String?,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Label(title, systemImage: symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                    if let badge {
                        badgePill(badge, tint: .secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                Divider()
                    .padding(.horizontal, 14)
                content()
                    .padding(14)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func metricColumn(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
        }
    }

    private func badgePill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func formatHz(_ hz: Double) -> String {
        if abs(hz - hz.rounded()) < 0.1 {
            return "\(Int(hz.rounded())) \(tr("Гц"))"
        }
        return String(format: "%.1f %@", hz, tr("Гц"))
    }

    private func portDisplayTitle(_ port: USBCPortInspection) -> String {
        switch port.portKind {
        case .hdmi: return "HDMI \(port.portNumber)"
        case .usbC: return "USB-C #\(port.portNumber)"
        case .other: return port.name
        }
    }

    private func portShortSummary(_ port: USBCPortInspection) -> String {
        guard port.isConnected else { return tr("свободен") }
        if let dp = port.dpDisplayName { return dp }
        if let dev = port.connectedDeviceNames.first { return dev }
        if !port.activeTransports.isEmpty { return port.activeTransports.joined(separator: "·") }
        return tr("подключён")
    }

    private func orientationText(_ orientation: PlugOrientation?) -> String {
        switch orientation {
        case .normal: tr("Прямая (1)")
        case .flipped: tr("Перевёрнутая (2)")
        case nil: tr("неизвестно")
        }
    }

    private func dpModeText(_ port: USBCPortInspection) -> String {
        let mode: String
        switch port.dpMode {
        case .dpAltMode: mode = "DP Alt Mode"
        case .usb4Tunnel: mode = tr("DP в туннеле USB4")
        case .none: mode = "—"
        }
        if let link = port.dpLinkSummary {
            return "\(mode) · \(link)"
        }
        return mode
    }

    private func emarkerSummary(_ emarker: EMarkerCapability) -> String {
        var parts: [String] = [tr("Номинал кабеля (E-Marker SOP'):"), emarker.productTypeDescription]
        if let watts = emarker.maxRatedWatts, let amps = emarker.maxCurrentAmps {
            parts.append("\(amps) A / \(watts) \(tr("Вт"))")
        }
        if let speed = emarker.speedDescription {
            parts.append(speed)
        }
        return parts.joined(separator: " · ")
    }

    private func relativeAgeString(since date: Date) -> String {
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return tr("%@ с назад", String(sec)) }
        let min = sec / 60
        if min < 60 { return tr("%@ мин назад", String(min)) }
        let hrs = min / 60
        return tr("%@ ч назад", String(hrs))
    }

    private func haErrorText(_ code: String) -> String {
        switch code {
        case "token_missing": tr("Добавь долгоживущий токен Home Assistant.")
        case "invalid_url": tr("Некорректный URL Home Assistant.")
        case "parse_error": tr("Датчик не вернул числовое значение в ваттах.")
        default: tr("Не удалось получить данные от Home Assistant.")
        }
    }
}
