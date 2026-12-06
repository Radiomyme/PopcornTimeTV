//
//  LastPosterWatchTests.swift
//  PopcornTimeTests
//
//  When the Mac grids ask for the next page (LastPosterWatch): the last poster's cell
//  appearing, an answer that leaves it on screen (a bounded number of times in a row), and
//  the cells of a scroll view that was replaced. With a CatalogPager, as the grid runs them:
//  an "A - Z" list whose last title never moves, and a refresh asked from the end of page 1.
//  The mark some posters before the end, which asks ahead in a list whose pages are added at
//  its end.
//

import XCTest
import Foundation
@testable import PopcornKit

final class LastPosterWatchTests: CheckedTestCase {

    func testTheLastPostersCellAsksForTheNextPage() {
        var watch = LastPosterWatch()
        watch.start(list: 1)
        check(!watch.appeared("a", in: 1, last: "c"), "a poster that is not the last asks for nothing")
        check(watch.appeared("c", in: 1, last: "c"), "the last one does")
        check(watch.appeared("c", in: 1, last: "c"), "and again when it comes back on screen")
        check(!watch.appeared("c", in: 1, last: nil), "nothing to ask for an empty list")
    }

    func testAnAnswerThatLeavesTheLastPosterOnScreenAsksForTheNextPage() {
        var watch = LastPosterWatch()
        watch.start(list: 1)
        check(!watch.answered(last: "c"), "the last poster has no cell: its appearance will ask")
        _ = watch.appeared("c", in: 1, last: "c")
        check(watch.answered(last: "c"), "its cell is there: nothing will appear, the page is asked now")
        watch.disappeared("c", in: 1)
        check(!watch.answered(last: "c"), "scrolled away: nothing asked")
        check(!watch.answered(last: nil), "an empty list asks for nothing")
    }

    func testFollowUpsAreBoundedUntilALastPosterAppears() {
        var watch = LastPosterWatch(followUpLimit: 3)
        watch.start(list: 1)
        _ = watch.appeared("z", in: 1, last: "z")
        eq((0..<10).filter { _ in watch.answered(last: "z") }.count, 3, "three pages in a row with no cell appearing, no more")
        // The list grows a new end on screen: its cell appears, the count starts again.
        check(watch.appeared("zz", in: 1, last: "zz"), "a new last poster on screen asks")
        eq((0..<10).filter { _ in watch.answered(last: "zz") }.count, 3, "and three more may follow")
        // A poster that is not the last one does not start the count again.
        _ = watch.appeared("m", in: 1, last: "zz")
        check(!watch.answered(last: "zz"), "another poster appearing changes nothing")

        var none = LastPosterWatch(followUpLimit: 0)
        none.start(list: 1)
        _ = none.appeared("z", in: 1, last: "z")
        check(!none.answered(last: "z"), "no follow-up at all with a limit of 0")
        eq(LastPosterWatch(followUpLimit: -2).followUpLimit, 0, "a negative limit is 0")
    }

    func testANewScrollViewHasNoCellAndIgnoresTheOldOnes() {
        var watch = LastPosterWatch()
        watch.start(list: 1)
        _ = watch.appeared("c", in: 1, last: "c")
        watch.start(list: 2)
        check(!watch.answered(last: "c"), "the new scroll view has no cell yet")
        check(!watch.appeared("c", in: 1, last: "c"), "a cell of the old one asks for nothing")
        check(!watch.answered(last: "c"), "and is not counted")
        // The new one's cell, then the old one's leaving late.
        check(watch.appeared("c", in: 2, last: "c"), "the new scroll view's last poster asks")
        watch.disappeared("c", in: 1)
        check(watch.answered(last: "c"), "the old cell going away does not hide the new one")
        watch.disappeared("c", in: 2)
        check(!watch.answered(last: "c"), "its own does")
    }

    /// "A - Z" with the last title on screen and every page sorted in above
    /// it, as the Mac grid runs it: the pages stop after the limit instead
    /// of following one another to the end of the catalogue.
    func testAnAlphabeticalListDoesNotLoadItselfToTheEnd() {
        var pager = CatalogPager<String>(id: { $0 })
        var watch = LastPosterWatch(followUpLimit: pager.toleratedBarrenPages)
        let sort: ([String]) -> [String] = { $0.sorted() }
        watch.start(list: 1)
        var asked = [Int]()

        /// The source's answer to `request`, then what the grid does with it.
        func answer(_ request: CatalogPager<String>.Request) {
            asked.append(request.page)
            let page = request.page == 1 ? ["m", "z"] : ["a\(request.page)", "b\(request.page)"]
            guard pager.receive(.success(page), for: request, arrange: sort) == .applied else { return }
            if watch.answered(last: pager.items.last), let next = pager.next() { answer(next) }
        }

        answer(pager.reset())
        eq(asked, [1], "the first page; no cell yet")
        // The user scrolls to the end: the last poster's cell appears.
        check(watch.appeared("z", in: 1, last: pager.items.last), "the end of the list on screen")
        answer(pager.next()!)
        eq(asked, [1, 2, 3, 4, 5], "the page the cell asked for, then three while it stays on screen")
        eq(pager.items.last, "z", "the last title never moved")
        check(pager.hasMore && !pager.isLoading, "the list is not at its end, and nothing is on its way")

        // Scrolled up and back down: the cell appears again.
        watch.disappeared("z", in: 1)
        check(watch.appeared("z", in: 1, last: pager.items.last), "back at the end")
        answer(pager.next()!)
        eq(asked, [1, 2, 3, 4, 5, 6, 7, 8, 9], "four more pages")
    }

