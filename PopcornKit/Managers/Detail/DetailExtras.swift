import Foundation

/// What a title's page shows under its first screen: related titles, cast
/// and crew. With the user's TMDB key they come from TMDB
/// (`TMDBDetailClient`: recommendations, credits with photos, people
/// whose page can open). Without a key, or when TMDB does not answer or
/// has nothing, from the keyless sources (`OpenMetadata`: YTS, Cinemeta,
/// TVMaze) — or Trakt when a Trakt account is connected, which falls back
/// to the same sources when it fails. A section with nothing stays hidden.
public enum DetailExtras {

    /// Titles to suggest next to `media`, on the main queue. A kids profile:
    /// the titles rated for it, TMDB's as the keyless sources' (a page
    /// asks again when ratings come: `ContentRatingStore.didChangeNotification`).
    public static func related<T: Media>(_ media: T, completion: @escaping ([T]) -> Void) {
        related(media, tmdb: .shared, keyless: keylessRelated, restriction: ContentRestriction.current, completion: completion)
    }

    /// `keyless`: the sources asked without TMDB's answer; `restriction`:
    /// a kids profile's (the tests' own).
    static func related<T: Media>(_ media: T, tmdb: TMDBDetailClient,
                                  keyless: @escaping (T, @escaping ([T]) -> Void) -> Void,
                                  restriction: ContentRestriction? = nil, store: ContentRatingStore = .shared,
                                  wait: TimeInterval = ContentRatingStore.listWait,
                                  completion: @escaping ([T]) -> Void) {
        let completion = DetailMerge.admittingRelated(completion, restriction: restriction, store: store, wait: wait)
        let fallback = { keyless(media, completion) }
        guard tmdb.isAvailable, let kind = kind(of: media) else { return fallback() }
        tmdb.related(imdbId: media.id, kind: kind) { related in
            let titles = (related ?? []).compactMap { $0 as? T }
            titles.isEmpty ? fallback() : completion(titles)
        }
    }

    /// Cast and crew of a movie (`.movies`) or a show (`.shows`).
    public static func people(forMediaOfType type: Trakt.MediaType, id: String,
                              completion: @escaping ([Actor], [Crew]) -> Void) {
        people(forMediaOfType: type, id: id, tmdb: .shared, keyless: keylessPeople, completion: completion)
    }

    /// `keyless`: the sources asked without TMDB's answer (the tests' own).
    static func people(forMediaOfType type: Trakt.MediaType, id: String, tmdb: TMDBDetailClient,
                       keyless: @escaping (Trakt.MediaType, String, @escaping ([Actor], [Crew]) -> Void) -> Void,
                       completion: @escaping ([Actor], [Crew]) -> Void) {
        let fallback = { keyless(type, id, completion) }
        let kind: HomeItem.Kind? = type == .movies ? .movie : type == .shows ? .show : nil
        guard tmdb.isAvailable, let kind else { return fallback() }
        tmdb.people(imdbId: id, kind: kind) { people in
            guard let people, !people.actors.isEmpty || !people.crew.isEmpty else { return fallback() }
            completion(people.actors, people.crew)
        }
    }

    /// Can `person`'s page (their titles) be filled: a TMDB person, or one
    /// with an IMDb id, while TMDB is available. The keyless sources'
    /// people ("cinemeta:…", "tvmaze:…") have no page.
    public static func hasPage(_ person: Person) -> Bool {
        return TMDBDetailClient.shared.canShowCredits(of: person)
    }

    /// The titles of `person`'s page, on the main queue; nil when TMDB did
    /// not answer (the page says so and offers Try Again: `unansweredError`).
    /// A kids profile: the titles rated for it (a page asks again when
    /// ratings come: `ContentRatingStore.didChangeNotification`).
    public static func titles(of person: Person, completion: @escaping ([Media]?) -> Void) {
        titles(of: person, tmdb: .shared, restriction: ContentRestriction.current, completion: completion)
    }

    /// `restriction`: a kids profile's (the tests' own).
    static func titles(of person: Person, tmdb: TMDBDetailClient, restriction: ContentRestriction?,
                       store: ContentRatingStore = .shared, wait: TimeInterval = ContentRatingStore.listWait,
                       completion: @escaping ([Media]?) -> Void) {
        tmdb.credits(of: person, completion: DetailMerge.admittingTitles(completion, restriction: restriction, store: store, wait: wait))
    }

    /// The error domain of a person's page TMDB did not answer for.
    public static let errorDomain = "PopcornTime.PersonPage"

    /// A person's page TMDB did not answer for (no key any more, refused,
    /// offline, TMDB down): the grids' error view says « TMDB isn't
    /// answering », not that the person has no titles.
    public static let unansweredError = NSError(domain: errorDomain, code: 1)

    /// The crew members of a cast row whose page can open (`hasPage`), once
    /// each (their first entry), in their order, with every job of theirs
    /// ("Director, Writer"); then the other directors' names, once each
    /// (the keyless sources' crew: a line under the row on the iPhone).
    public static func crewRow(_ crew: [Crew], hasPage: (Person) -> Bool) -> (members: [(person: Crew, role: String)], otherDirectors: [String]) {
        var order: [String] = []
        var first: [String: Crew] = [:]
        var jobs: [String: [String]] = [:]
        var directors: [String] = []
        for member in crew {
            guard hasPage(member) else {
                if member.roleType == .director, !directors.contains(member.name) { directors.append(member.name) }
                continue
            }
            let key = member.imdbId
            if first[key] == nil { order.append(key); first[key] = member }
            if !member.job.isEmpty, !(jobs[key]?.contains(member.job) ?? false) { jobs[key, default: []].append(member.job) }
        }
        let members = order.compactMap { key in first[key].map { (person: $0, role: (jobs[key] ?? []).joined(separator: ", ")) } }
        return (members, directors)
    }

    /// Without TMDB's answer: a connected Trakt account (which falls back
    /// to the keyless sources when it fails), else the keyless sources.
    private static func keylessRelated<T: Media>(_ media: T, completion: @escaping ([T]) -> Void) {
        guard TraktManager.shared.isSignedIn(), !TraktManager.anonymousAccessRefused else {
            return OpenMetadata.related(media) { related in completion(related.compactMap { $0 as? T }) }
        }
        TraktManager.shared.getRelated(media) { related, _ in completion(related) }
    }

    private static func keylessPeople(_ type: Trakt.MediaType, id: String, completion: @escaping ([Actor], [Crew]) -> Void) {
        guard TraktManager.shared.isSignedIn(), !TraktManager.anonymousAccessRefused else {
            return OpenMetadata.people(forMediaOfType: type, id: id, completion: completion)
        }
        TraktManager.shared.getPeople(forMediaOfType: type, id: id) { actors, crew, _ in completion(actors, crew) }
    }

    private static func kind(of media: Media) -> HomeItem.Kind? {
        if media is Movie { return .movie }
        if media is Show { return .show }
        return nil
    }
}
