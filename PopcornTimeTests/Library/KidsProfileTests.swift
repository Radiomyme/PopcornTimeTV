//
//  KidsProfileTests.swift
//  PopcornTimeTests
//
//  Kids profiles and profile PINs: the ratings read from every system the sources use,
//  what a kids profile is let see (a title without a rating is not), the ratings store (the
//  sources' ratings, TMDB's answers, the waits), the Home and the grids filtered, the profiles
//  saved by 5.5.0 and earlier read as profiles for everyone, and the PIN: four digits, stored hashed only,
//  checked. No network, no keychain, no real clock.
//

import Foundation
import XCTest
@testable import PopcornKit

final class KidsProfileTests: CheckedTestCase {

    private typealias F = LibraryFixtures

    private final class Ids {
        var next = 0
        func make() -> String { next += 1; return "p\(next)" }
    }

    private func manager(_ storage: MemoryLibraryStorage, center: NotificationCenter = NotificationCenter()) -> ProfileManager {
        let clock = F.Clock("2026-11-28T12:00:00Z")
        let ids = Ids()
        return ProfileManager(storage: storage, defaultName: "Me", center: center, makeID: ids.make, now: { clock.now },
                              eraseExternal: { _ in })
    }

    /// A store that answers from a dictionary at once (no entry: unrated).
    private func store(_ ratings: [String: String] = [:], asked: Asked? = nil,
                       center: NotificationCenter = NotificationCenter()) -> ContentRatingStore {
        return ContentRatingStore(fileURL: nil, lookup: { id, done in
            asked?.ids.append(id)
            done(ratings[id].map(ContentRatingLookup.rated) ?? .unrated)
        }, center: center)
    }

    private final class Asked {
        var ids: [String] = []
    }

    private func movie(_ id: String, rated certification: String) -> Movie {
        return Movie(yts: ["imdb_code": id, "title": id, "mpa_rating": certification])!
    }

    private func wait(_ timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return condition()
    }

    // MARK: - Ratings

    func testTheRatingsOfEverySystemTheSourcesUse() {
        let ages: [(String, Int?)] = [
            ("G", 0), ("TV-Y", 0), ("TV-G", 0), ("U", 0), ("Livre", 0), ("All", 0), ("0", 0), ("FSK 0", 0), ("Tous publics", 0),
            ("TV-Y7", 7), ("TV-Y7-FV", 7), ("TE+7", 7),
            ("PG", 10), ("TV-PG", 10), ("10", 10),
            ("12", 12), ("12A", 12), ("-12", 12), ("FSK12", 12),
            ("PG-13", 13), ("TV-14", 13), ("13", 13), ("14A", 14),
            ("15", 15), ("M", 15), ("16+", 16),
            ("R", 17), ("TV-MA", 17), ("NC-17", 18), ("18", 18), ("Rated R", 17),
            ("", nil), ("Unrated", nil), ("Not Rated", nil), ("NR", nil), ("Approved", nil), ("N/A", nil), ("A", nil), ("99", nil),
        ]
        for (certification, age) in ages {
            eq(ContentRating.age(of: certification), age, "« \(certification) »")
        }
    }

    func testWhatEachMaximumRatingLetsThrough() {
        check(ContentRating.allAges.admits("G") && ContentRating.allAges.admits("TV-Y"), "all ages: G, TV-Y")
        check(!ContentRating.allAges.admits("TV-Y7") && !ContentRating.allAges.admits("PG"), "all ages: not TV-Y7 nor PG")
        check(ContentRating.pg.admits("PG") && ContentRating.pg.admits("TV-Y7") && ContentRating.pg.admits("G"), "PG: PG, TV-Y7, G")
        check(!ContentRating.pg.admits("PG-13") && !ContentRating.pg.admits("12"), "PG: not PG-13 nor 12")
        check(ContentRating.pg13.admits("PG-13") && ContentRating.pg13.admits("TV-14") && ContentRating.pg13.admits("12A"),
              "PG-13: PG-13, TV-14, 12A")
        check(!ContentRating.pg13.admits("R") && !ContentRating.pg13.admits("16") && !ContentRating.pg13.admits("TV-MA"),
              "PG-13: not R, 16, TV-MA")
        for rating in ContentRating.allCases {
            check(!rating.admits("") && !rating.admits("Unrated"), "\(rating): a title without a rating is not shown")
        }
        eq(ContentRating.default, .pg, "a new kids profile: up to PG")
    }

    // MARK: - What a kids profile sees

