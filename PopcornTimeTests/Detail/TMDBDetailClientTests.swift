//
//  TMDBDetailClientTests.swift
//  PopcornTimeTests
//
//  What TMDB gives a title's page and a person's page (TMDBDetailClient), on hand-made answers in
//  TMDB's shape (Fixtures/TMDBDetail, tools/tmdb-fixtures.py): the IMDb → TMDB id by /find (asked
//  once), the recommendations (the similar titles when there are none) with their IMDb ids, the
//  cast and crew of a movie and of a show, a person's filmography in TMDB's vote order without
//  talk shows, « Himself » and undated projects, when TMDB is worth asking, and DetailExtras
//  taking TMDB's answer. Nothing reaches TMDB.
//

import Foundation
import XCTest
@testable import PopcornKit

final class TMDBDetailClientTests: CheckedTestCase {

    private let folder = Fixtures.url("TMDBDetail")
    private var requests = TMDBGathered<[String]>([])

    /// A client answering from the fixtures (or from `pages`, by path without its query); every
    /// path asked is kept in `requests`. With `delay`, each answer comes that late, from another
    /// queue, as TMDB's do.
    private func makeClient(answers: Bool = true, pages: [String: [String: Any]] = [:], delay: TimeInterval? = nil) -> TMDBDetailClient {
        let streaming = TMDBStreamingClient(ids: TMDBIdCache(file: nil))
        streaming.apiKey = { nil }
        let folder = self.folder, requests = self.requests
        let pages = pages.compactMapValues { try? JSONSerialization.data(withJSONObject: $0) }
        streaming.recorded = { path, completion in
            requests.update { $0.append(path) }
            let page = path.split(separator: "?").first.map(String.init) ?? path
            let answer = answers ? pages[page] ?? TMDBDetailClientTests.answer(to: path, in: folder) : nil
            guard let delay else { return completion(answer) }
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { completion(answer) }
        }
        return TMDBDetailClient(client: streaming)
    }

    /// The fixture of a path (`TMDBRecorded.detailAnswer`, as the app's DEBUG fixture runs read
    /// it): "/movie/9100002/credits?language=en-US" → movie_9100002_credits.json; nil when there
    /// is no file (TMDB "fails").
    private static func answer(to path: String, in folder: URL) -> Data? {
        return TMDBRecorded.detailAnswer(to: path, in: folder)
    }

    /// The IMDb ids of the Home fixtures' top movies / shows, in their order (the fixtures'
    /// TMDB ids are 9100000 + n / 9200000 + n).
    private func topIds(_ file: String) -> [String] {
        let data = Fixtures.data("Home/\(file)")
        let metas = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["metas"] as? [[String: Any]] ?? []
        return metas.compactMap { $0["id"] as? String }
    }
    private var movieIds: [String] { topIds("cm_movie_top.json") }
    private var showIds: [String] { topIds("cm_series_top.json") }

    /// Waits for a completion on the main queue.
    private func wait<T>(_ start: (@escaping (T) -> Void) -> Void) -> T? {
        var value: T?
        var called = false
        start { value = $0; called = true }
        check(homeWait(10) { called }, "TMDBDetailClient called back")
        return value
    }

    private var asked: [String] { requests.value }

    // MARK: Related titles

    func testRecommendationsWithTheirImdbIdsWithoutTheTitleItself() {
        let client = makeClient()
        let related = wait { client.related(imdbId: movieIds[2], kind: .movie, completion: $0) } ?? nil
        eq(related?.map(\.id) ?? [], Array(movieIds[4...8]), "TMDB's recommendations in its order, the title left out")
        check(related?.allSatisfy { $0 is Movie } == true, "a movie's recommendations are movies")
        check(related?.first?.title.isEmpty == false, "with their titles")
        check(asked.contains { $0.hasPrefix("/find/\(movieIds[2])?external_source=imdb_id") }, "the TMDB id from /find")
        check(asked.contains("/movie/9100004/external_ids"), "their IMDb ids asked", "\(asked)")
        check(!asked.contains { $0.contains("/similar") }, "no similar titles asked when there are recommendations")
    }

