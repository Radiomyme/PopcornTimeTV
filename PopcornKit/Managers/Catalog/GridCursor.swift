import Foundation

/// The poster the arrow keys are on in a page of poster grids (the Mac's
/// Movies, Shows, Search, Watchlist…): one or more grids one under the
/// other (Search's movies, then its shows), each with its own columns.
/// A plain value with no UI, so its rules are unit-tested
/// (`GridCursorTests`); the page draws the poster it is on and scrolls to it.
///
/// The rules:
/// - the first arrow puts the keyboard on the poster under the pointer, else
///   on the first poster on screen (the page keeps its place), else on the
///   first poster of the page;
/// - ← → go through the posters in reading order, from one grid to the next;
/// - ↑ ↓ go to the poster above or below, in the same column; under a short
///   last row ↓ goes to its last poster; past a grid's edge, to the next
///   grid's first row (↓) or the previous grid's last row (↑), in the same
///   column or the nearest;
/// - at the page's edges the keyboard stays where it is;
/// - when the lists change, it stays on its poster while that one is there.
public struct GridCursor: Equatable {

    /// A grid of the page: its posters' ids in order, and its columns.
    public struct Section: Equatable {
        public var ids: [String]
        public var columns: Int

        public init(ids: [String], columns: Int) {
            self.ids = ids
            self.columns = max(1, columns)
        }
    }

    public enum Direction: Equatable {
        case left, right, up, down
    }

    public enum Step: Equatable {
        /// No poster on the page: the key is not the page's.
        case ignored
        /// At an edge: the keyboard stays on its poster.
        case stayed
        /// The keyboard is on this poster now.
        case moved(String)
    }

    /// The poster the keyboard is on; nil: none yet, or let go (Escape).
    public private(set) var current: String?

    public init(current: String? = nil) {
        self.current = current
    }

    /// An arrow key. `pointer`: the poster under the pointer, where the
    /// keyboard starts from when it is on none; `visible`: the posters on
    /// screen, the first of which it starts from otherwise.
    public mutating func press(_ direction: Direction, in sections: [Section], pointer: String? = nil,
                               visible: Set<String> = []) -> Step {
        let grids = sections.filter { !$0.ids.isEmpty }
        guard !grids.isEmpty else { return .ignored }
        guard let current, let position = GridCursor.position(of: current, in: grids) else {
            let start = pointer.flatMap { GridCursor.position(of: $0, in: grids) }.map { grids[$0.grid].ids[$0.index] }
                ?? (visible.isEmpty ? nil : grids.lazy.flatMap(\.ids).first { visible.contains($0) })
                ?? grids[0].ids[0]
            self.current = start
            return .moved(start)
        }
        guard let target = GridCursor.target(from: position, direction, in: grids) else { return .stayed }
        self.current = target
        return .moved(target)
    }

    /// Escape: the keyboard leaves its poster. False when it was on none.
    public mutating func clear() -> Bool {
        guard current != nil else { return false }
        current = nil
        return true
    }

    /// The lists changed (a new sort, a refresh): the keyboard stays on its
    /// poster while it is still on the page, else it is on none.
    public mutating func reconcile(_ sections: [Section]) {
        guard let current, GridCursor.position(of: current, in: sections) == nil else { return }
        self.current = nil
    }

    /// Puts the keyboard on a poster (nil: on none).
    public mutating func move(to id: String?) {
        current = id
    }

    // MARK: Rules

    private static func position(of id: String, in grids: [Section]) -> (grid: Int, index: Int)? {
        for (grid, section) in grids.enumerated() {
            if let index = section.ids.firstIndex(of: id) { return (grid, index) }
        }
        return nil
    }

    private static func target(from position: (grid: Int, index: Int), _ direction: Direction, in grids: [Section]) -> String? {
        let section = grids[position.grid]
        let index = position.index
        let columns = section.columns
        let column = index % columns
        switch direction {
        case .left:
            if index > 0 { return section.ids[index - 1] }
            return position.grid > 0 ? grids[position.grid - 1].ids.last : nil
        case .right:
            if index + 1 < section.ids.count { return section.ids[index + 1] }
            return position.grid + 1 < grids.count ? grids[position.grid + 1].ids.first : nil
        case .up:
            if index - columns >= 0 { return section.ids[index - columns] }
            guard position.grid > 0 else { return nil }
            let above = grids[position.grid - 1]
            let lastRowStart = (above.ids.count - 1) / above.columns * above.columns
            return above.ids[min(lastRowStart + min(column, above.columns - 1), above.ids.count - 1)]
        case .down:
            if index + columns < section.ids.count { return section.ids[index + columns] }
            let lastRow = (section.ids.count - 1) / columns
            // A short last row under this one: its last poster.
            if index / columns < lastRow { return section.ids[section.ids.count - 1] }
            guard position.grid + 1 < grids.count else { return nil }
            let below = grids[position.grid + 1]
            return below.ids[min(min(column, below.columns - 1), below.ids.count - 1)]
        }
    }
}