    /// A refresh asked with the last poster of page 1 on screen, as the Mac
    /// grid runs it: the list comes back at its top in a new scroll view,
    /// and page 2 waits for that one's last cell.
    func testARefreshedListBackAtItsTopDoesNotAskForTheSecondPage() {
        var pager = CatalogPager<String>(id: { $0 })
        var watch = LastPosterWatch()
        watch.start(list: 1)
        _ = pager.receive(.success(["a", "b"]), for: pager.reset())
        check(watch.appeared("b", in: 1, last: pager.items.last), "the end of page 1 on screen")
        _ = pager.receive(.success(["c", "d"]), for: pager.next()!)
        check(!watch.answered(last: pager.items.last), "page 2's last poster is below the screen")

        let refresh = pager.refresh()
        eq(pager.receive(.success(["a", "b"]), for: refresh), .applied, "the refreshed first page lands")
        watch.start(list: 2)
        check(!watch.answered(last: pager.items.last), "page 2 is not asked: the old scroll view's cells do not count")
        // Its cells leave after the new one's came.
        check(!watch.appeared("a", in: 2, last: pager.items.last), "the top of the new list")
        watch.disappeared("b", in: 1)
        check(!watch.answered(last: pager.items.last), "still nothing asked")
        check(watch.appeared("b", in: 2, last: pager.items.last), "until the end of page 1 is on screen again")
    }

    // MARK: Ahead of the end

    func testTheMarkIsAheadOfTheEnd() {
        let ids = (0..<50).map { "t\($0)" }
        eq(LastPosterWatch.mark(in: ids, ahead: 21), "t29", "21 posters before the end")
        eq(LastPosterWatch.mark(in: ids[0..<10], ahead: 21), "t0", "a shorter list: its first poster")
        eq(LastPosterWatch.mark(in: ids, ahead: 0), "t49", "nothing ahead: the last poster")
        eq(LastPosterWatch.mark(in: [String](), ahead: 21), nil, "an empty list has none")
    }

    func testTheMarksCellAsksForTheNextPage() {
        var watch = LastPosterWatch(followUpLimit: 3)
        watch.start(list: 1)
        check(!watch.appeared("a", in: 1, last: "z", mark: "m"), "a poster before the mark asks for nothing")
        check(watch.appeared("m", in: 1, last: "z", mark: "m"), "the mark asks")
        check(watch.appeared("z", in: 1, last: "z", mark: "m"), "the last one still does")
        check(!watch.appeared("q", in: 1, last: "z", mark: nil), "without a mark only the last asks")
        check(watch.answered(last: "zz", mark: "m"), "a page that left the mark on screen is followed at once")
        eq((0..<10).filter { _ in watch.answered(last: "zz", mark: "m") }.count, 2, "within the same limit")
        check(watch.appeared("m2", in: 1, last: "z2", mark: "m2"), "a new mark appearing")
        check(watch.answered(last: "z2", mark: "m2"), "starts the count again")
    }

    /// Pages of 50 added at the end, a window that shows 30 posters, the
    /// mark 21 before the end: the second page is asked while the first
    /// one's end is still off screen, then nothing more until the user
    /// scrolls on.
    func testAListAddedAtItsEndIsAskedAheadOnce() {
        var pager = CatalogPager<String>(id: { $0 })
        var watch = LastPosterWatch(followUpLimit: pager.toleratedBarrenPages)
        watch.start(list: 1)
        var asked = [Int]()
        func answer(_ request: CatalogPager<String>.Request) {
            asked.append(request.page)
            let page = (0..<50).map { "p\(request.page)-\($0)" }
            guard pager.receive(.success(page), for: request) == .applied else { return }
            let mark = LastPosterWatch.mark(in: pager.items, ahead: 21)
            if watch.answered(last: pager.items.last, mark: mark), let next = pager.next() { answer(next) }
        }
        answer(pager.reset())
        // The first 30 cells come on screen: p1-29 is the mark.
        for id in pager.items.prefix(30) {
            let mark = LastPosterWatch.mark(in: pager.items, ahead: 21)
            if watch.appeared(id, in: 1, last: pager.items.last, mark: mark), let next = pager.next() { answer(next) }
        }
        eq(asked, [1, 2], "page 2 asked by the mark, before the end of page 1 shows")
        eq(LastPosterWatch.mark(in: pager.items, ahead: 21), "p2-29", "the next mark is off screen")
    }
}