    func testTheSimilarTitlesWhenTMDBRecommendsNothing() {
        let client = makeClient()
        let related = wait { client.related(imdbId: movieIds[3], kind: .movie, completion: $0) } ?? nil
        eq(related?.map(\.id) ?? [], Array(movieIds[10...12]), "the similar titles")
        check(asked.contains { $0.hasPrefix("/movie/9100003/similar") }, "asked after an empty list of recommendations")
    }

    /// Recommendations none of which a page can show (adult titles, titles without an IMDb id,
    /// the title itself): the similar titles, not the keyless sources.
    func testTheSimilarTitlesWhenNoRecommendationCanBeShown() {
        let adult: [String: Any] = ["id": 9100004, "adult": true, "media_type": "movie", "title": "Adult", "release_date": "2020-01-01"]
        let noImdb: [String: Any] = ["id": 9199999, "adult": false, "media_type": "movie", "title": "No IMDb", "release_date": "2020-01-01"]
        let itself: [String: Any] = ["id": 9100003, "adult": false, "media_type": "movie", "title": "Itself", "release_date": "2020-01-01"]
        for (name, results) in [("adult", [adult]), ("no IMDb id", [noImdb]), ("adult, no IMDb id, itself", [adult, noImdb, itself])] {
            requests = TMDBGathered<[String]>([])
            let client = makeClient(pages: ["/movie/9100003/recommendations": ["page": 1, "results": results]])
            let related = wait { client.related(imdbId: movieIds[3], kind: .movie, completion: $0) } ?? nil
            eq(related?.map(\.id) ?? [], Array(movieIds[10...12]), "\(name): the similar titles")
            check(asked.contains { $0.hasPrefix("/movie/9100003/similar") }, "\(name): similar titles asked")
        }
        // Recommendations that can be shown: the similar titles are not asked.
        requests = TMDBGathered<[String]>([])
        let client = makeClient(pages: ["/movie/9100003/recommendations": ["page": 1, "results": [adult, ["id": 9100005, "media_type": "movie",
                                                                                                         "title": "Kept", "release_date": "2020-01-01"]]]])
        let related = wait { client.related(imdbId: movieIds[3], kind: .movie, completion: $0) } ?? nil
        eq(related?.map(\.id) ?? [], [movieIds[5]], "the one that can be shown")
        check(!asked.contains { $0.contains("/similar") }, "no similar titles asked")
    }

    func testAShowsRecommendationsAreShows() {
        let client = makeClient()
        let related = wait { client.related(imdbId: showIds[0], kind: .show, completion: $0) } ?? nil
        eq(related?.map(\.id) ?? [], Array(showIds[1...3]), "the show's recommendations")
        check(related?.allSatisfy { $0 is Show } == true, "shows")
    }

    func testTheTMDBIdIsAskedOnce() {
        let client = makeClient()
        _ = wait { client.related(imdbId: movieIds[2], kind: .movie, completion: $0) }
        _ = wait { client.people(imdbId: movieIds[2], kind: .movie, completion: $0) }
        eq(asked.filter { $0.hasPrefix("/find/") }.count, 1, "one /find for the title's two lists")
    }

    /// A page asks its related titles and its cast at the same time: one /find in flight.
    func testTwoListsAskedTogetherShareOneFind() {
        let client = makeClient(delay: 0.2)
        var related: [Media]??, people: (actors: [Actor], crew: [Crew])??
        client.related(imdbId: movieIds[2], kind: .movie) { related = $0 }
        client.people(imdbId: movieIds[2], kind: .movie) { people = $0 }
        check(homeWait(10) { related != nil && people != nil }, "both answered")
        eq(asked.filter { $0.hasPrefix("/find/") }.count, 1, "one /find for both")
        eq((related ?? nil)?.map(\.id) ?? [], Array(movieIds[4...8]), "the related titles")
        eq((people ?? nil)?.actors.first?.name, "Ada Fictional", "the cast")
        // An unknown title: both told, neither kept waiting, and asked again next time.
        var unknown: [Bool] = []
        client.related(imdbId: "tt0000404", kind: .movie) { unknown.append($0 == nil) }
        client.people(imdbId: "tt0000404", kind: .movie) { unknown.append($0 == nil) }
        check(homeWait(10) { unknown.count == 2 }, "both answered")
        eq(unknown, [true, true], "no list, no people")
        eq(asked.filter { $0.hasPrefix("/find/tt0000404") }.count, 1, "one /find")
        _ = wait { client.related(imdbId: "tt0000404", kind: .movie, completion: $0) }
        eq(asked.filter { $0.hasPrefix("/find/tt0000404") }.count, 2, "a title not found is asked again later")
    }