    func testATitleWithoutARatingIsNotShownAndIsAskedFor() {
        let asked = Asked()
        let ratings = store(["tt3": "PG"], asked: asked)
        let restriction = ContentRestriction(maxRating: .pg)
        check(restriction.admits(imdbId: "tt1", certification: "G", store: ratings), "rated by its source: G")
        check(!restriction.admits(imdbId: "tt2", certification: "R", store: ratings), "rated by its source: R")
        check(!restriction.admits(imdbId: "tt3", store: ratings), "not rated yet: not shown")
        check(wait { asked.ids == ["tt3"] }, "…and asked for (the sources' ratings are not)")
        check(wait { ratings.certification(of: "tt3") == "PG" }, "the answer is kept")
        check(restriction.admits(imdbId: "tt3", store: ratings), "then shown")
        eq(ratings.certification(of: "tt1"), "G", "a source's rating is kept for the other screens")
        check(!restriction.admits(imdbId: "tt4", certification: "Not Rated", store: ratings), "« Not Rated » is no rating")
    }

    func testAListWaitsForTheRatingsItLacksThenKeepsWhatIsRatedForTheProfile() {
        let ratings = store(["tt10": "PG", "tt11": "R", "tt12": "TV-Y"])
        let restriction = ContentRestriction(maxRating: .pg)
        let movies = [movie("tt1", rated: "G"), movie("tt2", rated: "PG-13"), movie("tt10", rated: ""),
                      movie("tt11", rated: "Unrated"), movie("tt13", rated: "")]
        var admitted: [String]?
        restriction.admit(movies, store: ratings, wait: 2) { admitted = $0.map(\.id) }
        check(wait { admitted != nil }, "the list is delivered")
        eq(admitted, ["tt1", "tt10"], "G from YTS, PG from TMDB; not PG-13, R, nor a title nobody rated")

        let shows = [Show(id: "tt12"), Show(id: "tt11"), Show(id: "tt14")]
        var admittedShows: [String]?
        restriction.admit(shows, store: ratings, wait: 2) { admittedShows = $0.map(\.id) }
        check(wait { admittedShows != nil }, "the shows are delivered")
        eq(admittedShows, ["tt12"], "the shows rated from TMDB")
    }

    func testAListIsNotHeldLongerThanItsWait() {
        // A lookup that never answers.
        let ratings = ContentRatingStore(fileURL: nil, lookup: { _, _ in })
        var admitted: [Movie]?
        let start = Date()
        ContentRestriction(maxRating: .pg).admit([movie("tt1", rated: "")], store: ratings, wait: 0.2) { admitted = $0 }
        check(wait { admitted != nil }, "delivered after the wait")
        check(Date().timeIntervalSince(start) < 1.5, "not later")
        eq(admitted?.count, 0, "a title still unrated is left out")
    }

