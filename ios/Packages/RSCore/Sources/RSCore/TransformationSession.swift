import Foundation

/// Session memory: the current state plus an undo stack. One chat message (or one touch action)
/// is one undo step, whatever the number of commands it produced.
public final class TransformationSession: @unchecked Sendable {
    public struct HistoryEntry: Codable, Equatable, Sendable {
        public let label: String
        public let date: Date
        public let previous: AppearanceState
    }

    public private(set) var state: AppearanceState
    public private(set) var history: [HistoryEntry] = []
    public let maxHistory: Int

    public init(state: AppearanceState = .initial, maxHistory: Int = 100) {
        self.state = state
        self.maxHistory = maxHistory
    }

    /// Applies commands; returns true when the state changed.
    @discardableResult
    public func apply(_ commands: [EditCommand], label: String = "") -> Bool {
        let before = state
        var working = state
        for command in commands {
            switch command {
            case .undo:
                if let last = history.popLast() {
                    working = last.previous
                    state = working
                }
            case .reset:
                if working != .initial { push(label.isEmpty ? "Réinitialisation" : label, previous: state) }
                working = .initial
                state = working
            default:
                working = working.applying(command)
            }
        }
        if working != state {
            push(label, previous: state)
            state = working
        }
        return state != before
    }

    public func canUndo() -> Bool { !history.isEmpty }

    private func push(_ label: String, previous: AppearanceState) {
        history.append(HistoryEntry(label: label, date: Date(), previous: previous))
        if history.count > maxHistory { history.removeFirst(history.count - maxHistory) }
    }

    // MARK: persistence (kept on device only, deletable from Settings)
    public struct Snapshot: Codable {
        public let state: AppearanceState
        public let history: [HistoryEntry]
        public init(state: AppearanceState, history: [HistoryEntry]) { self.state = state; self.history = history }
    }

    public func snapshot() -> Snapshot { Snapshot(state: state, history: history) }

    public func restore(_ snapshot: Snapshot) {
        state = snapshot.state
        history = snapshot.history
    }
}