    func testATitleTMDBDoesNotKnowOrNoAnswerIsNil() {
        let client = makeClient()
        check(wait { client.related(imdbId: "tt0000404", kind: .movie, completion: $0) }! == nil, "unknown title: no list")
        check(wait { client.people(imdbId: "tt0000404", kind: .movie, completion: $0) }! == nil, "unknown title: no people")
        check(wait { client.related(imdbId: "cinemeta:x", kind: .movie, completion: $0) }! == nil, "not an IMDb id: nothing asked")
        check(!asked.contains { $0.contains("cinemeta") }, "no request for a non-IMDb id")

        let silent = makeClient(answers: false)
        check(wait { silent.related(imdbId: self.movieIds[2], kind: .movie, completion: $0) }! == nil, "no answer: nil")
        check(wait { silent.people(imdbId: self.movieIds[2], kind: .movie, completion: $0) }! == nil, "no answer: nil")
        check(wait { silent.credits(of: Actor(name: "Ada Fictional", imdbId: "tmdb:9300001", tmdbId: 9300001), completion: $0) }! == nil,
              "no answer: nil")
    }

    // MARK: Cast and crew

    func testAMoviesCastAndCrew() {
        let client = makeClient()
        guard let people = wait({ client.people(imdbId: movieIds[2], kind: .movie, completion: $0) }) ?? nil else {
            return XCTFail("no people")
        }
        eq(people.actors.map(\.name), ["Ada Fictional", "Ben Placeholder", "Cy Sample"], "billing order, an actor once")
        eq(people.actors.map(\.characterName), ["Laurie", "Dr. Loomis", ""], "their first role")
        eq(people.actors[0].imdbId, "tmdb:9300001", "a TMDB person's id")
        eq(people.actors[0].tmdbId, 9300001, "and TMDB id")
        eq(people.actors[0].largeImage, "https://image.tmdb.org/t/p/h632/ada.jpg", "the photo in a size TMDB serves profiles in")
        eq(people.actors[0].mediumImage, people.actors[0].largeImage, "the same address for every size")
        check(people.actors[1].largeImage == nil, "no photo: none")
        // The rounds load a smaller width than h632 (GlassRemoteImage → ArtworkPipeline): the
        // iPhone's and the Mac's (72 / 108 pt, 216 px), the Apple TV's (176 pt, 352 px).
        let photo = URL(string: people.actors[0].largeImage ?? "")!
        let loaded: (CGFloat) -> String? = { side in
            ArtworkNeed(longestSide: side).networkWidth(for: photo).map { ArtworkURL.sized(photo, pixelWidth: $0).absoluteString }
        }
        eq(loaded(216), "https://image.tmdb.org/t/p/w185/ada.jpg", "a 216-pixel round loads w185")
        eq(loaded(352), "https://image.tmdb.org/t/p/w342/ada.jpg", "a 352-pixel round loads w342")
        eq(ArtworkURL.sources(for: photo, pixelWidth: 216).flatMap { $0 }.map(\.absoluteString),
           ["https://image.tmdb.org/t/p/w185/ada.jpg", "https://image.tmdb.org/t/p/h632/ada.jpg"], "then h632 if it fails")
        eq(people.crew.map(\.name), ["Dee Director", "Ed Writer", "Dee Director"], "the director, then the writers")
        eq(people.crew.map(\.roleType), [.director, .writer, .writer], "their roles")
        eq(people.crew.map(\.job), ["Director", "Writer", "Writer"], "their jobs")
        check(!people.crew.contains { $0.name == "Flo Producer" || $0.name == "Gus Editor" }, "no producer, no story editor")
        check(asked.contains { $0.hasPrefix("/movie/9100002/credits") }, "a movie's credits")
    }

