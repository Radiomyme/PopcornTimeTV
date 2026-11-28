//
//  ContentLanguagesTests.swift
//  PopcornTimeTests
//
//  Languages by content type (« Vos langues »): a profile's choices and their storage (nothing
//  stored = Automatic, each profile its own, deleted with it); a title's type and original
//  language from the metadata the app loads (Cinemeta, YTS, TVMaze, TMDB answers as they come);
//  the plan a choice makes for a title, what the release ranking and the players read from it;
//  the launch screen's once-per-profile rule, its sequencing, and the editor's model. No network,
//  no real defaults.
//

import Foundation
import XCTest
@testable import PopcornKit

final class ContentLanguagesTests: CheckedTestCase {

    private var origins = TitleOriginStore(fileURL: nil)
    private var choices = ContentLanguageChoices.automatic

    override func setUp() {
        super.setUp()
        origins = TitleOriginStore(fileURL: nil)
        choices = .automatic
        ContentLanguages.environment = ContentLanguages.Environment(
            activeProfileID: { Profile.primaryID },
            choices: { [unowned self] _ in self.choices },
            origins: origins)
        ContentLanguages.clearFocus()
    }

    override func tearDown() {
        ContentLanguages.clearFocus()
        ContentLanguages.environment = ContentLanguages.Environment(
            activeProfileID: { Profile.primaryID }, choices: { _ in .automatic }, origins: TitleOriginStore(fileURL: nil))
        AudioLanguagePreference.override = nil
        super.tearDown()
    }

    // MARK: - Sample metadata (as the sources answer, trimmed to the fields read)

    private func cinemeta(_ genres: [String], _ country: String?) -> [String: Any] {
        var meta: [String: Any] = ["genres": genres, "genre": genres]
        if let country { meta["country"] = country }
        return meta
    }

    private func yts(_ language: String, genres: [String] = []) -> [String: Any] {
        return ["language": language, "genres": genres, "imdb_code": "tt"]
    }

    private func tvmaze(_ type: String, _ language: String?, genres: [String] = []) -> [String: Any] {
        var show: [String: Any] = ["id": 1, "name": "x", "type": type, "genres": genres]
        if let language { show["language"] = language }
        return show
    }

    private func origin(_ parts: TitleOrigin?...) -> TitleOrigin? {
        let store = TitleOriginStore(fileURL: nil)
        for part in parts { store.note(part, for: "tt1") }
        return store.origin(for: "tt1")
    }

    // MARK: - Choices and their storage

    func testChoicesStorage() {
        let storage = MemoryLibraryStorage()
        // Nothing stored: Automatic everywhere (an update, a new profile).
        let none = ContentLanguageSettings.choices(in: storage)
        check(none.isAllAutomatic, "nothing stored is Automatic")
        for type in ContentType.allCases { eq(none[type], .automatic, "\(type) automatic") }

        var chosen = ContentLanguageChoices.automatic
        chosen[.movie] = ContentLanguageChoice(audio: .original, subtitles: .language("fr"))
        chosen[.cartoon] = ContentLanguageChoice(audio: .language("fr"))
        chosen[.anime] = ContentLanguageChoice(audio: .language("ja"), subtitles: .off)
        ContentLanguageSettings.save(chosen, in: storage)
        let read = ContentLanguageSettings.choices(in: storage)
        eq(read, chosen, "the choices read back")
        eq(read[.cartoon].subtitles, .automatic, "an untouched half stays Automatic")
        let plist = storage.object(forKey: ContentLanguageSettings.storageKey) as? [String: [String: String]]
        eq(plist?["movie"]?["audio"], "original", "stored as tags")
        eq(plist?["anime"]?["subtitles"], "off", "Off stored as a tag")

        // Back to Automatic: the key goes.
        ContentLanguageSettings.save(.automatic, in: storage)
        check(storage.object(forKey: ContentLanguageSettings.storageKey) == nil, "all Automatic removes the key")

        // Damaged values read as Automatic.
        storage.set(["anime": ["audio": "", "subtitles": 3], "nonsense": ["audio": "fr"], "movie": "x"], forKey: ContentLanguageSettings.storageKey)
        check(ContentLanguageSettings.choices(in: storage).isAllAutomatic, "unreadable values are Automatic")

        eq(ContentAudioChoice(tag: "auto"), .automatic, "audio tag auto")
        eq(ContentAudioChoice(tag: "ORIGINAL"), .original, "audio tag original")
        eq(ContentAudioChoice(tag: "fr").tag, "fr", "audio tag code")
        eq(ContentSubtitleChoice(tag: "off"), .off, "subtitle tag off")
        eq(ContentSubtitleChoice(tag: nil), .automatic, "subtitle tag missing")
        eq(ContentType(rawValue: "anime"), .anime, "debug argument values are the raw values")
        let seed = ContentLanguageChoices(debugString: "anime=original/fr; cartoon=fr ;movie=auto/off;bogus=x")
        eq(seed[.anime], ContentLanguageChoice(audio: .original, subtitles: .language("fr")), "-PTDebugContentLanguages anime")
        eq(seed[.cartoon], ContentLanguageChoice(audio: .language("fr")), "-PTDebugContentLanguages cartoon")
        eq(seed[.movie], ContentLanguageChoice(subtitles: .off), "-PTDebugContentLanguages movie")
    }

    func testEachProfileHasItsOwn() throws {
        let storage = MemoryLibraryStorage()
        var ids = 0
        let manager = ProfileManager(storage: storage, defaultName: "Me", center: NotificationCenter(),
                                     makeID: { ids += 1; return "p\(ids)" }, eraseExternal: { _ in })
        let other = try manager.create(name: "Sam", avatar: 1)
        var chosen = ContentLanguageChoices.automatic
        chosen[.anime] = ContentLanguageChoice(audio: .original, subtitles: .language("fr"))
        ContentLanguageSettings.save(chosen, in: manager.storage(for: other.id))
        ContentLanguageSettings.markAsked(in: manager.storage(for: other.id))
        check(ContentLanguageSettings.choices(in: manager.storage(for: Profile.primaryID)).isAllAutomatic,
              "the primary profile keeps its own (Automatic)")
        check(!ContentLanguageSettings.wasAsked(in: manager.storage(for: Profile.primaryID)), "the primary profile not asked yet")
        eq(ContentLanguageSettings.choices(in: manager.storage(for: other.id)), chosen, "the other profile's choices")
        check(storage.object(forKey: "profile.p1.contentLanguages") != nil, "stored behind the profile's prefix")
        try manager.delete(other.id)
        check(storage.object(forKey: "profile.p1.contentLanguages") == nil, "deleted with the profile")
        check(storage.object(forKey: "profile.p1.contentLanguagesAsked") == nil, "its flag too")
    }

    // MARK: - Classification

    func testClassificationOfSampleTitles() {
        // Anime films: Animation + ja (YTS), or Japan first when no source gives the language.
        let spiritedAway = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure", "Family"], "Japan")),
                                  TitleOrigin(yts: yts("ja", genres: ["Animation", "Fantasy"])))
        eq(ContentClassifier.classify(spiritedAway), .anime, "Spirited Away is anime")
        eq(ContentClassifier.originalLanguage(of: spiritedAway)?.code, "ja", "Spirited Away VO is Japanese")
        eq(ContentClassifier.originalLanguage(of: spiritedAway)?.source, .yts, "from YTS")