    func testTheStoreAnnouncesTheRatingsItLearnsAndAsksAnUnratedTitleOnlyOnce() {
        let center = NotificationCenter()
        let asked = Asked()
        let ratings = store(["tt1": "PG"], asked: asked, center: center)
        var posts = 0
        let token = center.addObserver(forName: ContentRatingStore.didChangeNotification, object: nil, queue: nil) { _ in posts += 1 }
        defer { center.removeObserver(token) }
        ratings.ask(["tt1", "tt2"])
        check(wait { posts == 1 }, "one notification for the burst")
        ratings.ask(["tt1", "tt2"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        eq(asked.ids.sorted(), ["tt1", "tt2"], "a rated title and an unrated one are not asked again")
    }

    func testWithoutAKeyNothingIsKeptAndTheListIsNotHeld() {
        let ratings = ContentRatingStore(fileURL: nil, lookup: { _, done in done(.unavailable) })
        var admitted: [Movie]?
        ContentRestriction(maxRating: .pg13).admit([movie("tt1", rated: "PG"), movie("tt2", rated: "")],
                                                   store: ratings, wait: 5) { admitted = $0 }
        check(wait(1) { admitted != nil }, "delivered at once")
        eq(admitted?.map(\.id), ["tt1"], "only what the source rated")
    }

    func testTheStoreKeepsItsRatingsOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ratings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("ContentRatings.json")
        let first = ContentRatingStore(fileURL: file, lookup: { _, done in done(.rated("TV-Y7")) })
        first.ask(["tt1"])
        check(wait(5) { FileManager.default.fileExists(atPath: file.path) }, "saved")
        let second = ContentRatingStore(fileURL: file, lookup: { _, done in done(.failed) })
        eq(second.certification(of: "tt1"), "TV-Y7", "read back")
    }

    func testTMDBsAnswersAreRead() {
        let find = #"{"movie_results":[],"tv_results":[{"id":1399}]}"#.data(using: .utf8)!
        check(TMDBRatingLookup.found(in: find)! == (1399, false), "a show found")
        check(TMDBRatingLookup.found(in: #"{"movie_results":[],"tv_results":[]}"#.data(using: .utf8)!) == nil, "nothing found")
        let releases = #"{"results":[{"iso_3166_1":"FR","release_dates":[{"certification":"","type":3},{"certification":"U","type":3}]},{"iso_3166_1":"US","release_dates":[{"certification":"PG","type":3}]}]}"#
        let movieRatings = TMDBRatingLookup.releaseDates(in: releases.data(using: .utf8)!)
        eq(TMDBRatingLookup.pick(movieRatings, region: "FR"), "PG", "the US rating first")
        let shows = #"{"results":[{"iso_3166_1":"DE","rating":"12"},{"iso_3166_1":"FR","rating":"10"}]}"#
        let showRatings = TMDBRatingLookup.contentRatings(in: shows.data(using: .utf8)!)
        eq(TMDBRatingLookup.pick(showRatings, region: "FR"), "10", "else the device's country")
        eq(TMDBRatingLookup.pick(showRatings, region: "IT"), "12", "else the first one")
        eq(TMDBRatingLookup.pick([], region: "US"), nil, "none")
    }

    // MARK: - The Home and the grids

    func testTheHomeShowsAKidsProfileOnlyTheTitlesRatedForIt() {
        let lists = HomeFixture.allLists()
        let all = HomeBuilder.shelves(HomeFixture.inputs(lists))
        let ids = Set(all.flatMap(\.items).map(\.imdbId))
        check(ids.count > 10, "a full page to filter")
        let allowed = Set(ids.sorted().enumerated().filter { $0.offset % 3 == 0 }.map(\.element))
        var inputs = HomeFixture.inputs(lists)
        inputs.admits = { allowed.contains($0.imdbId) }
        let filtered = HomeBuilder.shelves(inputs)
        let shown = Set(filtered.flatMap(\.items).map(\.imdbId))
        check(!shown.isEmpty, "titles are left")
        check(shown.isSubset(of: allowed), "only the titles let through, on every shelf and the hero")
        check(filtered.allSatisfy { !$0.items.isEmpty }, "no empty shelf")
    }

    func testAKidsGridGoesPastAPageWithNothingForIt() {
        var pager = CatalogPager<String> { $0 }
        pager.isRestricted = true
        let first = pager.reset()
        pager.receive(.success(["a"]), for: first)
        let second = pager.next()!
        let outcome = pager.receive(.success([]), for: second)
        eq(outcome, .continueWith(CatalogPager<String>.Request(page: 3, generation: first.generation, isRefresh: false)),
           "an empty page is not the end: the next one is asked")
        check(pager.hasMore, "more to come")

        var plain = CatalogPager<String> { $0 }
        let request = plain.reset()
        pager = plain
        pager.receive(.success([]), for: request)
        check(!pager.hasMore, "for another profile an empty page is still the end")
    }

    // MARK: - Profiles

    func testAProfileSavedBefore560IsForEveryoneWithoutAPIN() throws {
        let old = #"[{"id":"primary","name":"Me","avatar":0,"createdAt":1764000000},{"id":"p1","name":"Alex","avatar":2,"createdAt":1764000100}]"#
        let storage = MemoryLibraryStorage([ProfileManager.profilesKey: old.data(using: .utf8)!, ProfileManager.activeKey: "p1"])
        let profiles = manager(storage)
        eq(profiles.profiles.map(\.name), ["Me", "Alex"], "both profiles read")
        eq(profiles.activeID, "p1", "the active one kept")
        for profile in profiles.profiles {
            check(!profile.isKid && !profile.hasPIN && profile.restriction == nil, "\(profile.name): for everyone, no PIN")
            eq(profile.maxRating, .default, "\(profile.name): the default rating, for the day it is a kids profile")
        }
        // A rating from a later build is read as the default.
        let later = #"[{"id":"primary","name":"Me","avatar":0,"createdAt":1764000000,"isKid":true,"maxRating":"TV-MA-9"}]"#
        let laterProfiles = manager(MemoryLibraryStorage([ProfileManager.profilesKey: later.data(using: .utf8)!]))
        eq(laterProfiles.active.maxRating, .default, "an unknown rating")
        check(laterProfiles.active.isKid, "the kids profile stays one")
    }

    func testAKidsProfileIsSavedAndMakingTheActiveOneAKidsProfileIsAnnounced() throws {
        let center = NotificationCenter()
        let storage = MemoryLibraryStorage()
        let profiles = manager(storage, center: center)
        let kid = try profiles.create(name: "Sam", avatar: 3, isKid: true, maxRating: .allAges)
        eq(kid.restriction, ContentRestriction(maxRating: .allAges), "a kids profile, all ages")
        eq(manager(storage).profile(withID: kid.id)?.restriction, ContentRestriction(maxRating: .allAges), "read back")

        var switches = 0
        let token = center.addObserver(forName: .activeProfileDidChange, object: nil, queue: nil) { _ in switches += 1 }
        defer { center.removeObserver(token) }
        try profiles.update(kid.id, maxRating: .pg13)
        eq(switches, 0, "another profile's rating changes nothing on screen")
        profiles.activate(kid.id)
        eq(switches, 1, "activated")
        try profiles.update(kid.id, maxRating: .pg)
        eq(switches, 2, "the active profile's rating: the screens follow")
        try profiles.update(kid.id, name: "Samuel")
        eq(switches, 2, "a new name only: nothing to rebuild")
        try profiles.update(kid.id, isKid: false)
        eq(switches, 3, "no longer a kids profile: the screens follow")
        eq(profiles.active.maxRating, .pg, "the rating is kept for the day it is one again")
    }

    func testThePINIsFourDigitsStoredHashedOnly() throws {
        let storage = MemoryLibraryStorage()
        let profiles = manager(storage)
        let alex = try profiles.create(name: "Alex", avatar: 1)
        check(profiles.checkPIN("0000", for: alex.id), "no PIN: any opens it")
        for bad in ["123", "12345", "12a4", "١٢٣٤", " 123", ""] {
            XCTAssertThrowsError(try profiles.setPIN(bad, for: alex.id), "« \(bad) »") { error in
                eq(error as? ProfileManager.ProfileError, .invalidPIN, "« \(bad) »: not a PIN")
            }
        }
        try profiles.setPIN("2580", for: alex.id)
        check(profiles.profile(withID: alex.id)!.hasPIN, "a PIN")
        check(profiles.checkPIN("2580", for: alex.id), "the PIN opens it")
        check(!profiles.checkPIN("2581", for: alex.id) && !profiles.checkPIN("", for: alex.id), "another does not")

        let data = storage.object(forKey: ProfileManager.profilesKey) as! Data
        let text = String(decoding: data, as: UTF8.self)
        check(!text.contains("2580"), "the PIN is nowhere in the stored list")
        let reread = manager(storage)
        check(reread.checkPIN("2580", for: alex.id) && !reread.checkPIN("0852", for: alex.id), "checked after a relaunch")

        // The same PIN on two profiles: two different hashes (salt, id).
        let sam = try profiles.create(name: "Sam", avatar: 2)
        try profiles.setPIN("2580", for: sam.id)
        check(profiles.profile(withID: sam.id)!.pinHash != profiles.profile(withID: alex.id)!.pinHash, "salted")
        check(!ProfilePIN.matches("2580", hash: profiles.profile(withID: alex.id)!.pinHash!, profileID: sam.id),
              "a hash does not open another profile")

        try profiles.setPIN(nil, for: alex.id)
        check(!profiles.profile(withID: alex.id)!.hasPIN && profiles.checkPIN("1111", for: alex.id), "removed")
        check(!profiles.checkPIN("2580", for: "gone"), "an unknown profile opens with nothing")
        XCTAssertThrowsError(try profiles.setPIN("1234", for: "gone"))
    }

    func testAPINHashIsReadOnlyInItsOwnForm() {
        check(!ProfilePIN.matches("1234", hash: "1234", profileID: "p1"), "a PIN stored in clear is not taken")
        check(!ProfilePIN.matches("1234", hash: "pbkdf2$x$y$z", profileID: "p1"), "a damaged hash opens nothing")
        let hash = ProfilePIN.hash("1234", profileID: "p1")
        check(hash.hasPrefix("pbkdf2$\(ProfilePIN.rounds)$"), "PBKDF2, its rounds")
        check(ProfilePIN.matches("1234", hash: hash, profileID: "p1"), "and read back")
        // A damaged list neither traps (PBKDF2 refuses 0 rounds) nor
        // freezes the keypad (billions of rounds).
        let parts = hash.split(separator: "$").map(String.init)
        check(!ProfilePIN.matches("1234", hash: "pbkdf2$0$\(parts[2])$\(parts[3])", profileID: "p1"), "0 rounds: no")
        check(!ProfilePIN.matches("1234", hash: "pbkdf2$4000000000$\(parts[2])$\(parts[3])", profileID: "p1"), "too many: no")
        check(!ProfilePIN.matches("1234", hash: "pbkdf2$20000$$\(parts[3])", profileID: "p1"), "no salt: no")
    }

    func testWrongPINsMakeTheKeypadWaitLongerAndLongerUntilARightOne() {
        let defaults = UserDefaults(suiteName: "KidsProfileTests.lockout")!
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout")
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let lockout = ProfilePINLockout(defaults: defaults, now: { clock })
        for _ in 0..<ProfilePINLockout.freeAttempts { lockout.recordFailure(at: "p1") }
        check(lockout.remainingWait == 0, "the first mistakes cost nothing")
        lockout.recordFailure(at: "p1")
        check(lockout.remainingWait == 30, "then 30 s")
        clock += 31
        check(lockout.remainingWait == 0, "which pass")
        lockout.recordFailure(at: "p1")
        check(lockout.remainingWait == 60, "then twice as long")
        check(ProfilePINLockout.wait(afterFailures: 40) == ProfilePINLockout.longestWait, "never over 15 min")
        // Kept across launches: a new lockout on the same defaults.
        check(ProfilePINLockout(defaults: defaults, now: { clock }).remainingWait == 60, "kept across launches")
        clock += 61
        lockout.recordSuccess(at: "p1")
        check(lockout.failures == 0 && lockout.remainingWait == 0, "a right PIN clears it")
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout")
    }

    func testARightPINAtOneKeypadDoesNotForgiveTheGuessesAtAParentsOne() {
        let defaults = UserDefaults(suiteName: "KidsProfileTests.lockout2")!
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout2")
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let lockout = ProfilePINLockout(defaults: defaults, now: { clock })
        let parent = ProfilePINLockout.parentTarget
        // A child guesses a parent's PIN four times, then opens their own profile.
        for _ in 0..<ProfilePINLockout.freeAttempts { lockout.recordFailure(at: parent) }
        lockout.recordSuccess(at: "kid")
        check(lockout.failures == ProfilePINLockout.freeAttempts, "the guesses at the parent's keypad stay")
        lockout.recordFailure(at: parent)
        check(lockout.remainingWait == 30, "so the next guess waits")
        // Mistakes at every keypad add up.
        clock += 31
        lockout.recordFailure(at: "kid")
        check(lockout.remainingWait == 60, "a mistake elsewhere counts too")
        // A parent's right PIN clears the parent's keypad.
        clock += 61
        lockout.recordSuccess(at: parent)
        check(lockout.failures == 1, "only the kid's own mistake is left")
        // A day without a mistake: forgotten.
        clock += ProfilePINLockout.forgetAfter + 1
        check(lockout.failures == 0, "forgotten after a day")
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout2")
    }

    func testAClockSetBackDoesNotKeepTheKeypadLockedForHours() {
        let defaults = UserDefaults(suiteName: "KidsProfileTests.lockout3")!
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout3")
        var clock = Date(timeIntervalSince1970: 1_000_000 + 86_400)
        let lockout = ProfilePINLockout(defaults: defaults, now: { clock })
        for _ in 0..<10 { lockout.recordFailure(at: "p1") }
        clock = Date(timeIntervalSince1970: 1_000_000)  // the clock is set back a day
        check(lockout.remainingWait == ProfilePINLockout.longestWait, "at most the longest wait")
        clock += 60
        check(lockout.remainingWait == ProfilePINLockout.longestWait - 60, "and it counts down")
        clock += ProfilePINLockout.longestWait
        check(lockout.remainingWait == 0, "then it is over")
        defaults.removePersistentDomain(forName: "KidsProfileTests.lockout3")
    }

    // MARK: - Parents

    func testAChildCannotChangeItsKidsProfileNorAddOneOnceAParentHasAPIN() throws {
        let profiles = manager(MemoryLibraryStorage())
        let parent = profiles.profiles[0]
        let kid = try profiles.create(name: "Sam", avatar: 2, isKid: true)
        let other = try profiles.create(name: "Alex", avatar: 3)

        // No parent's PIN yet: nothing to keep a child out with.
        check(profiles.parentProfiles.isEmpty, "no parent yet")
        eq(profiles.editGate(for: kid, unlockedByParent: false), .none, "a kids profile without a PIN: open")
        eq(profiles.editGate(for: nil, unlockedByParent: false), .none, "adding: open")

        try profiles.setPIN("2580", for: parent.id)
        eq(profiles.parentProfiles.map(\.id), [parent.id], "a profile for everyone with a PIN is a parent's")
        eq(profiles.editGate(for: profiles.profile(withID: kid.id), unlockedByParent: false), .parentPIN,
           "« Who's Watching? »: a kids profile asks a parent's PIN")
        eq(profiles.editGate(for: nil, unlockedByParent: false), .parentPIN, "adding a profile too")
        eq(profiles.editGate(for: other, unlockedByParent: false), .none, "a profile for everyone without a PIN: open")
        eq(profiles.editGate(for: profiles.profile(withID: parent.id), unlockedByParent: false), .ownPIN, "a parent's: its own")
        eq(profiles.editGate(for: profiles.profile(withID: kid.id), unlockedByParent: true), .none,
           "opened from a parent's profile: nothing more")
        eq(profiles.editGate(for: nil, unlockedByParent: true), .none, "adding from a parent's profile: nothing more")

        // The kids profile's own PIN is the child's: it does not open its editor.
        try profiles.setPIN("1111", for: kid.id)
        eq(profiles.editGate(for: profiles.profile(withID: kid.id), unlockedByParent: false), .parentPIN, "still a parent's")
        check(!profiles.checkParentPIN("1111"), "the child's PIN is no parent's")
        check(profiles.checkParentPIN("2580") && !profiles.checkParentPIN("0000"), "the parent's is")
        try profiles.setPIN(nil, for: parent.id)
        eq(profiles.editGate(for: profiles.profile(withID: kid.id), unlockedByParent: false), .ownPIN,
           "no parent's PIN any more: the profile's own")

        profiles.activate(parent.id)
        check(!profiles.activeOpenedByParent, "no PIN: not a parent's")
        try profiles.setPIN("2580", for: parent.id)
        check(!profiles.activeOpenedByParent, "a PIN, but the profile was not opened with it")
        profiles.activate(kid.id)
        check(profiles.checkPIN("2580", for: parent.id), "its PIN")
        profiles.activate(parent.id)
        check(profiles.activeOpenedByParent, "opened with its PIN")
        profiles.forgetUnlock()
        check(!profiles.activeOpenedByParent, "the app put away: whoever comes back is not known")
        check(profiles.checkPIN("2580", for: parent.id), "its PIN again")
        profiles.activate(parent.id)
        check(profiles.activeOpenedByParent, "the profile in use, picked again with its PIN")
        profiles.activate(kid.id)
        check(!profiles.activeOpenedByParent, "a kids profile never is")
        try profiles.setPIN("1111", for: kid.id)
        check(profiles.checkPIN("1111", for: kid.id), "the child's PIN")
        profiles.activate(kid.id)
        check(!profiles.activeOpenedByParent, "a kids profile opened with its PIN is still not a parent's")
    }

    /// The Mac: a parent's unlock is forgotten when the app comes back after a long while behind
    /// other apps, and kept after a short one; a notification of the app put away forgets it at once.
    func testAParentsUnlockIsForgottenAfterALongWhileAway() throws {
        let clock = F.Clock("2026-11-28T12:00:00Z")
        let center = NotificationCenter()
        let profiles = ProfileManager(storage: MemoryLibraryStorage(), defaultName: "Me", center: NotificationCenter(),
                                      makeID: Ids().make, now: { clock.now }, eraseExternal: { _ in })
        let away = Notification.Name("test.away"), back = Notification.Name("test.back"), hidden = Notification.Name("test.hidden")
        profiles.forgetsUnlock(afterAway: 600, away: away, back: back, center: center)
        profiles.forgetsUnlock(on: [hidden], center: center)
        let parent = profiles.profiles[0]
        _ = try profiles.create(name: "Kid", avatar: 2)
        try profiles.setPIN("2580", for: parent.id)
        check(profiles.checkPIN("2580", for: parent.id), "its PIN")
        profiles.activate(parent.id)
        check(profiles.activeOpenedByParent, "opened with its PIN")

        center.post(name: back, object: nil)
        check(profiles.activeOpenedByParent, "back without having left: kept")
        center.post(name: away, object: nil)
        clock.advance(599)
        center.post(name: back, object: nil)
        check(profiles.activeOpenedByParent, "a short trip to another app: kept")
        center.post(name: away, object: nil)
        clock.advance(600)
        center.post(name: back, object: nil)
        check(!profiles.activeOpenedByParent, "ten minutes away: whoever comes back is not known")

        check(profiles.checkPIN("2580", for: parent.id), "its PIN again")
        profiles.activate(parent.id)
        check(profiles.activeOpenedByParent, "picked again with its PIN")
        clock.advance(3600)
        center.post(name: back, object: nil)
        check(profiles.activeOpenedByParent, "the time away is counted from leaving, once")
        center.post(name: hidden, object: nil)
        check(!profiles.activeOpenedByParent, "the app hidden: forgotten at once")
    }

    func testAWrongPINOrAnotherProfilesPINOpensNothing() throws {
        let profiles = manager(MemoryLibraryStorage())
        let parent = profiles.profiles[0]
        let other = try profiles.create(name: "Alex", avatar: 3)
        try profiles.setPIN("2580", for: parent.id)
        try profiles.setPIN("1357", for: other.id)
        profiles.activate(other.id)

        check(!profiles.checkPIN("0000", for: parent.id), "a wrong PIN")
        profiles.activate(parent.id)
        check(!profiles.activeOpenedByParent, "a wrong PIN typed: not opened with its PIN")

        profiles.activate(other.id)
        check(profiles.checkPIN("1357", for: other.id), "another profile's PIN")
        profiles.activate(parent.id)
        check(!profiles.activeOpenedByParent, "the PIN typed was another profile's")
    }

    func testDeletingTheProfileInUseNeverOpensAProtectedMainProfile() throws {
        let center = NotificationCenter()
        let profiles = manager(MemoryLibraryStorage(), center: center)
        let parent = profiles.profiles[0]
        let guest = try profiles.create(name: "Guest", avatar: 3)
        let kid = try profiles.create(name: "Sam", avatar: 2, isKid: true)
        try profiles.setPIN("2580", for: parent.id)

        // A parent opened their profile, then the guest's.
        check(profiles.checkPIN("2580", for: parent.id), "the parent's PIN")
        profiles.activate(parent.id)
        profiles.activate(guest.id)
        check(!profiles.activeNeedsPick, "the guest's profile was picked")

        // The guest deletes their own profile (no PIN asked: it has none).
        eq(profiles.editGate(for: profiles.profile(withID: guest.id), unlockedByParent: false), .none, "the guest's: open")
        try profiles.delete(guest.id)
        eq(profiles.activeID, parent.id, "the main profile is the active one")
        check(profiles.activeNeedsPick, "but no one picked it: « Who's Watching? » first")
        check(!profiles.activeOpenedByParent, "not opened with its PIN")
        eq(profiles.editGate(for: profiles.profile(withID: kid.id), unlockedByParent: profiles.activeOpenedByParent),
           .parentPIN, "a kids profile still asks a parent's PIN")
        eq(profiles.editGate(for: nil, unlockedByParent: profiles.activeOpenedByParent), .parentPIN, "adding too")

        // Picking it again without its PIN does not count.
        profiles.activate(parent.id)
        check(profiles.activeNeedsPick, "picked without its PIN: still to pick")
        check(!profiles.activeOpenedByParent, "still not opened")
        // With its PIN, it is opened.
        check(profiles.checkPIN("2580", for: parent.id), "its PIN")
        profiles.activate(parent.id)
        check(!profiles.activeNeedsPick, "picked with its PIN")
        check(profiles.activeOpenedByParent, "opened by the parent")

        // Another profile picked answers too.
        let guest2 = try profiles.create(name: "Guest 2", avatar: 4)
        profiles.activate(guest2.id)
        try profiles.delete(guest2.id)
        check(profiles.activeNeedsPick, "deleted again")
        profiles.activate(kid.id)
        check(!profiles.activeNeedsPick, "the kids profile was picked")

        // A main profile without a PIN is open to anyone: nothing to pick.
        try profiles.setPIN(nil, for: parent.id)
        let guest3 = try profiles.create(name: "Guest 3", avatar: 5)
        profiles.activate(guest3.id)
        try profiles.delete(guest3.id)
        check(!profiles.activeNeedsPick, "a main profile without a PIN")
    }

    func testAParentsPINOpensAnyProtectedProfilesEditorAndGuardsANewPIN() throws {
        let profiles = manager(MemoryLibraryStorage())
        let parent = profiles.profiles[0]
        let guest = try profiles.create(name: "Guest", avatar: 3)
        let partner = try profiles.create(name: "Alex", avatar: 4)

        // The device's first PIN makes the first parent: nothing asked.
        eq(profiles.addPINGate(parentCleared: false), .none, "no parent yet: the first PIN is free")
        try profiles.setPIN("2580", for: parent.id)

        // A PIN on the guest's profile (it has none, so its editor opens
        // to anyone) now needs a parent's: else a child could lock it for
        // good and make itself a parent.
        eq(profiles.editGate(for: profiles.profile(withID: guest.id), unlockedByParent: false), .none, "the guest's: open")
        eq(profiles.addPINGate(parentCleared: false), .parentPIN, "a new PIN: a parent's first")
        eq(profiles.addPINGate(parentCleared: true), .none, "a parent's PIN typed, or a parent in use")

        // A parent's PIN opens another adult's protected editor: a
        // forgotten PIN can be changed.
        try profiles.setPIN("1357", for: partner.id)
        eq(profiles.editGate(for: profiles.profile(withID: partner.id), unlockedByParent: false), .ownPIN, "its own PIN…")
        check(profiles.checkOwnOrParentPIN("1357", for: partner.id), "its own")
        check(profiles.checkOwnOrParentPIN("2580", for: partner.id), "…or a parent's")
        check(!profiles.checkOwnOrParentPIN("0000", for: partner.id), "nothing else")
        // Each adult with a PIN is a parent: the partner's PIN opens the
        // main profile's editor too.
        check(profiles.checkOwnOrParentPIN("1357", for: parent.id), "another parent's")
        // A kids profile's PIN is no parent's.
        let kid = try profiles.create(name: "Sam", avatar: 2, isKid: true)
        try profiles.setPIN("1111", for: kid.id)
        check(!profiles.checkOwnOrParentPIN("1111", for: partner.id), "the child's PIN opens no adult's editor")
    }

    // MARK: - Links

    func testALinkOpensInAKidsProfileOnlyATitleRatedForIt() {
        let ratings = store(["tt1": "PG", "tt2": "R"])
        let restriction = ContentRestriction(maxRating: .pg)
        var answers: [String: Bool] = [:]
        for id in ["tt1", "tt2", "tt3"] {
            ContentRestriction.allowsOpening(id, restriction: restriction, store: ratings, wait: 2) { answers[id] = $0 }
        }
        check(wait { answers.count == 3 }, "every link answered")
        eq(answers, ["tt1": true, "tt2": false, "tt3": false], "PG opens; R and a title nobody rated do not")

        var forEveryone: Bool?
        ContentRestriction.allowsOpening("tt2", restriction: nil, store: ratings) { forEveryone = $0 }
        eq(forEveryone, true, "a profile for everyone: at once")
    }

    // MARK: - Lists outside the Home

    func testAKidsProfileSeesOnlyItsTitlesInTheWatchlistAndTheDownloads() {
        let ratings = store(["tt5": "TV-Y", "tt6": "TV-MA"])
        let restriction = ContentRestriction(maxRating: .pg)
        ratings.record("G", for: "tt1")
        ratings.record("R", for: "tt2")

        let watchlist = [movie("tt1", rated: ""), movie("tt2", rated: ""), movie("tt3", rated: "PG")]
        eq(ContentRestriction.visible(watchlist, restriction: restriction, store: ratings).map(\.id), ["tt1", "tt3"],
           "the watchlist: G, and PG from its source")
        eq(ContentRestriction.visible(watchlist, restriction: nil, store: ratings).count, 3, "everyone's: all of it")

        func row(_ id: String, title: String?) -> DownloadsEntry {
            var entry = DownloadsEntry(id: id, kind: .movie, title: id, artworkURL: nil, phase: .finished, progress: 1,
                                       bytesPerSecond: 0, totalBytes: nil)
            entry.titleID = title
            return entry
        }
        // An episode's row is checked on its show (tt5, tt6), a film's on itself.
        let rows = [row("tt1", title: "tt1"), row("e1", title: "tt5"), row("e2", title: "tt6"), row("x", title: nil)]
        ratings.ask(["tt5", "tt6"])
        check(wait { ratings.certification(of: "tt6") != nil }, "the shows' ratings come")
        eq(DownloadsCatalog.visible(rows, restriction: restriction, store: ratings).map(\.id), ["tt1", "e1"],
           "downloads: G, a TV-Y show's episode; not a TV-MA one's, nor a row without a title")
        eq(DownloadsCatalog.visible(rows, restriction: nil, store: ratings).count, 4, "everyone's: every row")
    }
}

private extension Show {
    init(id: String) {
        self.init(title: id, id: id)
    }
}