    func testAShowsCreatorsAndCast() {
        let client = makeClient()
        guard let people = wait({ client.people(imdbId: showIds[0], kind: .show, completion: $0) }) ?? nil else {
            return XCTFail("no people")
        }
        eq(people.actors.map(\.name), ["Ivy Lead", "Jon Support"], "every season's cast")
        eq(people.actors.map(\.characterName), ["Maeve", "Kevin"], "a role with a name")
        eq(people.crew.map(\.name), ["Hal Creator"], "the creators, not the episodes' directors")
        eq(people.crew.first?.job, "Creator", "as creator")
        eq(people.crew.first?.largeImage, "https://image.tmdb.org/t/p/h632/hal.jpg", "with their photo")
        check(asked.contains { $0.hasPrefix("/tv/9200000?append_to_response=aggregate_credits") }, "one request for both")
    }

    // MARK: A person's titles

    func testAPersonsTitlesByVotesWithoutAppearances() {
        let client = makeClient()
        let titles = wait { client.credits(of: Actor(name: "Ada Fictional", imdbId: "nm9300001"), completion: $0) } ?? nil
        eq(titles?.map(\.id) ?? [], [movieIds[6], showIds[2], movieIds[9], movieIds[5]],
           "most voted first, a title once, no talk show, « Herself », undated project or producer credit")
        check(titles?[1] is Show == true, "movies and shows together")
        check(asked.contains { $0.hasPrefix("/find/nm9300001?external_source=imdb_id") }, "an IMDb person found by /find")
        check(asked.contains { $0.hasPrefix("/person/9300001/combined_credits") }, "their combined credits")
    }

    func testATMDBPersonNeedsNoFind() {
        let client = makeClient()
        let titles = wait { client.credits(of: Actor(name: "Ada Fictional", imdbId: "tmdb:9300001", tmdbId: 9300001), completion: $0) } ?? nil
        eq(titles?.count ?? 0, 4, "the same titles")
        check(!asked.contains { $0.hasPrefix("/find/") }, "no /find")
    }

    func testAppearancesAreNotRoles() {
        for character in ["Self", "Himself", "Herself - Host", "Self (archive footage)", "Themselves"] {
            check(TMDBDetailClient.isSelf(character), "\(character) is an appearance")
        }
        for character in ["Selfie Girl", "Laurie", "", "Dr. Himselfson"] {
            check(!TMDBDetailClient.isSelf(character), "\(character) is a role")
        }
        check(!TMDBDetailClient.isSelf(nil), "no character: kept")
    }

    // MARK: Availability

    func testTMDBIsAskedOnlyWithAKeyItTakes() {
        let none = TMDBStreamingClient(ids: TMDBIdCache(file: nil))
        none.apiKey = { nil }
        check(!TMDBDetailClient(client: none).isAvailable, "no key: not asked")
        check(!TMDBDetailClient(client: none).canShowCredits(of: Actor(name: "Ada", imdbId: "tmdb:1", tmdbId: 1)), "no key: no person page")

        let keyed = TMDBStreamingClient(ids: TMDBIdCache(file: nil))
        keyed.apiKey = { "a-test-key" }
        let client = TMDBDetailClient(client: keyed)
        check(client.isAvailable, "a key: asked")
        check(client.canShowCredits(of: Actor(name: "Ada", imdbId: "tmdb:1", tmdbId: 1)), "a TMDB person has a page")
        check(client.canShowCredits(of: Actor(name: "Ada", imdbId: "nm0000001")), "an IMDb person has a page")
        check(!client.canShowCredits(of: Actor(name: "Ada", characterName: "", imdbId: "cinemeta:Ada")), "a Cinemeta name has none")
        check(!client.canShowCredits(of: Actor(name: "Ada", characterName: "", imdbId: "tvmaze:12")), "a TVMaze person has none")

        let refused = TMDBStreamingClient(recordedIn: folder, refusesEveryKey: true)
        check(!TMDBDetailClient(client: refused).isAvailable, "a refused key: not asked")
    }

