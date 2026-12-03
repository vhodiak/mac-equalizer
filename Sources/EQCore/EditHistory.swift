import Foundation

/// Undo/redo stack of snapshots.
///
/// Rapid edits (e.g. dragging a slider) are coalesced into one undo step:
/// a new step starts only when `coalesceInterval` has passed since the last edit.
public struct EditHistory<Value: Equatable> {
    public private(set) var undoStack: [Value] = []
    public private(set) var redoStack: [Value] = []
    public var limit: Int
    public var coalesceInterval: TimeInterval
    private var lastEdit: Date?

    public init(limit: Int = 100, coalesceInterval: TimeInterval = 0.6) {
        self.limit = limit
        self.coalesceInterval = coalesceInterval
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call *before* changing the value. `previous` is the value about to be replaced.
    public mutating func willChange(from previous: Value, at time: Date = Date()) {
        defer { lastEdit = time }
        if let lastEdit, time.timeIntervalSince(lastEdit) < coalesceInterval, !undoStack.isEmpty {
            return // same gesture: keep the snapshot from its start
        }
        if undoStack.last != previous { undoStack.append(previous) }
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
    }

    /// Starts a fresh undo step for the next edit (e.g. after applying a preset).
    public mutating func breakCoalescing() { lastEdit = nil }

    /// Returns the value to restore, given the current one.
    public mutating func undo(current: Value) -> Value? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastEdit = nil
        return previous
    }

    public mutating func redo(current: Value) -> Value? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastEdit = nil
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastEdit = nil
    }
}

/// Two-slot A/B comparison: hear one setting, flip to the other.
public struct ABComparison<Value> {
    public enum Slot: String { case a = "A", b = "B" }

    public private(set) var active: Slot = .a
    /// The value parked in the slot that is not playing. `nil` until first toggle.
    public private(set) var parked: Value?

    public init() {}

    public var isActive: Bool { parked != nil }

    /// Swaps slots. On the first toggle the other slot starts as a copy of `current`.
    public mutating func toggle(current: Value) -> Value {
        let next = parked ?? current
        parked = current
        active = active == .a ? .b : .a
        return next
    }

    /// Leaves A/B mode, keeping whatever is playing now.
    public mutating func end() {
        parked = nil
        active = .a
    }
}
