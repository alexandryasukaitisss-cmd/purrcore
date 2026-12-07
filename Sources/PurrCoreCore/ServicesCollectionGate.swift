// The dashboard owns this gate. Other surfaces can read the snapshot, never the collector.
public struct ServicesCollectionGate: Sendable {
    public enum Action: Equatable, Sendable {
        case none, cancel, collect(UInt64)
    }

    private var visible = false
    private var selected = false
    private var needsSnapshot = true
    private var running = false
    private var generation: UInt64 = 0

    public init() {}

    public var isActive: Bool { visible && selected }

    public mutating func update(visible: Bool? = nil, selected: Bool? = nil) -> Action {
        if let visible { self.visible = visible }
        if let selected {
            if self.selected != selected { needsSnapshot = true }
            self.selected = selected
        }
        guard self.visible && self.selected else {
            guard running else { return .none }
            generation &+= 1
            running = false
            return .cancel
        }
        return needsSnapshot && !running ? refresh() : .none
    }

    public mutating func refresh() -> Action {
        guard visible && selected else { return .none }
        generation &+= 1
        running = true
        needsSnapshot = true
        return .collect(generation)
    }

    /// Intermediate publications do not finish the generation or release its cancellation gate.
    public func accepts(_ id: UInt64) -> Bool { running && id == generation && visible && selected }

    public mutating func finish(_ id: UInt64) -> Bool {
        guard accepts(id) else { return false }
        needsSnapshot = false
        running = false
        return true
    }
}
