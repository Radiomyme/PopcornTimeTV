//
//  SkipMarkerWatchTests.swift
//  PopcornTimeTests
//
//  « Skip Intro »: the app's watch of a file (SkipMarkerWatch) over a Matroska file with
//  chapters. No button during a resume's or a jump's wait (`hold`), none while the « next
//  episode » card is up (they share a place), a part put away stays away while it plays, and
//  a player screen that goes stops its own file's watch only; an MP4 not downloaded yet is
//  asked again.
//

import XCTest
import Foundation
@testable import PopcornKit

@MainActor
final class SkipMarkerWatchTests: XCTestCase {

    private var files: [URL] = []

    override func tearDown() async throws {
        SkipMarkerWatch.current?.stop()
        SkipMarkerWatch.isUpNextCardUp = { UpNextSession.current?.card != nil }
        SkipMarkerWatch.useCredits = { UpNextSession.current?.useCredits(at: $0) }
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        try await super.tearDown()
    }

    /// A 44 min episode: recap 0:00–0:45, intro 0:45–2:15, credits from 43:00 to the end.
    private func episodeFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("skip-\(UUID().uuidString).mkv")
        try Data(MatroskaChaptersTests.file(between: MatroskaChaptersTests.episode)).write(to: url)
        files.append(url)
        return url
    }

    /// The watch of `url`, once its chapters are read.
    private func loadedWatch(_ url: URL) async throws -> SkipMarkerWatch {
        let watch = SkipMarkerWatch.watch(for: url, media: nil)
        let deadline = Date().addingTimeInterval(10)
        while watch.markers.isEmpty, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(watch.markers.markers.map(\.kind), [.recap, .intro, .credits])
        return watch
    }

    func testNoButtonWhileAResumeOrAJumpIsWaitedFor() async throws {
        let watch = try await loadedWatch(try episodeFile())
        watch.tick(position: 60, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .intro)
        // A jump on its way: the button goes, and comes back with the next tick that plays.
        watch.hold()
        XCTAssertNil(watch.active)
        watch.tick(position: 61, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .intro)
        // A skip pressed while held does nothing.
        var seeks: [TimeInterval] = []
        watch.attach { seeks.append($0) }
        watch.hold()
        watch.skip()
        XCTAssertEqual(seeks, [])
        watch.tick(position: 62, duration: 2640)
        watch.skip()
        XCTAssertEqual(seeks, [135])
    }

    func testNoButtonWithTheNextEpisodeCard() async throws {
        let watch = try await loadedWatch(try episodeFile())
        var cardUp = true
        SkipMarkerWatch.isUpNextCardUp = { cardUp }
        watch.tick(position: 10, duration: 2640)
        XCTAssertNil(watch.active)
        cardUp = false
        watch.tick(position: 11, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .recap)
        cardUp = true
        watch.tick(position: 12, duration: 2640)
        XCTAssertNil(watch.active)
    }

    func testAPartPutAwayStaysAwayWhileItPlays() async throws {
        let watch = try await loadedWatch(try episodeFile())
        watch.tick(position: 50, duration: 2640)
        watch.dismissOffer()
        XCTAssertNil(watch.active)
        watch.tick(position: 90, duration: 2640)
        XCTAssertNil(watch.active)
        // The recap (another part), then the intro again: offered.
        watch.tick(position: 20, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .recap)
        watch.tick(position: 50, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .intro)
        // The credits that end the episode: the card's place, no button.
        watch.tick(position: 2600, duration: 2640)
        XCTAssertNil(watch.active)
    }

    func testCreditsTakenBackOnceTheLengthIsKnown() async throws {
        // A Matroska file without Info Duration: « Credits » 41:40–43:20 seem to end it…
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("skip-\(UUID().uuidString).mkv")
        let chapters = MatroskaChaptersTests.chapters([MatroskaChaptersTests.edition([
            MatroskaChaptersTests.atom(60, 150, titles: ["Intro"]),
            MatroskaChaptersTests.atom(150, titles: ["Act 1"]),
            MatroskaChaptersTests.atom(2500, 2600, titles: ["Credits"]),
        ], isDefault: true)])
        try Data(MatroskaChaptersTests.file(between: chapters, duration: nil)).write(to: url)
        files.append(url)
        var forwarded: [TimeInterval?] = []
        SkipMarkerWatch.useCredits = { forwarded.append($0) }
        let watch = SkipMarkerWatch.watch(for: url, media: nil)
        let deadline = Date().addingTimeInterval(10)
        while watch.markers.isEmpty, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(watch.markers.markers.map(\.kind), [.intro, .credits])
        watch.tick(position: 10, duration: nil)
        XCTAssertEqual(forwarded.last, 2500)
        // … until the player knows the length: 40 s of story follow them, the card is not there.
        watch.tick(position: 11, duration: 2640)
        XCTAssertEqual(forwarded.last, .some(nil))
        XCTAssertNil(watch.markers.creditsStart)
        watch.tick(position: 2550, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .credits, "a button now, as for credits followed by a scene")
    }

    func testAnMP4WhoseMovieBoxIsNotDownloadedIsAskedAgain() async throws {
        // A preallocated torrent file: zeros until its pieces come.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("skip-\(UUID().uuidString).mp4")
        try Data(count: 256 * 1024).write(to: url)
        files.append(url)
        XCTAssertTrue(SkipMarkerWatch.isMP4(url))
        let read = await SkipMarkerWatch.assetChapters(url)
        XCTAssertEqual(read, .notYet)
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("skip-missing-\(UUID().uuidString).m4v")
        let none = await SkipMarkerWatch.assetChapters(missing)
        XCTAssertEqual(none, .notYet)
    }

    func testAScreenStopsOnlyTheWatchOfItsOwnFile() async throws {
        let first = try episodeFile()
        let next = try episodeFile()
        let previous = SkipMarkerWatch.watch(for: first, media: nil)
        let watch = try await loadedWatch(next)
        XCTAssertTrue(SkipMarkerWatch.current === watch)
        // The previous episode's screen goes after the next one's came.
        SkipMarkerWatch.stop(file: first)
        XCTAssertTrue(SkipMarkerWatch.current === watch)
        watch.tick(position: 60, duration: 2640)
        XCTAssertEqual(watch.active?.kind, .intro)
        XCTAssertNil(previous.active)
        SkipMarkerWatch.stop(file: next)
        XCTAssertNil(SkipMarkerWatch.current)
        XCTAssertNil(watch.active)
    }
}