    // MARK: DetailExtras

    func testThePagesTakeTMDBsAnswer() {
        let client = makeClient()
        let movie = Movie(cinemeta: ["id": movieIds[2], "name": "Halloween"])!
        var keyless = 0
        let related: [Movie]? = wait { done in
            DetailExtras.related(movie, tmdb: client, keyless: { _, _ in keyless += 1 }, completion: done)
        }
        eq(related?.map(\.id) ?? [], Array(movieIds[4...8]), "the page's related titles are TMDB's")
        let people: ([Actor], [Crew])? = wait { done in
            DetailExtras.people(forMediaOfType: .movies, id: self.movieIds[2], tmdb: client,
                                keyless: { _, _, _ in keyless += 1 }) { done(($0, $1)) }
        }
        eq(people?.0.first?.name, "Ada Fictional", "the page's cast is TMDB's")
        eq(people?.1.first?.roleType, .director, "and its crew")
        eq(keyless, 0, "the keyless sources are not asked")
    }

    /// No key, no answer from TMDB, or nothing from it: the keyless sources (Trakt with an
    /// account, else OpenMetadata) fill the page.
    func testThePagesFallBackToTheKeylessSources() {
        let stand = Movie(cinemeta: ["id": "tt0000001", "name": "Stand-in"])!
        let keyed = TMDBStreamingClient(ids: TMDBIdCache(file: nil))
        keyed.apiKey = { nil }
        let cases: [(String, TMDBDetailClient, String)] = [
            ("no key", TMDBDetailClient(client: keyed), movieIds[2]),
            ("no answer", makeClient(answers: false), movieIds[2]),
            ("a title TMDB does not know", makeClient(), "tt0000404"),
            ("nothing to show", makeClient(pages: ["/movie/9100002/recommendations": ["page": 1, "results": []],
                                                   "/movie/9100002/similar": ["page": 1, "results": []],
                                                   "/movie/9100002/credits": ["id": 9100002, "cast": [], "crew": []]]), movieIds[2]),
        ]
        for (name, client, id) in cases {
            let movie = Movie(cinemeta: ["id": id, "name": "Title"])!
            let related: [Movie]? = wait { done in
                DetailExtras.related(movie, tmdb: client, keyless: { asked, done in done(asked.id == id ? [stand] : []) }, completion: done)
            }
            eq(related?.map(\.id) ?? [], ["tt0000001"], "\(name): the keyless related titles")
            let people: ([Actor], [Crew])? = wait { done in
                DetailExtras.people(forMediaOfType: .movies, id: id, tmdb: client, keyless: { type, asked, done in
                    done(type == .movies && asked == id ? [Actor(name: "Keyless Actor", characterName: "", imdbId: "cinemeta:Keyless Actor")] : [], [])
                }) { done(($0, $1)) }
            }
            eq(people?.0.map(\.name) ?? [], ["Keyless Actor"], "\(name): the keyless cast")
        }
    }

    // MARK: Adult titles

    /// TMDB's recommendations and credits carry its adult titles (its discover lists do not,
    /// `include_adult=false`): a page leaves them out.
    func testAdultTitlesAreLeftOut() {
        check(TMDBDetailClient.isAdult(["adult": true]), "adult: true")
        check(!TMDBDetailClient.isAdult(["adult": false]) && !TMDBDetailClient.isAdult([:]), "not adult, or not said")
        let entry: (Int, Bool) -> [String: Any] = { id, adult in
            ["id": id, "media_type": "movie", "adult": adult, "release_date": "2001-01-01", "vote_count": 10, "character": "Ann"]
        }
        let picked = TMDBDetailClient.filmography(["cast": [entry(1, true), entry(2, false)]])
        eq(picked.compactMap { TMDBDetailClient.int($0.result["id"]) }, [2], "a person's adult title left out")
    }