/// The keyboard in the Mac's poster grids (PopcornKit, GridCursor): reading order for ← →,
/// columns for ↑ ↓, short last rows, from one grid of the page to the next, the edges.
final class GridCursorTests: CheckedTestCase {

    private typealias S = GridCursor.Section

    /// "a0"…"a6" in rows of 3 (a short last row), then "b0"…"b3" in rows of 4.
    private let page = [S(ids: (0..<7).map { "a\($0)" }, columns: 3), S(ids: (0..<4).map { "b\($0)" }, columns: 4)]

    private func walk(_ keys: [GridCursor.Direction], from start: String?, pointer: String? = nil) -> [GridCursor.Step] {
        var cursor = GridCursor(current: start)
        return keys.map { cursor.press($0, in: page, pointer: pointer) }
    }

    func testTheFirstArrowStartsOnThePointersPosterElseTheFirst() {
        eq(walk([.down], from: nil), [.moved("a0")], "the page's first poster")
        eq(walk([.left], from: nil, pointer: "a4"), [.moved("a4")], "the one under the pointer")
        eq(walk([.right], from: "gone", pointer: "zz"), [.moved("a0")], "a poster no longer there, a pointer off the posters")
        var scrolled = GridCursor()
        eq(scrolled.press(.down, in: page, visible: ["b3", "a5", "b0", "zz"]), .moved("a5"),
           "no pointer: the first poster on screen, in page order (the page keeps its place)")
        var pointed = GridCursor()
        eq(pointed.press(.down, in: page, pointer: "b1", visible: ["a5"]), .moved("b1"), "the pointer's poster first")
        var empty = GridCursor()
        eq(empty.press(.down, in: [S(ids: [], columns: 3)]), .ignored, "no poster: not the page's key")
    }

    func testLeftAndRightGoInReadingOrderAcrossGrids() {
        eq(walk([.right, .right, .right], from: "a1"), [.moved("a2"), .moved("a3"), .moved("a4")], "to the next row")
        eq(walk([.right], from: "a6"), [.moved("b0")], "into the next grid")
        eq(walk([.left], from: "b0"), [.moved("a6")], "back into the previous one")
        eq(walk([.left], from: "a0"), [.stayed], "the page's first poster")
        eq(walk([.right], from: "b3"), [.stayed], "its last")
    }

    func testUpAndDownKeepTheColumn() {
        eq(walk([.down, .down, .down], from: "a1"), [.moved("a4"), .moved("a6"), .moved("b0")],
           "below, then the short last row's poster, then the next grid's first row")
        eq(walk([.down], from: "a5"), [.moved("a6")], "a short last row below: its last poster")
        eq(walk([.down], from: "a3"), [.moved("a6")], "below")
        let full = [S(ids: ["f0", "f1", "f2", "f3"], columns: 2), S(ids: ["g0", "g1", "g2"], columns: 3)]
        var next = GridCursor(current: "f3")
        eq(next.press(.down, in: full), .moved("g1"), "the last row: into the next grid, same column")
        eq(walk([.up], from: "b2"), [.moved("a6")], "up into a short last row: its nearest poster")
        eq(walk([.up], from: "b0"), [.moved("a6")], "column 0 of the last row")
        eq(walk([.up], from: "a2"), [.stayed], "the top row")
        eq(walk([.down], from: "b1"), [.stayed], "the bottom row")
        let rows = [S(ids: ["x0", "x1", "x2", "x3"], columns: 3)]
        var cursor = GridCursor(current: "x2")
        eq(cursor.press(.down, in: rows), .moved("x3"), "under a short last row: its last poster")
        eq(cursor.current, "x3", "kept")
        let wide = [S(ids: ["w0", "w1"], columns: 2), S(ids: ["n0", "n1", "n2", "n3", "n4"], columns: 5)]
        cursor = GridCursor(current: "n4")
        eq(cursor.press(.up, in: wide), .moved("w1"), "from a wider grid: the nearest column")
    }

    func testEscapeAndChangedLists() {
        var cursor = GridCursor(current: "a2")
        check(cursor.clear(), "Escape lets go")
        check(!cursor.clear(), "on none: not the page's key")
        cursor.move(to: "a3")
        cursor.reconcile(page)
        eq(cursor.current, "a3", "still on the page: kept")
        cursor.reconcile([S(ids: ["c0"], columns: 3)])
        eq(cursor.current, nil, "gone: on none")
    }
}