        // A US film co-produced in Japan: English, a cartoon.
        let frozen = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure", "Comedy"], "United States, Japan")),
                            TitleOrigin(yts: yts("en", genres: ["Animation"])))
        eq(ContentClassifier.classify(frozen), .cartoon, "Frozen is a cartoon")
        eq(ContentClassifier.originalLanguage(of: frozen)?.code, "en", "Frozen VO is English")

        // European animation.
        let persepolis = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Biography", "Drama"], "France, United States")))
        eq(ContentClassifier.classify(persepolis), .cartoon, "Persepolis is a cartoon")
        eq(ContentClassifier.originalLanguage(of: persepolis)?.code, "fr", "Persepolis VO from its first country")
        eq(ContentClassifier.originalLanguage(of: persepolis)?.source, .country, "inferred from the country")
        let flow = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure"], "Latvia, France, Belgium")),
                          TitleOrigin(yts: yts("lv", genres: ["Animation"])))
        eq(ContentClassifier.classify(flow), .cartoon, "Flow is a cartoon")
        eq(ContentClassifier.originalLanguage(of: flow)?.code, "lv", "Flow VO is Latvian")

        // The source's language wins over the country (The Little Prince 2015: France first, English).
        let littlePrince = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure"], "France, Italy, Canada")),
                                  TitleOrigin(yts: yts("en")))
        eq(ContentClassifier.originalLanguage(of: littlePrince)?.code, "en", "The Little Prince VO is English")

        // Live action, Japanese live action, and YTS's noisy "Animation" (Rampage).
        let inception = origin(TitleOrigin(cinemeta: cinemeta(["Action", "Adventure", "Sci-Fi"], "United States, United Kingdom")))
        eq(ContentClassifier.classify(inception), .movie, "Inception is live action")
        let shoplifters = origin(TitleOrigin(cinemeta: cinemeta(["Crime", "Drama"], "Japan")), TitleOrigin(yts: yts("ja", genres: ["Drama"])))
        eq(ContentClassifier.classify(shoplifters), .movie, "Shoplifters is live action")
        eq(ContentClassifier.originalLanguage(of: shoplifters)?.code, "ja", "Shoplifters VO is Japanese")
        let rampage = origin(TitleOrigin(yts: yts("en", genres: ["Action", "Animation", "Sci-Fi"])))
        eq(ContentClassifier.classify(rampage), .movie, "YTS's Animation alone is not trusted")
        let rampageFull = origin(TitleOrigin(yts: yts("en", genres: ["Action", "Animation"])),
                                 TitleOrigin(cinemeta: cinemeta(["Action", "Adventure", "Sci-Fi"], "United States")))
        eq(ContentClassifier.classify(rampageFull), .movie, "Cinemeta's genres decide")
        // The model's genres of a YTS movie are YTS's: a YTS record keeps them out.
        eq(ContentClassifier.classify(rampage, fallbackGenres: ["Action", "Animation"]), .movie,
           "YTS's Animation never comes back through the model's genres")
        // YTS's Animation with Japanese is safe (Godzilla Minus One has no Animation there).
        let yourName = origin(TitleOrigin(yts: yts("ja", genres: ["Animation", "Drama"])))
        eq(ContentClassifier.classify(yourName), .anime, "YTS Animation + ja is anime")
        // A later Cinemeta answer never loses to YTS.
        let order = origin(TitleOrigin(cinemeta: cinemeta(["Action"], "United States")), TitleOrigin(yts: yts("ja", genres: ["Animation"])))
        eq(ContentClassifier.classify(order), .movie, "Cinemeta stays ahead of YTS")

        // Series from TVMaze: type Animation, genre Anime, language name.
        let attackOnTitan = origin(TitleOrigin(tvmaze: tvmaze("Animation", "Japanese", genres: ["Action", "Anime", "Fantasy"])))
        eq(ContentClassifier.classify(attackOnTitan), .anime, "Attack on Titan is anime")
        let simpsons = origin(TitleOrigin(tvmaze: tvmaze("Animation", "English", genres: ["Comedy", "Family"])))
        eq(ContentClassifier.classify(simpsons), .cartoon, "The Simpsons is a cartoon (TVMaze's type)")
        let castlevania = origin(TitleOrigin(tvmaze: tvmaze("Animation", "English", genres: ["Action", "Anime", "Fantasy"])))
        eq(ContentClassifier.classify(castlevania), .cartoon, "Castlevania (US) is a cartoon")
        let miraculous = origin(TitleOrigin(tvmaze: tvmaze("Animation", "French", genres: ["Action", "Children"])))
        eq(ContentClassifier.classify(miraculous), .cartoon, "Miraculous is a cartoon")
        eq(ContentClassifier.originalLanguage(of: miraculous)?.code, "fr", "Miraculous VO is French")
        let breakingBad = origin(TitleOrigin(tvmaze: tvmaze("Scripted", "English", genres: ["Drama", "Crime", "Thriller"])))
        eq(ContentClassifier.classify(breakingBad), .movie, "Breaking Bad is live action")
        let lupin = origin(TitleOrigin(tvmaze: tvmaze("Scripted", "French", genres: ["Drama", "Crime"])))
        eq(ContentClassifier.originalLanguage(of: lupin)?.code, "fr", "Lupin VO is French")

        // A series TVMaze doesn't know: the directory's record built from Cinemeta (Dragon Ball).
        let record = TVMazeShowDirectory.record(fromCinemeta: ["id": "tt0088509", "name": "Dragon Ball",
                                                                "genres": ["Animation", "Action"], "country": "Japan"]) ?? [:]
        let dragonBall = origin(TitleOrigin(tvmaze: record))
        eq(ContentClassifier.classify(dragonBall), .anime, "Dragon Ball (Cinemeta's record) is anime")
        eq(ContentClassifier.originalLanguage(of: dragonBall)?.code, "ja", "Dragon Ball VO from its country")

        // A country with several languages says nothing of the VO: Automatic.
        for (countries, name) in [("Belgium, France", "a Belgian film"), ("Switzerland", "a Swiss film"),
                                  ("India", "an Indian film"), ("Canada", "a Québec film")] {
            let multilingual = origin(TitleOrigin(cinemeta: cinemeta(["Drama"], countries)))
            check(ContentClassifier.originalLanguage(of: multilingual) == nil, "\(name): VO unknown")
        }
        let belgianVO = TitleLanguagePlan(imdbID: "tt1", choices: ContentLanguageChoices([.movie: ContentLanguageChoice(audio: .original)]),
                                          origin: origin(TitleOrigin(cinemeta: cinemeta(["Drama"], "Belgium"))))
        eq(belgianVO.audioReason, .originalUnknown, "a Belgian film's VO falls back to Automatic")
        eq(ContentClassifier.unknownLanguageReason(of: origin(TitleOrigin(cinemeta: cinemeta(["Drama"], "Belgium")))),
           "first country BE has several languages, no source gave one", "and the log says why")
        // A source's language still wins (a Belgian film TMDB knows).
        let dardenne = origin(TitleOrigin(cinemeta: cinemeta(["Drama"], "Belgium, France")),
                              TitleOrigin(tmdb: ["original_language": "fr", "genre_ids": [18]]))
        eq(ContentClassifier.originalLanguage(of: dardenne)?.code, "fr", "TMDB's original language")
        eq(ContentClassifier.originalLanguage(of: dardenne)?.source, .tmdb, "from TMDB")

        // TMDB's answers (an optional key).
        let tmdb = origin(TitleOrigin(tmdb: ["original_language": "ja", "genre_ids": [16, 12], "origin_country": ["JP"]]))
        eq(ContentClassifier.classify(tmdb), .anime, "TMDB genre 16 + ja is anime")

        // Unknowns: no genres → live action; animation of unknown origin → cartoon.
        eq(ContentClassifier.classify(nil), .movie, "no information is live action")
        eq(ContentClassifier.classify(nil, fallbackGenres: ["Animation", "Family"]), .cartoon, "unknown origin animation is a cartoon")
        eq(ContentClassifier.classify(nil, fallbackGenres: ["Drama"]), .movie, "the model's genres when nothing else")
        eq(ContentClassifier.classify(inception, fallbackGenres: ["Animation"]), .movie, "the record wins over the model's genres")
        check(ContentClassifier.originalLanguage(of: nil) == nil, "no original language when nothing is known")

        // The recorded Cinemeta answer (Amélie: "France, Germany").
        let amelie = (try? JSONSerialization.jsonObject(with: Fixtures.data("Sources/cm_meta_movie_tt0211915.json"))) as? [String: Any]
        let ameliOrigin = origin(TitleOrigin(cinemeta: (amelie?["meta"] as? [String: Any]) ?? amelie ?? [:]))
        eq(ContentClassifier.classify(ameliOrigin), .movie, "Amélie is live action")
        eq(ContentClassifier.originalLanguage(of: ameliOrigin)?.code, "fr", "Amélie VO is French")

        let why = ContentClassifier.classification(spiritedAway).why
        eq(why, "Animation (Cinemeta) · ja (YTS) · first country JP · language decides", "the log says why")
    }

    /// Anime = animation whose original language is Japanese. The country stands in only when no
    /// source gave the language, and then only Japan first or alone. Recorded answers of
    /// 2026-11-28 (Cinemeta, YTS movie_details, TVMaze lookup), each title in both arrival orders.
    func testRecordedOriginsOfAnimeAndCartoons() throws {
        let root = try XCTUnwrap((try? JSONSerialization.jsonObject(
            with: Fixtures.data("Languages/title_origins_20261128.json"))) as? [String: Any])
        let titles = (root["titles"] as? [[String: Any]]) ?? []
        check(titles.count >= 21, "the recorded titles")
        var byID: [String: [String: Any]] = [:]
        for title in titles {
            let id = title["imdb"] as? String ?? "?"
            let name = title["name"] as? String ?? id
            byID[id] = title
            let expected = ContentType(rawValue: title["expected"] as? String ?? "")
            let parts: [TitleOrigin?] = [
                (title["cinemeta"] as? [String: Any]).flatMap { TitleOrigin(cinemeta: $0) },
                (title["yts"] as? [String: Any]).flatMap { TitleOrigin(yts: $0) },
                // As the directory stores it.
                (title["tvmaze"] as? [String: Any]).flatMap { TitleOrigin(tvmaze: TVMazeShowDirectory.trimmed($0)) },
            ]
            for (order, sequence) in [("in order", parts), ("reversed", parts.reversed())] {
                let store = TitleOriginStore(fileURL: nil)
                for part in sequence { store.note(part, for: id) }
                let known = store.origin(for: id)
                eq(ContentClassifier.classify(known), expected, "\(name) (\(order))")
                if expected == .anime {
                    eq(ContentClassifier.originalLanguage(of: known)?.code, "ja", "\(name): VO is Japanese")
                }
            }
        }

        func recorded(_ id: String, _ sources: String...) -> TitleOrigin? {
            let title = byID[id] ?? [:]
            let store = TitleOriginStore(fileURL: nil)
            if sources.contains("cinemeta") { store.note((title["cinemeta"] as? [String: Any]).flatMap { TitleOrigin(cinemeta: $0) }, for: id) }
            if sources.contains("yts") { store.note((title["yts"] as? [String: Any]).flatMap { TitleOrigin(yts: $0) }, for: id) }
            return store.origin(for: id)
        }

        // The device's case: Cinemeta lists Japan first, YTS says English → a cartoon, English VO.
        let galaxy = recorded("tt28650488", "cinemeta", "yts")
        eq(galaxy?.firstCountry, "JP", "Cinemeta lists Japan first for Mario Galaxy")
        eq(ContentClassifier.classify(galaxy), .cartoon, "Mario Galaxy is a cartoon")
        eq(ContentClassifier.originalLanguage(of: galaxy)?.code, "en", "Mario Galaxy VO is English")
        eq(ContentClassifier.classification(galaxy).why,
           "Animation (Cinemeta) · en (YTS) · first country JP · language decides", "the log says the language decided")
        let plan = TitleLanguagePlan(imdbID: "tt28650488",
                                     choices: ContentLanguageChoices(debugString: "anime=original/fr;cartoon=fr/off"), origin: galaxy)
        eq(plan.type, .cartoon, "the profile's cartoon choice applies")
        eq(plan.audio, "fr", "cartoon audio")
        eq(plan.subtitles, .off, "cartoon subtitles")

        // No language from any source: the first country stands in.
        eq(ContentClassifier.classify(recorded("tt0245429", "cinemeta")), .anime, "Spirited Away, Japan first, no language: anime")
        eq(ContentClassifier.classify(recorded("tt5311514", "cinemeta")), .anime, "Your Name, Japan alone: anime")
        eq(ContentClassifier.classify(recorded("tt2294629", "cinemeta")), .cartoon, "Frozen, United States first: cartoon")
        eq(ContentClassifier.classify(recorded("tt6718170", "cinemeta")), .cartoon, "Mario Bros., United States first: cartoon")
        eq(ContentClassifier.classify(recorded("tt3666024", "cinemeta")), .cartoon, "The Red Turtle, France first: cartoon")
        eq(ContentClassifier.classify(recorded("tt1920885", "cinemeta")), .cartoon, "Big Fish & Begonia, China: cartoon")
        eq(ContentClassifier.classification(recorded("tt0245429", "cinemeta")).why,
           "Animation (Cinemeta) · first country JP · no language: country decides", "the log says the country decided")
        // Live action from Japan stays live action, whatever its language.
        eq(ContentClassifier.classify(recorded("tt23289160", "cinemeta")), .movie, "Godzilla Minus One, Cinemeta alone")
        eq(ContentClassifier.classify(recorded("tt23289160", "yts")), .movie, "Godzilla Minus One, YTS alone")

        // A language from a source always beats the country, both ways.
        let usFirstJapanese = TitleOriginStore(fileURL: nil)
        usFirstJapanese.note(TitleOrigin(cinemeta: cinemeta(["Animation"], "United States, Japan")), for: "tt2")
        usFirstJapanese.note(TitleOrigin(tmdb: ["original_language": "ja"]), for: "tt2")
        eq(ContentClassifier.classify(usFirstJapanese.origin(for: "tt2")), .anime, "Japanese VO with the US listed first: anime")

        // YTS's 3-letter "jpn" is Japanese: anime even with Cinemeta's "Japan, United States".
        let sailorMoon = recorded("tt19861160", "yts")
        eq(sailorMoon?.originalLanguage, "ja", "YTS's jpn is ja")
        eq(sailorMoon?.isAnimation, true, "YTS's Animation with jpn counts")
        eq(ContentClassifier.classify(recorded("tt19861160", "cinemeta", "yts")), .anime, "Sailor Moon Cosmos is anime")
        eq(TitleOrigin(yts: yts("eng", genres: ["Animation"]))?.originalLanguage, "en", "YTS's eng is en")

        // TVMaze lists Digimon by its English dub; "Anime" on a Japanese channel says Japanese.
        let digimon = try XCTUnwrap(byID["tt0210418"]?["tvmaze"] as? [String: Any])
        eq(TitleOrigin(tvmaze: digimon)?.originalLanguage, "ja", "Digimon's VO is Japanese")
        eq(TitleOrigin(tvmaze: TVMazeShowDirectory.trimmed(digimon))?.originalLanguage, "ja", "the stored record keeps the channel's country")
        var noCountry = digimon
        noCountry["network"] = ["name": "Fuji TV"]
        eq(TitleOrigin(tvmaze: noCountry)?.originalLanguage, "en", "without the channel's country, TVMaze's language")
        // "Anime" alone is not Japanese: RWBY is American (Crunchyroll, no country).
        let rwby = try XCTUnwrap(byID["tt3066242"]?["tvmaze"] as? [String: Any])
        eq(TitleOrigin(tvmaze: rwby)?.originalLanguage, "en", "RWBY's VO is English")
    }

    /// A store written before 3-letter codes were shortened reads them as 2-letter ones.
    func testStoredThreeLetterCodesAreShortened() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("origins-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let old = ["tt19861160": TitleOrigin(isAnimation: true, animationSource: .cinemeta,
                                             originalLanguage: "jpn", languageSource: .yts, firstCountry: "JP", updated: 1)]
        try JSONEncoder().encode(old).write(to: url)
        let store = TitleOriginStore(fileURL: url)
        eq(store.origin(for: "tt19861160")?.originalLanguage, "ja", "jpn read as ja")
        eq(ContentClassifier.classify(store.origin(for: "tt19861160")), .anime, "still anime")
    }

    func testLanguageAndCountryCodes() {
        eq(ContentClassifier.normalizedLanguageCode("xx"), nil, "TMDB's no language")
        eq(ContentClassifier.normalizedLanguageCode("cn"), "zh", "Cantonese")
        eq(ContentClassifier.normalizedLanguageCode("sh"), "sr", "Serbo-Croatian")
        eq(ContentClassifier.normalizedLanguageCode("nb"), "no", "Bokmål is the pickers' Norwegian")
        eq(ContentClassifier.normalizedLanguageCode("pt-BR"), "pt", "a region dropped")
        eq(ContentClassifier.normalizedLanguageCode("jpn"), "ja", "YTS's jpn")
        eq(ContentClassifier.normalizedLanguageCode("ENG"), "en", "YTS's eng")
        eq(ContentClassifier.normalizedLanguageCode("fra"), "fr", "ISO 639-2 terminology code")
        eq(ContentClassifier.normalizedLanguageCode("fre"), "fr", "ISO 639-2 bibliographic code")
        eq(ContentClassifier.normalizedLanguageCode("ger"), "de", "ISO 639-2 bibliographic code")
        eq(ContentClassifier.normalizedLanguageCode("nob"), "no", "Bokmål's 3-letter code")
        eq(ContentClassifier.normalizedLanguageCode("tgl"), "tl", "Tagalog")
        eq(ContentClassifier.normalizedLanguageCode("yue"), "yue", "no 2-letter code: kept")
        eq(ContentClassifier.normalizedLanguageCode("mul"), nil, "several languages")
        eq(ContentClassifier.normalizedLanguageCode(""), nil, "empty")
        eq(ContentClassifier.languageCode(ofEnglishName: "Japanese"), "ja", "TVMaze's Japanese")
        eq(ContentClassifier.languageCode(ofEnglishName: "Norwegian"), "no", "TVMaze's Norwegian")
        eq(ContentClassifier.languageCode(ofEnglishName: "Klingon"), nil, "unknown language name")
        eq(ContentClassifier.firstRegion(ofCountries: "Japan, United States"), "JP", "the first country")
        eq(ContentClassifier.regionCode(ofCountryName: "China"), "CN", "IMDb's China")
        eq(ContentClassifier.regionCode(ofCountryName: "Turkey"), "TR", "IMDb's Turkey")
        eq(ContentClassifier.regionCode(ofCountryName: "Czech Republic"), "CZ", "IMDb's Czech Republic")
        eq(ContentClassifier.regionCode(ofCountryName: "West Germany"), "DE", "a historical country")
        eq(ContentClassifier.regionCode(ofCountryName: "Soviet Union"), "RU", "the Soviet Union")
        eq(ContentClassifier.regionCode(ofCountryName: "Atlantis"), nil, "unknown country")
        for (region, language) in [("JP", "ja"), ("FR", "fr"), ("KR", "ko"), ("US", "en"), ("GB", "en"), ("BE", "nl"),
                                   ("CH", "de"), ("IN", "hi"), ("NO", "no"), ("LV", "lv")] {
            eq(ContentClassifier.language(ofRegion: region), language, "\(region)'s language")
        }
        for region in ["BE", "CH", "IN", "CA", "LU", "SG", "ZA", "UA"] {
            check(ContentClassifier.confidentLanguage(ofRegion: region) == nil, "\(region) has several languages")
        }
        for region in ContentClassifier.singleLanguageRegions {
            check(ContentClassifier.confidentLanguage(ofRegion: region) != nil, "\(region) has a language")
        }
        eq(ContentClassifier.confidentLanguage(ofRegion: "jp"), "ja", "Japan")
    }

    func testStorePersistsAndMerges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ContentLanguagesTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("origins.json")
        let store = TitleOriginStore(fileURL: url)
        check(store.note(TitleOrigin(cinemeta: cinemeta(["Animation"], "Japan")), for: "tt0245429"), "a first note changes it")
        check(!store.note(TitleOrigin(cinemeta: cinemeta(["Animation"], "Japan")), for: "tt0245429"), "the same facts change nothing")
        check(store.note(TitleOrigin(yts: yts("ja")), for: "tt0245429"), "a language adds to it")
        check(!store.note(TitleOrigin(cinemeta: [:]), for: "tt0245429"), "an empty meta is nothing")
        check(!store.note(TitleOrigin(cinemeta: cinemeta(["Drama"], nil)), for: "nm0000001"), "not an IMDb title id")
        store.save()
        let reread = TitleOriginStore(fileURL: url)
        let origin = reread.origin(for: "tt0245429")
        eq(origin?.isAnimation, true, "animation kept on disk")
        eq(origin?.originalLanguage, "ja", "language kept on disk")
        eq(origin?.firstCountry, "JP", "country kept on disk")
        eq(ContentClassifier.classify(origin), .anime, "read back, still anime")
    }

    // MARK: - Titles and plans

    func testTitlesOfMedia() {
        let movie = Movie(title: "Spirited Away", id: "tt0245429")
        eq(ContentLanguages.Title(media: movie)?.imdbID, "tt0245429", "a movie's id")
        eq(ContentLanguages.Title(media: movie)?.isShow, false, "a movie")
        let show = Show(title: "Attack on Titan", id: "tt2560140")
        let episode = Episode(title: "To You", id: "tt2560140-s1e1", show: show, episode: 1, season: 1)
        eq(ContentLanguages.Title(media: episode)?.imdbID, "tt2560140", "an episode counts as its show")
        eq(ContentLanguages.Title(media: episode)?.isShow, true, "a show")
        let orphan = Episode(title: "To You", id: "tt2560140-s1e1", episode: 1, season: 1)
        eq(ContentLanguages.Title(media: orphan)?.imdbID, "tt2560140", "an episode without its show: from its id")
        check(ContentLanguages.Title(media: Movie(title: "x", id: "12345")) == nil, "no IMDb id, no title")
    }

    func testPlans() {
        let anime = TitleOrigin(isAnimation: true, animationSource: .cinemeta, originalLanguage: "ja", languageSource: .yts)
        let unknownCartoon = TitleOrigin(isAnimation: true, animationSource: .cinemeta)
        var chosen = ContentLanguageChoices.automatic

        let automatic = TitleLanguagePlan(imdbID: "tt1", choices: chosen, origin: anime)
        check(automatic.isAutomatic, "nothing chosen: automatic")
        eq(automatic.type, .anime, "the type is still known")
        eq(automatic.audioReason, .automatic, "audio automatic")

        chosen[.anime] = ContentLanguageChoice(audio: .original, subtitles: .language("fr"))
        chosen[.cartoon] = ContentLanguageChoice(audio: .original, subtitles: .off)
        chosen[.movie] = ContentLanguageChoice(audio: .language("en"))
        let vo = TitleLanguagePlan(imdbID: "tt1", choices: chosen, origin: anime)
        eq(vo.audio, "ja", "VO plays Japanese")
        eq(vo.audioReason, .original(.yts), "from YTS's language")
        eq(vo.subtitles, .language("fr"), "French subtitles")

        let cartoon = TitleLanguagePlan(imdbID: "tt2", choices: chosen, origin: unknownCartoon)
        eq(cartoon.type, .cartoon, "unknown-origin animation is a cartoon")
        eq(cartoon.audio, nil, "VO unknown falls back to Automatic")
        eq(cartoon.audioReason, .originalUnknown, "and says why")
        eq(cartoon.subtitles, .off, "subtitles off")

        let movie = TitleLanguagePlan(imdbID: "tt3", choices: chosen, origin: nil)
        eq(movie.type, .movie, "no information: live action")
        eq(movie.audio, "en", "a chosen language")
        eq(movie.audioReason, .chosen, "chosen")
        eq(movie.subtitles, .automatic, "subtitles automatic")

        let forced = TitleLanguagePlan(imdbID: "tt3", choices: chosen, origin: nil, forcedType: .anime)
        eq(forced.type, .anime, "-PTDebugContentType forces the type")
        eq(forced.typeReason, "forced by -PTDebugContentType", "and the log says so")
    }

    func testReleaseRankingAndPlayersFollowTheFocusedTitle() {
        // The profile's own language (Settings or learnt) stands in for Automatic.
        AudioLanguagePreference.override = nil
        let anime = "tt0245429", live = "tt1375666"
        origins.note(TitleOrigin(cinemeta: cinemeta(["Animation"], "Japan")), for: anime)
        origins.note(TitleOrigin(cinemeta: cinemeta(["Action", "Sci-Fi"], "United States")), for: live)
        eq(AudioLanguagePreference.current, nil, "no focus: the profile's own (none in the tests)")

        ContentLanguages.focus(on: ContentLanguages.Title(imdbID: anime, isShow: false, name: "Spirited Away"))
        eq(AudioLanguagePreference.current, nil, "Automatic: unchanged")
        choices[.anime] = ContentLanguageChoice(audio: .original, subtitles: .off)
        ContentLanguages.invalidate()
        eq(AudioLanguagePreference.current, "ja", "VO: the ranking favours Japanese releases")
        eq(AudioLanguagePreference.current(forTitle: live, isShow: false), nil, "another title keeps the profile's")
        eq(AudioLanguagePreference.current(forTitle: anime, isShow: false), "ja", "by id too")
        eq(PlaybackLanguagePreferences.preferredAudioLanguageCode, "ja", "the players pick the Japanese track")
        check(PlaybackLanguagePreferences.subtitleOverride(plan: ContentLanguages.focusedPlan) == .some(nil), "Off: no subtitles")
        eq(PlaybackLanguagePreferences.preferredSubtitleLanguageCode(whileHearing: "jpn"), nil, "Off while hearing Japanese")
        eq(PlaybackLanguagePreferences.preferredSubtitleLanguageCode, nil, "Off without knowing the audio")

        choices[.anime] = ContentLanguageChoice(audio: .language("fr"), subtitles: .language("fr"))
        ContentLanguages.invalidate()
        eq(AudioLanguagePreference.current, "fr", "a language chosen for anime")
        eq(PlaybackLanguagePreferences.preferredSubtitleLanguageCode(whileHearing: "fre"), "fr",
           "a chosen subtitle language shows even in the language heard")

        // The plan follows a late origin: unknown at first, then known.
        let late = "tt9999999"
        choices[.cartoon] = ContentLanguageChoice(audio: .original)
        ContentLanguages.focus(on: ContentLanguages.Title(imdbID: late, isShow: true, name: "Bluey", genres: ["Animation"]))
        eq(ContentLanguages.focusedPlan?.type, .cartoon, "the model's genres meanwhile")
        eq(ContentLanguages.focusedPlan?.audioReason, .originalUnknown, "VO unknown yet")
        origins.note(TitleOrigin(tvmaze: tvmaze("Animation", "English")), for: late)
        eq(ContentLanguages.focusedPlan?.audio, "en", "the origin arrived: VO English")

        // A player's title stays what the players read when another page opens (a second Mac
        // window); the page's ranking follows the page.
        choices[.movie] = ContentLanguageChoice(audio: .language("en"), subtitles: .language("fr"))
        ContentLanguages.invalidate()
        ContentLanguages.beginPlaying(ContentLanguages.Title(imdbID: anime, isShow: false, name: "Spirited Away"))
        ContentLanguages.focus(on: ContentLanguages.Title(imdbID: live, isShow: false, name: "Inception"))
        eq(ContentLanguages.playingPlan?.imdbID, anime, "the player keeps its title")
        eq(PlaybackLanguagePreferences.preferredAudioLanguageCode, "fr", "the player's audio is still anime's")
        eq(AudioLanguagePreference.playing, "fr", "a lighter release during playback: anime's language")
        eq(AudioLanguagePreference.current, "en", "the page's ranking: the page's title")
        ContentLanguages.beginPlaying(ContentLanguages.Title(imdbID: live, isShow: false, name: "Inception"))
        eq(PlaybackLanguagePreferences.preferredAudioLanguageCode, "en", "the next player: its own title")
        ContentLanguages.beginPlaying(nil)
        check(ContentLanguages.playingPlan == nil, "a title without an id plays Automatic")

        // The tests' override still wins.
        AudioLanguagePreference.override = .some("de")
        eq(AudioLanguagePreference.current, "de", "the override first")
        AudioLanguagePreference.override = nil
        ContentLanguages.clearFocus()
        eq(AudioLanguagePreference.current, nil, "no focus again")
    }

    func testUnknownOriginalIsLoggedOnceAndNothingIsAskedWhileAutomatic() {
        let unknown = "tt8888888"
        check(!ContentLanguages.isInUse, "all Automatic: not in use")
        let asked = expectation(description: "ensureOrigin answers")
        ContentLanguages.ensureOrigin(of: ContentLanguages.Title(imdbID: unknown, isShow: false, name: "x")) { changed in
            XCTAssertFalse(changed, "nothing asked while Automatic")
            asked.fulfill()
        }
        wait(for: [asked], timeout: 5)
        check(origins.origin(for: unknown) == nil, "nothing learnt either")

        choices[.movie] = ContentLanguageChoice(audio: .original)
        ContentLanguages.invalidate()
        check(ContentLanguages.isInUse, "a choice made: in use")
        eq(ContentLanguages.audioOverride(forTitle: unknown, isShow: false), nil, "VO unknown: the ranking stays Automatic")
        check(ContentLanguages.loggedUnknownOriginalIDs.contains(unknown), "and the log says why")
    }

    func testTMDBEntriesNoteTheOrigin() {
        let id = "tt7777777"
        _ = HomeParse.tmdbEntry(["imdb_id": id, "name": "Frieren", "original_language": "ja",
                                 "genre_ids": [16, 10759], "origin_country": ["JP"]], kind: .show)
        let noted = TitleOriginStore.shared.origin(for: id)
        eq(noted?.originalLanguage, "ja", "TMDB's original language")
        eq(noted?.languageSource, .tmdb, "from TMDB")
        eq(ContentClassifier.classify(noted), .anime, "TMDB's Animation + Japan is anime")
    }

    func testPlayerHelpersAndLogLine() {
        var chosen = ContentLanguageChoices.automatic
        let anime = TitleOrigin(isAnimation: true, animationSource: .tvmaze, originalLanguage: "ja", languageSource: .tvmaze)
        let automatic = TitleLanguagePlan(imdbID: "tt1", choices: chosen, origin: anime)
        eq(PlaybackLanguagePreferences.audioCode(plan: automatic, automatic: "fr"), "fr", "Automatic: the profile's language")
        eq(PlaybackLanguagePreferences.audioCode(plan: nil, automatic: nil), nil, "no title, no language")
        check(PlaybackLanguagePreferences.subtitleOverride(plan: automatic) == nil, "Automatic subtitles: no override")
        eq(PlaybackLanguagePreferences.planDescription(automatic, name: "Frieren", automaticAudio: "fr", automaticSubtitles: nil),
           "[Languages] Frieren: anime → audio fr (automatic), subtitles none (automatic)", "the automatic line")

        chosen[.anime] = ContentLanguageChoice(audio: .original, subtitles: .language("fr"))
        let vo = TitleLanguagePlan(imdbID: "tt1", choices: chosen, origin: anime)
        eq(PlaybackLanguagePreferences.audioCode(plan: vo, automatic: "fr"), "ja", "VO wins over the learnt language")
        check(PlaybackLanguagePreferences.subtitleOverride(plan: vo) == .some("fr"), "French subtitles")
        eq(PlaybackLanguagePreferences.planDescription(vo, name: "Frieren", automaticAudio: "fr", automaticSubtitles: nil),
           "[Languages] Frieren: anime → audio ja (original version, from tvmaze), subtitles fr (chosen)", "the VO line")

        chosen[.movie] = ContentLanguageChoice(audio: .original, subtitles: .off)
        let unknown = TitleLanguagePlan(imdbID: "tt2", choices: chosen, origin: nil)
        eq(PlaybackLanguagePreferences.planDescription(unknown, name: "Inception", automaticAudio: nil, automaticSubtitles: "fr"),
           "[Languages] Inception: movie → audio unchanged (original version unknown → automatic), subtitles off (chosen)",
           "the unknown VO line")
    }

    // MARK: - A preferred audio language the file lacks: the original version

    /// The audio tracks of « The Super Mario Galaxy Movie (2026) 2160p … iTA EnG AC3 … MIRCrew » as
    /// each route lists them (device log of 2026-11-28): the remux renditions (tag, name), VLC's.
    private let mirCrewRemux: [[String?]] = [["it", "Italien — AC3 5.1 iTA · AC-3 5.1"], ["en", "Anglais — AC3 5.1 EnG · AC-3 5.1"]]
    private let mirCrewVLC: [[String?]] = [[nil, "Track 0 - [Italian]"], [nil, "Track 1 - [English]"]]
    /// A French release of the same kind: the French track is there.
    private let frenchRelease: [[String?]] = [["fre", "Français — E-AC3 5.1 VFF"], ["eng", "English — E-AC3 5.1"]]

    /// The plan of an American cartoon whose type asks French audio: its original language is English.
    private func cartoonPlan(knownOrigin: Bool = true) -> TitleLanguagePlan {
        var chosen = ContentLanguageChoices.automatic
        chosen[.cartoon] = ContentLanguageChoice(audio: .language("fr"))
        let mario = origin(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure", "Comedy"], "United States, Japan")),
                           TitleOrigin(yts: yts("en", genres: ["Animation"])))
        let unknown = TitleOrigin(isAnimation: true, animationSource: .genres)
        return TitleLanguagePlan(imdbID: "tt28650488", choices: chosen, origin: knownOrigin ? mario : unknown,
                                 forcedType: .cartoon)
    }

    func testAudioMissingFromTheFilePlaysTheOriginalVersion() {
        typealias P = PlaybackLanguagePreferences
        let plan = cartoonPlan()
        eq(plan.type, .cartoon, "a cartoon")
        let preferred = P.audioCode(plan: plan, automatic: nil)
        eq(preferred, "fr", "French chosen for cartoons")
        eq(plan.originalLanguage, "en", "its original version is English")

        // Italian + English, no French: English (the original version), not the file's Italian default.
        let remux = P.audioPick(preferred: preferred, original: plan.originalLanguage, tracks: mirCrewRemux)
        eq(remux, .original("en", missing: "fr"), "the remux renditions: the original version")
        eq(remux.code, "en", "English selected")
        eq(remux.missing, "fr", "French is what the file lacks")
        eq(P.audioPick(preferred: preferred, original: plan.originalLanguage, tracks: mirCrewVLC), .original("en", missing: "fr"),
           "VLC's track names too")

        // The French track is there: French, as before.
        let french = P.audioPick(preferred: preferred, original: plan.originalLanguage, tracks: frenchRelease)
        eq(french, .preferred("fr"), "French present: French")
        eq(french.missing, nil, "nothing missing")

        // Original version unknown: today's behaviour, the file's default.
        let unknown = cartoonPlan(knownOrigin: false)
        eq(unknown.originalLanguage, nil, "no original language known")
        eq(P.audioPick(preferred: P.audioCode(plan: unknown, automatic: nil), original: unknown.originalLanguage,
                       tracks: mirCrewRemux), .fileDefault, "original unknown: the file's default")
        // The original version is not in the file either, or is the language asked for.
        eq(P.audioPick(preferred: "fr", original: "ja", tracks: mirCrewRemux), .fileDefault, "no Japanese either")
        eq(P.audioPick(preferred: "ja", original: "ja", tracks: mirCrewRemux), .fileDefault, "VO asked, VO missing")
        eq(P.audioPick(preferred: nil, original: "en", tracks: mirCrewRemux), .fileDefault, "no preferred language: as before")
        eq(P.audioPick(preferred: "fr", original: "en", tracks: [["en", "Anglais — AC3 5.1"]]), .original("en", missing: "fr"),
           "a single track counts too (the log)")
        // A track that says no language may be the French one: the file's default.
        eq(P.audioPick(preferred: "fr", original: "en", tracks: [[nil, "Track 0"], [nil, "Track 1 - [English]"]]), .fileDefault,
           "VLC: an untagged track")
        eq(P.audioPick(preferred: "fr", original: "en", tracks: [["und", nil, nil, "Unknown language"], ["en", nil, nil, "English"]]),
           .fileDefault, "an MP4 track in « und »")
        eq(P.audioPick(preferred: "fr", original: "en", tracks: [[nil, "Track 0 - [VFF]"], [nil, "Track 1 - [English]"]]),
           .preferred("fr"), "named « VFF »: French")
        eq(P.languageCode(inTrackName: "AC3 5.1 iTA"), "it", "a release group's name")
        eq(P.languageCode(inTrackName: "Track 1"), nil, "VLC's name for an untagged track")
        for name in ["und", "Unknown language", "Undetermined"] {
            eq(P.languageCode(inTrackName: name), nil, "« \(name) » says no language")
        }

        // What the remux asks for, in order.
        eq(P.audioLanguageCodes(preferred: "fr", original: "en"), ["fr", "en"], "preferred, then the original")
        eq(P.audioLanguageCodes(preferred: "fr", original: nil), ["fr"], "original unknown: as before")
        eq(P.audioLanguageCodes(preferred: "en", original: "eng"), ["en"], "the same language once")
        eq(P.audioLanguageCodes(preferred: nil, original: "en"), [], "nothing preferred: the file's default")

        eq(P.audioFallbackLine(name: "The Super Mario Galaxy Movie", missing: "fr", original: "en"),
           "[Languages] The Super Mario Galaxy Movie: audio fr not in this file → original en", "the log line")
    }

    func testRemuxDefaultAudioFollowsTheOriginalVersion() {
        typealias R = MKVToHLSRemuxSession
        typealias C = R.DefaultAudioCandidate
        // The MIRCrew file: Italian flagged default, English; both AC-3 5.1.
        let tracks = [C(language: "it", flagDefault: true, quality: 136), C(language: "en", flagDefault: false, quality: 136)]
        eq(R.defaultAudio(tracks: tracks, preferred: ["fr", "en"]), R.DefaultAudio(index: 1, heard: "en", missing: "fr"),
           "French missing: the English original is DEFAULT, and the remux knows French is missing")
        eq(R.defaultAudio(tracks: tracks, preferred: ["fr"]), R.DefaultAudio(index: 0, heard: "it", missing: nil),
           "original unknown: the file's default, as before")
        eq(R.defaultAudio(tracks: tracks, preferred: []).index, 0, "nothing preferred: the file's default")
        let withFrench = tracks + [C(language: "fr", quality: 136), C(language: "fr", isSecondary: true, quality: 150)]
        eq(R.defaultAudio(tracks: withFrench, preferred: ["fr", "en"]), R.DefaultAudio(index: 2, heard: "fr", missing: nil),
           "French present: French, never its commentary")

        // Matroska reads a track without a Language element as "eng".
        let untaggedFrench = C(language: "en", languageIsSet: false, flagDefault: true, quality: 136)
        let english = C(language: "en", flagDefault: false, quality: 200)
        eq(R.defaultAudio(tracks: [untaggedFrench, english], preferred: ["fr", "en"]), R.DefaultAudio(index: 0, heard: nil, missing: nil),
           "an untagged track may be the French one: the flagged default, nothing assumed missing, the audio heard unknown")
        var vff = untaggedFrench
        vff.nameLanguage = "fr"
        vff.flagDefault = false
        var flaggedEnglish = english
        flaggedEnglish.flagDefault = true
        eq(R.defaultAudio(tracks: [vff, flaggedEnglish], preferred: ["fr", "en"]), R.DefaultAudio(index: 0, heard: "fr", missing: nil),
           "an untagged track named « VFF » is French")
        eq(R.defaultAudio(tracks: [vff, flaggedEnglish], preferred: ["en"]).index, 1, "and not the English one")
        eq(R.defaultAudio(tracks: [untaggedFrench, english], preferred: ["en"]).index, 1,
           "the first preferred language still reads the implicit « eng » (as before), the best quality first")
        eq(R.defaultAudio(tracks: [C(language: "it", flagDefault: true), C(language: "en", languageIsSet: false, nameLanguage: "en")],
                          preferred: ["fr", "en"]), R.DefaultAudio(index: 1, heard: "en", missing: "fr"),
           "an untagged track whose name says English counts as the original version")
    }

    func testSubtitlesFollowTheAudioTheRemuxPlays() {
        typealias Rule = PlaybackLanguagePreferences.SubtitleRule
        // Subtitles Automatic, French learnt: shown over the English the remux now plays — not
        // over the French it used to assume.
        let learnt = Rule(override: nil, stored: nil, learned: "fr")
        eq(learnt.code(whileHearing: "en"), "fr", "French subtitles over the English original")
        eq(learnt.code(whileHearing: "fr"), nil, "what assuming French audio gave: none")
        // No subtitle default for the missing audio language: nothing learnt, nothing shown.
        let nothing = Rule(override: nil, stored: nil, learned: nil)
        eq(nothing.code(whileHearing: "en"), nil, "nothing learnt or chosen: none, as before")
        eq(Rule(override: .some(nil), stored: nil, learned: "fr").code(whileHearing: "en"), nil, "« Off » chosen for the type")
        eq(Rule(override: .some("fr"), stored: nil, learned: nil).code(whileHearing: "en"), "fr", "French chosen for the type")
        eq(Rule(override: nil, stored: PlaybackLanguagePreferences.noneValue, learned: "fr").code(whileHearing: "en"), nil,
           "« None » in Settings")
        // The players' log line, once per title.
        ContentLanguages.beginPlaying(ContentLanguages.Title(imdbID: "tt28650488", isShow: false, name: "The Super Mario Galaxy Movie"))
        PlaybackLanguagePreferences.clearAudioFallback()
        PlaybackLanguagePreferences.noteAudioPick(.original("en", missing: "fr"))
        PlaybackLanguagePreferences.noteAudioPick(.original("en", missing: "fr"))
        PlaybackLanguagePreferences.clearAudioFallback()
        ContentLanguages.beginPlaying(nil)
    }

    /// The wiring the players use (`RemuxPlayback.followProfileLanguages`, `makeOptions`), then a
    /// session on a file shaped like the MIRCrew release: what the device showed (« Italien …
    /// (défaut) ») becomes English.
    func testRemuxWiringPlaysTheOriginalVersion() throws {
        let id = "tt28650488"
        origins.note(TitleOrigin(cinemeta: cinemeta(["Animation", "Adventure", "Comedy"], "United States")), for: id)
        origins.note(TitleOrigin(yts: yts("en", genres: ["Animation"])), for: id)
        choices[.cartoon] = ContentLanguageChoice(audio: .language("fr"), subtitles: .language("fr"))
        ContentLanguages.invalidate()
        ContentLanguages.beginPlaying(ContentLanguages.Title(imdbID: id, isShow: false, name: "The Super Mario Galaxy Movie"))
        defer { ContentLanguages.beginPlaying(nil) }
        eq(ContentLanguages.playingPlan?.type, .cartoon, "a cartoon")
        eq(PlaybackLanguagePreferences.preferredAudioLanguageCodes, ["fr", "en"], "French, then the English original")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PopcornTimeTests-languages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // What the players set, and the options the session gets.
        let remux = RemuxPlayback(localFile: folder.appendingPathComponent("synthetic.mkv"), streamer: nil)
        remux.followProfileLanguages()
        eq(remux.preferredAudioLanguages, ["fr", "en"], "the players ask for both")
        var options = remux.makeOptions()
        eq(options.preferredAudioLanguages, ["fr", "en"], "the options carry both")
        check(options.subtitleLanguagesWhileHearing != nil, "the subtitles wait for the DEFAULT audio")
        eq(options.trackNameLanguage?("VFF"), "fr", "the track names are read")
        eq(options.subtitleLanguagesWhileHearing?("en"), ["fr"], "French chosen for cartoons")

        func session(_ labels: [SyntheticMatroska.AudioLabel], _ options: MKVToHLSRemuxSession.Options,
                     line: Int = #line) throws -> MKVToHLSRemuxSession? {
            var stream = SyntheticMatroska()
            stream.clusterCount = 12
            stream.secondAudioCodec = .eac3
            stream.audioLabels = labels
            let input = folder.appendingPathComponent("\(UUID().uuidString).mkv")
            try stream.layout().data.write(to: input)
            let made = try MKVToHLSRemuxSession(inputFile: input, outputDirectory: folder.appendingPathComponent(UUID().uuidString),
                                                options: options)
            made.markInputComplete()
            var result = made.prepare(), tries = 0
            while result == .needMoreData, tries < 20 { result = made.prepare(); tries += 1 }
            check(result == .ready, "the synthetic stream is playable natively", "\(result)", line: line)
            return result == .ready ? made : nil
        }
        let mirCrew = [SyntheticMatroska.AudioLabel(language: "ita", name: "AC3 5.1 iTA", flagDefault: true),
                       SyntheticMatroska.AudioLabel(language: "eng", name: "AC3 5.1 EnG", flagDefault: false)]
        if let made = try session(mirCrew, options) {
            eq(made.audioRenditions.map(\.isDefault), [false, true], "English is DEFAULT, not the Italian flagged default")
            eq(made.preferredSubtitleLanguages, ["fr"], "French subtitles over it")
        }
        // Subtitles Automatic with French learnt: decided on the English heard.
        options.subtitleLanguagesWhileHearing = { heard in
            PlaybackLanguagePreferences.SubtitleRule(override: nil, stored: nil, learned: "fr").code(whileHearing: heard).map { [$0] } ?? []
        }
        options.preferredSubtitleLanguages = []
        if let made = try session(mirCrew, options) {
            eq(made.preferredSubtitleLanguages, ["fr"], "learnt French over the English heard")
        }
        // An untagged French track flagged default, the English one tagged: as before the fix.
        let untagged = [SyntheticMatroska.AudioLabel(language: nil, name: nil, flagDefault: true),
                        SyntheticMatroska.AudioLabel(language: "eng", name: "English", flagDefault: false)]
        if let made = try session(untagged, options) {
            eq(made.audioRenditions.map(\.isDefault), [true, false], "the untagged track stays DEFAULT")
            eq(made.preferredSubtitleLanguages, [], "its language unknown: the options' own subtitles (none)")
        }
        // The same named « VFF »: French.
        let vff = [SyntheticMatroska.AudioLabel(language: nil, name: "VFF", flagDefault: false),
                   SyntheticMatroska.AudioLabel(language: "eng", name: "English", flagDefault: true)]
        if let made = try session(vff, options) {
            eq(made.audioRenditions.map(\.isDefault), [true, false], "« VFF » is French: DEFAULT")
            eq(made.preferredSubtitleLanguages, [], "no French subtitles over French audio")
        }
    }

    // MARK: - The launch screen

    func testGateRule() {
        typealias G = LanguagesScreenGate
        check(G.shouldPresent(asked: false, forced: false, launchedFromURL: false, harness: false), "a profile never asked")
        check(!G.shouldPresent(asked: true, forced: false, launchedFromURL: false, harness: false), "answered: never again")
        check(!G.shouldPresent(asked: false, forced: false, launchedFromURL: true, harness: false), "a link launch: not now")
        check(!G.shouldPresent(asked: false, forced: true, launchedFromURL: true, harness: false), "a link even when forced")
        check(!G.shouldPresent(asked: false, forced: false, launchedFromURL: false, harness: true), "never in the UI tests")
        check(G.shouldPresent(asked: true, forced: true, launchedFromURL: false, harness: true), "-PTDebugLanguagesScreen YES forces it")
    }

    @MainActor
    func testGateClaimsOncePerProfile() {
        let id = "claim-\(UUID().uuidString)"
        check(LanguagesScreenGate.claim(profileID: id), "the first window shows it")
        check(!LanguagesScreenGate.claim(profileID: id), "not a second window")
        check(LanguagesScreenGate.claim(profileID: id + "-other"), "another profile has its own")
    }

    func testLaunchQueue() {
        var queue = LanguagesLaunchQueue()
        queue.check(gateSays: true)
        check(!queue.update(blocked: true), "waits while What's New is up")
        check(queue.pending, "still due")
        check(queue.update(blocked: false), "shows once nothing else is up")
        check(queue.isPresented, "shown")
        check(!queue.update(blocked: false), "only once")
        queue.finished()
        check(!queue.isPresented && !queue.pending, "done")
        queue.check(gateSays: true)
        check(!queue.update(blocked: false), "one check per launch")

        var linked = LanguagesLaunchQueue()
        check(!linked.linkOpened(), "a link before: nothing to close")
        linked.check(gateSays: true)
        check(!linked.update(blocked: false), "a link launch never shows it")

        var late = LanguagesLaunchQueue()
        late.check(gateSays: true)
        _ = late.update(blocked: false)
        check(late.linkOpened(), "a link closes the screen")
        check(!late.isPresented, "closed")

        var skipped = LanguagesLaunchQueue()
        skipped.check(gateSays: false)
        check(!skipped.update(blocked: false), "nothing due")
    }

    @MainActor
    func testEditorModel() {
        let storage = MemoryLibraryStorage()
        let launch = LanguagesByTypeModel(storage: storage, profileID: "p1", mode: .launchScreen)
        eq(launch.types, [.movie, .cartoon, .anime], "three rows, in order")
        eq(launch.audioOptions.prefix(2).map(\.id), ["auto", "original"], "audio: Automatic, VO first")
        eq(launch.subtitleOptions.prefix(2).map(\.id), ["auto", "off"], "subtitles: Automatic, Off first")
        check(launch.audioOptions.contains { $0.id == "ja" } && launch.subtitleOptions.contains { $0.id == "fr" }, "the picker languages")
        eq(Set(launch.audioOptions.map(\.id)).count, launch.audioOptions.count, "no option twice")
        eq(launch.audioValue(for: .movie), "Automatic", "Automatic shown")
        eq(launch.settingsRowValue, "Automatic", "the Settings row says Automatic")

        launch.setAudioTag("original", for: .movie)
        launch.setSubtitleTag("off", for: .anime)
        launch.subtitleBinding(for: .cartoon).wrappedValue = "fr"
        eq(launch.audioValue(for: .movie), "Original", "VO shown")
        eq(launch.subtitleValue(for: .anime), "Off", "Off shown")
        check(ContentLanguageSettings.choices(in: storage).isAllAutomatic, "the launch screen saves nothing before Continue")
        launch.finish(saving: true)
        eq(ContentLanguageSettings.choices(in: storage)[.movie].audio, .original, "Continue saves")
        eq(ContentLanguageSettings.choices(in: storage)[.cartoon].subtitles, .language("fr"), "the binding's choice saved")
        check(ContentLanguageSettings.wasAsked(in: storage), "and marks the profile asked")

        let laterStorage = MemoryLibraryStorage()
        let later = LanguagesByTypeModel(storage: laterStorage, profileID: "p2", mode: .launchScreen)
        later.setAudioTag("ja", for: .anime)
        later.finish(saving: false)
        check(ContentLanguageSettings.choices(in: laterStorage).isAllAutomatic, "Later keeps everything Automatic")
        check(ContentLanguageSettings.wasAsked(in: laterStorage), "and marks the profile asked")

        let settingsStorage = MemoryLibraryStorage()
        let settings = LanguagesByTypeModel(storage: settingsStorage, profileID: "p3", mode: .settings)
        settings.setAudioTag("ja", for: .anime)
        eq(ContentLanguageSettings.choices(in: settingsStorage)[.anime].audio, .language("ja"), "Settings saves at once")
        check(!ContentLanguageSettings.wasAsked(in: settingsStorage), "Settings doesn't answer the launch screen")
        eq(settings.settingsRowValue, "Anime", "the Settings row names the types chosen")
        settings.setAudioTag("auto", for: .anime)
        check(settingsStorage.object(forKey: ContentLanguageSettings.storageKey) == nil, "back to Automatic: nothing stored")
    }
}