    // MARK: The app's fixture runs

    /// The DEBUG fixture runs (-PTDebugHomeFixtures <Home folder>) answer a title's and a
    /// person's page from the sibling folder TMDBDetail: the screenshots and UI tests of the
    /// person pages need no TMDB.
    func testTheAppsFixtureRunAnswersThePagesFromTheSiblingFolder() {
        let client = TMDBDetailClient(client: TMDBStreamingClient(recordedIn: Fixtures.url("Home")))
        check(client.isAvailable, "a fixture run: TMDB is asked")
        let titles = wait { client.credits(of: Actor(name: "Ada Fictional", imdbId: "nm9300001"), completion: $0) } ?? nil
        eq(titles?.map(\.id) ?? [], [movieIds[6], showIds[2], movieIds[9], movieIds[5]], "the person's titles")
        let people = wait { client.people(imdbId: self.movieIds[2], kind: .movie, completion: $0) } ?? nil
        eq(people?.actors.first?.name, "Ada Fictional", "a title's cast")
        let related = wait { client.related(imdbId: self.movieIds[2], kind: .movie, completion: $0) } ?? nil
        eq(related?.map(\.id) ?? [], Array(movieIds[4...8]), "its related titles")
        check(wait { client.related(imdbId: "tt0000404", kind: .movie, completion: $0) }! == nil, "a title with no file: no answer")

        let detail = Fixtures.url("TMDBDetail")
        check(TMDBRecorded.detailAnswer(to: "/movie/9100002/credits?language=en-US", in: detail) != nil, "a recorded path")
        check(TMDBRecorded.detailAnswer(to: "/person/123/combined_credits", in: detail) == nil, "no file: no answer")
        check(TMDBRecorded.detailAnswer(to: "/../Home/tmdb_regions", in: detail) == nil, "nothing outside the folder")
        let unknown = TMDBRecorded.detailAnswer(to: "/movie/9199999/external_ids", in: detail)
        check(TMDBDetailClient.object(unknown)?["imdb_id"] is NSNull, "an id the file does not list: no IMDb id")
    }

    // MARK: The iPhone's cast row

    /// The crew of the iPhone's « Cast & Crew » row: TMDB's people as rounds, once each with
    /// all their jobs; the keyless sources' directors stay a line of names.
    func testTheCastRowsCrew() {
        let crew = [
            Crew(name: "Dee Director", job: "Director", roleType: .director, imdbId: "tmdb:1", tmdbId: 1),
            Crew(name: "Ed Writer", job: "Writer", roleType: .writer, imdbId: "tmdb:2", tmdbId: 2),
            Crew(name: "Dee Director", job: "Writer", roleType: .writer, imdbId: "tmdb:1", tmdbId: 1),
            Crew(name: "Dee Director", job: "Director", roleType: .director, imdbId: "tmdb:1", tmdbId: 1),
            Crew(name: "Old Name", job: "Director", roleType: .director, imdbId: "cinemeta:Old Name"),
            Crew(name: "Old Name", job: "Director", roleType: .director, imdbId: "cinemeta:Old Name"),
        ]
        let row = DetailExtras.crewRow(crew) { $0.imdbId.hasPrefix("tmdb:") }
        eq(row.members.map(\.person.name), ["Dee Director", "Ed Writer"], "a person once, in their order")
        eq(row.members.map(\.role), ["Director, Writer", "Writer"], "with every job")
        eq(row.otherDirectors, ["Old Name"], "the other directors as names, once")
        let none = DetailExtras.crewRow(crew) { _ in false }
        check(none.members.isEmpty, "no page: no round")
        eq(none.otherDirectors, ["Dee Director", "Old Name"], "every director a name, as before")
    }

    // MARK: Kids profiles

