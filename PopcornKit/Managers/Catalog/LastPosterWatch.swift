import Foundation

/// Which posters of a grid have a cell on screen, and when the last one asks
/// for the next page. For the grids that only hear a cell come and go (the
/// Mac's `LazyVGrid`: `onAppear` / `onDisappear`). A plain value, unit-tested
/// (`LastPosterWatchTests`); the grid asks its `CatalogPager` when told to.
///
/// The rules it holds:
/// - the last poster's cell coming on screen asks for the next page — and,
///   for a list whose pages are added at its end, so does the cell of a
///   `mark` some posters before it (the Apple TV asks 21 posters ahead): the
///   next posters are there before the end is reached;
/// - an answer that leaves the last poster where it was, on screen, brings
///   no such appearance (the network's first page over the saved one with
///   the same titles, an "A - Z" page sorted in above the last title): the
///   next page is asked at once, `followUpLimit` times in a row at most. An
///   "A - Z" page nearly always lands above the last title: with no limit
///   the pages followed one another to the end of the catalogue while that
///   poster stayed on screen (18 pages in 7 seconds, and going on). The
///   count starts again when a last poster's (or a mark's) cell appears:
///   the user came back to the end, or the list grew a new end on screen. A
///   sorted list ("A - Z") has no mark: its pages land anywhere in it, and a
///   title landing on the mark under the eyes would ask page after page;
/// - a new scroll view (another list, a refreshed one back at its top) has
///   no cell yet, and what the cells of the one it replaces still report is
///   ignored. (They were taken for the new one's: a refresh asked with the
///   end of the first page on screen asked for the second page while the
///   grid was back at its top.)
public struct LastPosterWatch {

    /// Pages in a row that may be asked for with no cell appearing.
    public let followUpLimit: Int

    /// The scroll view the cells are counted for.
    private var list = 0
    private var shown = Set<String>()
    private var followUps = 0

    public init(followUpLimit: Int = 3) {
        self.followUpLimit = max(0, followUpLimit)
    }

    /// A new scroll view, `list`: none of its cells exists yet.
    public mutating func start(list: Int) {
        self.list = list
        shown = []
        followUps = 0
    }

    /// A cell of the scroll view `list` appeared; `last`: the list's last
    /// poster; `mark`: the poster whose cell asks ahead of the end (nil:
    /// the last one only). True: it is one of them, the next page is wanted.
    public mutating func appeared(_ id: String, in list: Int, last: String?, mark: String? = nil) -> Bool {
        guard list == self.list else { return false }
        shown.insert(id)
        guard id == last || (mark != nil && id == mark) else { return false }
        followUps = 0
        return true
    }

    /// The poster `ahead` places before the end of `ids` (the first one of
    /// a shorter list): the mark of a list whose pages are added at its end.
    public static func mark<IDs: RandomAccessCollection>(in ids: IDs, ahead: Int) -> IDs.Element?
        where IDs.Element == String {
        guard !ids.isEmpty else { return nil }
        return ids[ids.index(ids.endIndex, offsetBy: -min(max(ahead, 1), ids.count))]
    }

    /// A cell of the scroll view `list` went away.
    public mutating func disappeared(_ id: String, in list: Int) {
        guard list == self.list else { return }
        shown.remove(id)
    }

    /// An answer was applied; `last`: the list's last poster now, `mark`
    /// its mark. True: one of their cells is already there and will not
    /// appear again, the next page is wanted now.
    public mutating func answered(last: String?, mark: String? = nil) -> Bool {
        guard followUps < followUpLimit else { return false }
        guard let last, shown.contains(last) || mark.map(shown.contains) == true else { return false }
        followUps += 1
        return true
    }
}
