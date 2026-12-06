import Foundation
import SwiftUI
import PopcornKit

/// What the grids show and change about the user's library: the watchlist
/// (movies and shows) and the watched movies. Read once into sets when it
/// changes, not once per poster: `WatchlistManager.isAdded` decodes the
/// whole stored list on every call, which a grid of posters cannot afford.
///
/// The local sets are read again on every `.libraryDidChange` (the library
/// posts it after each write: a toggle in this window or another one, a
/// title's page, a player's checkpoint marking a title watched). Trakt is
/// asked only by `reload()` (init, the stack back on the section, the
/// Watchlist page, ⌘R): its answer rewrites the list, which posts the
/// notification — asking it again there would loop. One per window, in the
/// environment.
@MainActor
final class MacLibraryState: ObservableObject {
    @Published private(set) var watchlistMovies: [Movie] = []
    @Published private(set) var watchlistShows: [Show] = []
    /// Ids of every title in the watchlist (movies and shows).
    @Published private(set) var watchlistIDs: Set<String> = []
    /// Ids of the movies marked watched (a show is not watched as a whole:
    /// its episodes are).
    @Published private(set) var watchedMovieIDs: Set<String> = []
    #if DEBUG
    /// `-PTDebugTour lift:<n>` (MacDebugHooks): the poster drawn as under
    /// the pointer. Here because the posters already follow this object.
    @Published var debugLiftedID: String?
    #endif

    private var libraryObserver: NSObjectProtocol?
    private var ratingsObserver: NSObjectProtocol?
    /// The watchlist as stored; a kids profile sees the titles of it rated
    /// for it (`watchlistMovies`, `watchlistShows`).
    private var storedMovies: [Movie] = []
    private var storedShows: [Show] = []

    init() {
        reload()
        libraryObserver = NotificationCenter.default.addObserver(forName: .libraryDidChange, object: Library.shared,
                                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadStored() }
        }
        // A kids profile: the titles shown as their ratings come.
        ratingsObserver = NotificationCenter.default.addObserver(forName: ContentRatingStore.didChangeNotification, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setWatchlist() }
        }
    }

    deinit {
        if let libraryObserver { NotificationCenter.default.removeObserver(libraryObserver) }
        if let ratingsObserver { NotificationCenter.default.removeObserver(ratingsObserver) }
    }

    /// The lists stored on this Mac, without asking Trakt.
    private func reloadStored() {
        setWatchlist(movies: WatchlistManager<Movie>.movie.storedWatchlist(),
                     shows: WatchlistManager<Show>.show.storedWatchlist())
        let watched = Set(WatchedlistManager<Movie>.movie.storedWatched())
        if watched != watchedMovieIDs { watchedMovieIDs = watched }
    }

    /// When `reload()` last asked Trakt.
    private var reloadedAt: Date?

    /// Back on a section's page: `reload()`, at most once a minute. The
    /// local changes already came through `.libraryDidChange`; Trakt's
    /// three lists at every Back cost requests and a redraw for nothing.
    func reloadIfDue(every interval: TimeInterval = 60) {
        if let reloadedAt, Date().timeIntervalSince(reloadedAt) < interval { return }
        reload()
    }

    /// The local lists now; Trakt's when it answers (signed in only).
    func reload() {
        reloadedAt = Date()
        let movies = WatchlistManager<Movie>.movie.getWatchlist { [weak self] updated in
            DispatchQueue.main.async { self?.setWatchlist(movies: updated) }
        }
        let shows = WatchlistManager<Show>.show.getWatchlist { [weak self] updated in
            DispatchQueue.main.async { self?.setWatchlist(shows: updated) }
        }
        setWatchlist(movies: movies, shows: shows)
        let watched = Set(WatchedlistManager<Movie>.movie.getWatched())
        if watched != watchedMovieIDs { watchedMovieIDs = watched }
    }

    func isInWatchlist(_ media: Media) -> Bool {
        watchlistIDs.contains(media.id)
    }

    /// Movies only (false for a show).
    func isWatched(_ media: Media) -> Bool {
        media is Movie && watchedMovieIDs.contains(media.id)
    }

    /// Adds the movie / show to the watchlist, or removes it.
    func toggleWatchlist(_ media: Media) {
        // From what is stored now (not from this copy of it): the list is
        // append-only, adding a title twice would list it twice.
        if var movie = media as? Movie {
            movie.isAddedToWatchlist.toggle()
        } else if var show = media as? Show {
            show.isAddedToWatchlist.toggle()
        } else {
            return
        }
        reload()
    }

    /// Marks the movie watched, or unwatched (which also forgets where it
    /// was stopped: WatchedlistManager.remove).
    func toggleWatched(_ movie: Movie) {
        var movie = movie
        movie.isWatched.toggle()
        reload()
    }

    /// Only what changed is published: unchanged pages don't redraw.
    private func setWatchlist(movies: [Movie]? = nil, shows: [Show]? = nil) {
        if let movies { storedMovies = Self.unique(movies) }
        if let shows { storedShows = Self.unique(shows) }
        let visibleMovies = ContentRestriction.visible(storedMovies)
        if visibleMovies.map(\.id) != watchlistMovies.map(\.id) { watchlistMovies = visibleMovies }
        let visibleShows = ContentRestriction.visible(storedShows)
        if visibleShows.map(\.id) != watchlistShows.map(\.id) { watchlistShows = visibleShows }
        // Every title of the list: a poster's mark says whether it is in it.
        let ids = Set(storedMovies.map(\.id)).union(storedShows.map(\.id))
        if ids != watchlistIDs { watchlistIDs = ids }
    }

    /// One entry per id (the stored list is append-only JSON).
    private static func unique<T: Media>(_ items: [T]) -> [T] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