    /// A ratings store answering from `ratings` at once (no entry: unrated), on its own center.
    private func ratingsStore(_ ratings: [String: String], center: NotificationCenter = NotificationCenter()) -> ContentRatingStore {
        return ContentRatingStore(fileURL: nil, lookup: { id, done in
            done(ratings[id].map(ContentRatingLookup.rated) ?? .unrated)
        }, center: center)
    }

    /// A kids profile's « More Like This »: TMDB's related titles rated for it only (a title
    /// without a rating is not shown), and the keyless sources' just the same.
    func testAKidsProfileSeesTheRelatedTitlesRatedForIt() {
        let client = makeClient()
        let movie = Movie(cinemeta: ["id": movieIds[2], "name": "Halloween"])!
        let store = ratingsStore([movieIds[4]: "PG", movieIds[5]: "R", movieIds[6]: "G", movieIds[8]: "PG-13"])
        let kids = ContentRestriction(maxRating: .pg)
        let related: [Movie]? = wait { done in
            DetailExtras.related(movie, tmdb: client, keyless: { _, _ in XCTFail("no keyless source") },
                                 restriction: kids, store: store, wait: 2, completion: done)
        }
        eq(related?.map(\.id) ?? [], [movieIds[4], movieIds[6]], "PG and G kept, R and PG-13 left out, the unrated one too")

        let everyone: [Movie]? = wait { done in
            DetailExtras.related(movie, tmdb: client, keyless: { _, _ in }, restriction: nil, store: store, wait: 2, completion: done)
        }
        eq(everyone?.map(\.id) ?? [], Array(movieIds[4...8]), "a profile for everyone: every title")

        let none = TMDBStreamingClient(ids: TMDBIdCache(file: nil))
        none.apiKey = { nil }
        let keyless: [Movie]? = wait { done in
            DetailExtras.related(movie, tmdb: TMDBDetailClient(client: none), keyless: { _, done in
                done([Movie(cinemeta: ["id": "tt0000001", "name": "Rated R"])!, Movie(cinemeta: ["id": "tt0000002", "name": "Rated G"])!])
            }, restriction: kids, store: self.ratingsStore(["tt0000001": "R", "tt0000002": "G"]), wait: 2, completion: done)
        }
        eq(keyless?.map(\.id) ?? [], ["tt0000002"], "without a key: the keyless sources' titles filtered too")
    }

    /// A kids profile's view of a person's page: their movies and shows rated for it, in TMDB's
    /// order; TMDB not answering stays nil (« TMDB isn't answering »), not an empty page.
    func testAKidsProfileSeesThePersonsTitlesRatedForIt() {
        let ada = Actor(name: "Ada Fictional", imdbId: "nm9300001")
        let store = ratingsStore([movieIds[6]: "PG", showIds[2]: "TV-Y7", movieIds[9]: "R"])
        let kids = ContentRestriction(maxRating: .pg)
        let titles = wait { DetailExtras.titles(of: ada, tmdb: makeClient(), restriction: kids, store: store, wait: 2, completion: $0) } ?? nil
        eq(titles?.map(\.id) ?? [], [movieIds[6], showIds[2]], "the PG movie and the TV-Y7 show; R and unrated left out")
        check(titles?[1] is Show == true, "a show stays a show")

        let allAges = wait { DetailExtras.titles(of: ada, tmdb: makeClient(), restriction: ContentRestriction(maxRating: .allAges),
                                                 store: store, wait: 2, completion: $0) } ?? nil
        eq(allAges?.map(\.id) ?? ["?"], [], "All Ages: none of them")

        let everyone = wait { DetailExtras.titles(of: ada, tmdb: makeClient(), restriction: nil, store: store, completion: $0) } ?? nil
        eq(everyone?.count ?? 0, 4, "a profile for everyone: the four titles")

        var called = false
        var unanswered = false
        DetailExtras.titles(of: ada, tmdb: makeClient(answers: false), restriction: kids, store: store, wait: 2) {
            unanswered = $0 == nil; called = true
        }
        check(homeWait(10) { called }, "an unanswered page calls back")
        check(unanswered, "no answer from TMDB: nil, the page says TMDB isn't answering")
    }

    /// A rating that comes after the list was shown: the store says so
    /// (`didChangeNotification`), the page asks again (`ContentRatingsObserver`, a kids
    /// profile only) and the title now rated for the profile is in.
    func testAPersonsTitleComesWhenItsRatingDoes() {
        let ada = Actor(name: "Ada Fictional", imdbId: "nm9300001")
        let center = NotificationCenter()
        let late = movieIds[5]
        let pending = TMDBGathered<[(ContentRatingLookup) -> Void]>([])
        let store = ContentRatingStore(fileURL: nil, lookup: { id, done in
            if id == late { return pending.update { $0.append(done) } }
            done([self.movieIds[6]: "PG"][id].map(ContentRatingLookup.rated) ?? .unrated)
        }, center: center)
        let kids = ContentRestriction(maxRating: .pg)
        let client = makeClient()
        let first = wait { DetailExtras.titles(of: ada, tmdb: client, restriction: kids, store: store, wait: 0.3, completion: $0) } ?? nil
        eq(first?.map(\.id) ?? [], [movieIds[6]], "its rating not in yet: left out after the wait")

        var refreshes = 0
        var restricted = true
        let observer = ContentRatingsObserver(center: center, isRestricted: { restricted }) { refreshes += 1 }
        pending.value.forEach { $0(.rated("G")) }
        check(homeWait(5) { refreshes == 1 }, "the rating learned: the page asks again")
        let second = wait { DetailExtras.titles(of: ada, tmdb: client, restriction: kids, store: store, wait: 0.3, completion: $0) } ?? nil
        eq(second?.map(\.id) ?? [], [movieIds[6], late], "now rated G: in, in TMDB's order")

        restricted = false
        center.post(name: ContentRatingStore.didChangeNotification, object: store)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        eq(refreshes, 1, "a profile for everyone: nothing asked again")
        withExtendedLifetime(observer) {}
    }

    // MARK: Texts

    /// « TMDB isn't answering » on a person's page, and the TMDB key's texts naming the cast
    /// pages on every device (Apple TV, iPhone / iPad, Mac), in the seven tables: a short title
    /// and one sentence.
    func testThePersonPageTextsAreInTheSevenTables() {
        let folder = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PopcornTime")
        let castPages = ["Base": "cast pages", "en": "cast pages", "fr": "pages des acteurs", "es": "páginas del reparto",
                         "it": "pagine del cast", "pt-BR": "páginas do elenco", "ar": "صفحات طاقم العمل"]
        for table in ["Base", "en", "fr", "es", "it", "pt-BR", "ar"] {
            guard let strings = NSDictionary(contentsOf: folder.appendingPathComponent("\(table).lproj/Localizable.strings")) as? [String: String] else {
                XCTFail("no \(table) table"); continue
            }
            let title = strings["Person.Unanswered"] ?? "", body = strings["Person.Unanswered.Detail"] ?? ""
            check(!title.isEmpty && title.count <= 32 && !title.contains("."), "\(table): a short title", title)
            check(!body.isEmpty && body.filter { $0 == "." }.count == 1, "\(table): one sentence", body)
            check(strings["Settings.TMDBKey.Detail"]?.isEmpty == false && strings["Settings.TMDBKey.Detail.HomeOnly"]?.isEmpty == false,
                  "\(table): the key's description")
            for key in ["Settings.TMDBKey.Detail", "Settings.TMDBKey.Detail.HomeOnly", "Settings.TMDBKey.Message.Touch",
                        "Settings.TMDBKey.Message.Mac", "Settings.TMDBKey.Accepted.HomeOnly"] {
                check(strings[key]?.contains(castPages[table] ?? "?") == true, "\(table): \(key) names the cast pages", strings[key] ?? "")
            }
        }
        eq(DetailExtras.unansweredError.domain, DetailExtras.errorDomain, "the person page's error")
    }
}
