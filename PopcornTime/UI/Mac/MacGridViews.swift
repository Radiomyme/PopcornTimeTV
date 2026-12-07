

import Foundation
import SwiftUI
import PopcornKit

// MARK: - Catalogue model (Movies, Shows)

typealias MacMoviesModel = MacCatalogModel<Movie, MovieManager.Filters>
typealias MacShowsModel = MacCatalogModel<Show, ShowManager.Filters>

/// One catalogue grid's state: its filter, genre and streaming service, its
/// pages (`CatalogPager`, PopcornKit: stale answers, repeated titles, the
/// end of the list, refresh) and where it is scrolled. Owned by the window's
/// `MacNavigator`, not by the grid view: the section can go and come back
/// without loading anything again.
@MainActor
final class MacCatalogModel<Item: MacCatalogItem, Filter: Hashable>: ObservableObject {
    /// Loads one page; calls back on any queue. `snapshot` (the first page
    /// of a new list only): the page saved by an earlier load, handed over
    /// before `completion` gets the network's (`PopcornKit.loadMovies(…,
    /// snapshot:completion:)`).
    typealias Loader = (_ page: Int, _ filter: Filter, _ genre: NetworkManager.Genres,
                        _ snapshot: (([Item]) -> Void)?,
                        _ completion: @escaping ([Item]?, NSError?) -> Void) -> Void

    @Published private(set) var pager: CatalogPager<Item> = {
        // A kids profile's pages may come back empty (`isRestricted`).
        var pager = CatalogPager<Item>(id: { $0.id })
        pager.isRestricted = ContentRestriction.current != nil
        return pager
    }() {
        // Where each poster is: worked out again when next asked.
        didSet { positions = nil }
    }
    @Published private(set) var filter: Filter
    @Published private(set) var genre: NetworkManager.Genres = .all
    /// The streaming service whose catalogue the grid pages through (TMDB,
    /// in the user's country); nil: the usual catalogue. The Apple TV's
    /// « Service » filter: Sort and Genre still apply, limited to what the
    /// service's lists can follow (`offeredFilters`, `offeredGenres`).
    @Published private(set) var service: StreamingService?
    /// The poster at the top of the grid (`scrollPosition`): where the
    /// grid opens again when its section comes back. Not published:
    /// scrolling must not redraw the grid.
    var scrolledID: String?
    /// The grid's scroll view identity: a new one for another list (and a
    /// refreshed one), which opens at its top. Clearing `scrolledID` alone
    /// would not scroll: the view keeps its offset, only clamped to the
    /// skeleton's height.
    @Published private(set) var listID = 0
    /// The posters whose cells exist in that scroll view (`onAppear` /
    /// `onDisappear`), and when the last one asks for the next page. Not
    /// published.
    private var cells = LastPosterWatch()
    /// The posters of the rows below the ones drawn, fetched ahead.
    private let prefetch = MacGridPrefetch()
    /// Each poster's place in the list, by id (nil: to work out again).
    private var positions: [String: Int]?

    /// How many posters before the end the next page is asked (the Apple
    /// TV's grids ask 21 ahead): its posters are there before the end is.
    static var ahead: Int { 21 }

    /// The filters offered, in menu order, and their names.
    let filters: [Filter]
    let filterTitle: (Filter) -> String
    /// The genres offered: the ones this catalogue's sources know
    /// (`NetworkManager.Genres.movies` / `.shows`).
    let genres: [NetworkManager.Genres]
    private let load: Loader
    /// The order a filter keeps the whole list in (nil: the source's).
    private let order: (Filter) -> ((Item, Item) -> Bool)?
    /// How the grid pages through a service's catalogue; nil: no « Service » filter.
    let streaming: MacCatalogStreaming<Item, Filter>?
    /// The service's list being shown (a new one for each list).
    private var servicePages: TMDBStreamingClient.GridPages?

    init(filter: Filter, filters: [Filter], filterTitle: @escaping (Filter) -> String, genres: [NetworkManager.Genres],
         order: @escaping (Filter) -> ((Item, Item) -> Bool)? = { _ in nil },
         streaming: MacCatalogStreaming<Item, Filter>? = nil, load: @escaping Loader) {
        self.filter = filter
        self.filters = filters
        self.filterTitle = filterTitle
        self.genres = genres
        self.order = order
        self.streaming = streaming
        self.load = load
    }

    /// The sorts the Sort menu offers: with a service, only the orders its
    /// lists follow (Popular, Top Rated, New).
    var offeredFilters: [Filter] {
        guard service != nil, let streaming else { return filters }
        return filters.filter { streaming.sort($0) != nil }
    }

    /// The genres the Genre menu offers: with a service, those TMDB can
    /// filter its titles on.
    var offeredGenres: [NetworkManager.Genres] {
        guard service != nil, let streaming else { return genres }
        return genres.filter { TMDBStreamingClient.supportsGenre($0.rawValue, kind: streaming.kind) }
    }

    var items: [Item] { pager.items }

    /// The first page, the first time the grid shows.
    func loadIfNeeded() {
        if pager.isIdle { startOver() }
    }

    /// The next page (the grid's last poster appeared).
    func loadMore() {
        if let request = pager.next() { run(request) }
    }

    /// A poster's cell appeared in the scroll view `list` (the `listID` it
    /// was drawn for): the mark (`loadMark`) or the last one asks for the
    /// next page, and the posters of the next rows are fetched ahead —
    /// `columns` across, drawn `pixelWidth` pixels wide.
    func posterAppeared(_ id: String, in list: Int, columns: Int, pixelWidth: CGFloat) {
        if cells.appeared(id, in: list, last: pager.items.last?.id, mark: loadMark) { loadMore() }
        guard list == listID, let index = position(of: id) else { return }
        let items = pager.items
        prefetch.cellAppeared(at: index, count: items.count, columns: columns, pixelWidth: pixelWidth) {
            MacGridPrefetch.posterURL(of: items[$0])
        }
    }

    /// The poster whose cell asks for the next page ahead of the end. None
    /// for a sorted list ("A - Z"): its pages land anywhere in it, and a
    /// title landing on the mark under the eyes would ask page after page
    /// (`LastPosterWatch`); its last poster asks.
    private var loadMark: String? {
        guard order(filter) == nil else { return nil }
        return LastPosterWatch.mark(in: pager.items.lazy.map(\.id), ahead: Self.ahead)
    }

    private func position(of id: String) -> Int? {
        if let positions { return positions[id] }
        var found: [String: Int] = [:]
        for (index, item) in pager.items.enumerated() where found[item.id] == nil { found[item.id] = index }
        positions = found
        return found[id]
    }

    func posterDisappeared(_ id: String, in list: Int) {
        cells.disappeared(id, in: list)
    }

    /// After an answer: a last poster whose cell was already there (the
    /// network's first page in place of the saved one with the same titles,
    /// an A–Z page that left the last title in place) gets no new
    /// `onAppear`: the next page is asked now — a few times in a row at
    /// most (`LastPosterWatch`: an A–Z list went on to the end of the
    /// catalogue, page after page, while its last poster stayed on screen).
    private func loadMoreIfLastIsShown() {
        if cells.answered(last: pager.items.last?.id, mark: loadMark) { loadMore() }
    }

    /// Try Again: what failed, again — the page that is missing, or the
    /// refresh (the posters stay, as for ⌘R).
    func retry() {
        if let request = pager.retry() { run(request) }
    }

    /// ⌘R: the list from its first page. The posters stay until it lands;
    /// with nothing on screen to keep, the pager makes it a plain first load.
    func refresh() {
        guard !pager.isRefreshing else { return }
        // An explicit refresh: the first pages PopcornKit keeps on disk are
        // asked to the network again, however recent.
        PopcornKit.refreshCatalogs()
        run(pager.refresh())
    }

    /// The current filter and genre from their first page: the list
    /// empties, a page still on its way is dropped when it lands. A genre
    /// is filtered by the source page by page (the Top 100): an empty page
    /// is then not the end of the list. A service's list is TMDB's, its
    /// genre filtered by TMDB (`TMDBStreamingClient.GridPages`).
    private func startOver() {
        servicePages = service.flatMap { service in
            streaming.map { streaming in
                TMDBStreamingClient.GridPages(service: service.id, kind: streaming.kind, region: HomeSettings().streamingRegion,
                                              sort: streaming.sort(filter) ?? .popular, genre: genre == .all ? nil : genre.rawValue)
            }
        }
        run(pager.reset(filtered: servicePages == nil && genre != .all))
    }

    func setFilter(_ newFilter: Filter) {
        show(filter: newFilter, genre: genre)
    }

    func setGenre(_ newGenre: NetworkManager.Genres) {
        show(filter: filter, genre: newGenre)
    }

    /// Another list: emptied, back to the top, its first page asked for.
    /// A sort or genre a service's lists cannot follow (a Home shelf's
    /// « See All » on Trending) shows the usual catalogue.
    func show(filter newFilter: Filter, genre newGenre: NetworkManager.Genres) {
        guard newFilter != filter || newGenre != genre else { return loadIfNeeded() }
        filter = newFilter
        genre = newGenre
        if service != nil, !offeredFilters.contains(newFilter) || !offeredGenres.contains(newGenre) { service = nil }
        backToTop()
        startOver()
    }

    /// A service picked in the Service menu (nil: All Services). A sort or
    /// a genre its lists cannot follow goes back to Popular or All, as on
    /// the Apple TV.
    func setService(_ newService: StreamingService?) {
        guard newService?.id != service?.id else { return loadIfNeeded() }
        service = newService
        if newService != nil, let streaming {
            if streaming.sort(filter) == nil { filter = streaming.fallback }
            if !offeredGenres.contains(genre) { genre = .all }
        }
        backToTop()
        startOver()
    }

    /// A new scroll view, at its top: none of its cells exists yet, and
    /// those of the one it replaces no longer count (a refreshed list asked
    /// for its second page at once when the end of the first was on screen
    /// before the refresh).
    private func backToTop() {
        scrolledID = nil
        listID += 1
        cells.start(list: listID)
        prefetch.reset()
    }

    #if DEBUG
    /// `-PTDebugTour scroll:<n>`: the n-th poster at the top of the grid.
    func debugScroll(toIndex index: Int) {
        guard pager.items.indices.contains(index) else { return }
        scrolledID = pager.items[index].id
        // `scrolledID` is not published: the grid reads it again now.
        objectWillChange.send()
    }

    /// `-PTDebugTour fail | failmore | empty`: a made-up answer to the next
    /// page (after emptying the list when `fromStart`), to show the states
    /// a healthy network never does.
    func debugAnswer(_ result: Result<[Item], NSError>, fromStart: Bool) {
        if let request = fromStart ? pager.reset() : pager.next() { pager.receive(result, for: request) }
    }
    #endif

    private func run(_ request: CatalogPager<Item>.Request) {
        if let servicePages, let streaming { return runService(request, pages: servicePages, streaming: streaming) }
        let filter = self.filter
        // The first page of a new list: the one saved by an earlier load at
        // once (a launch paints the grid without waiting), then the
        // network's in its place. Not for a refresh: its list stays.
        let saved: (([Item]) -> Void)? = request.page == 1 && !request.isRefresh ? { [weak self] items in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pager.receiveSnapshot(items, for: request, arrange: self.arrangement(for: filter))
            }
        } : nil
        load(request.page, filter, genre, saved) { [weak self] items, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let result: Result<[Item], NSError>
                if let error { result = .failure(error) } else { result = .success(items ?? []) }
                // A page of titles already listed adds no poster: nothing
                // would ever scroll into view to ask for the next one.
                switch self.pager.receive(result, for: request, order: self.order(filter)) {
                case .continueWith(let next):
                    self.run(next)
                case .applied:
                    // A refreshed list opens at its top, as another list does.
                    if request.isRefresh, case .success(let page) = result, !page.isEmpty { self.backToTop() }
                    self.loadMoreIfLastIsShown()
                case .stale:
                    break
                }
            }
        }
    }

    /// A page of the service's list (no saved first page: TMDB's lists are
    /// not kept on disk).
    private func runService(_ request: CatalogPager<Item>.Request, pages: TMDBStreamingClient.GridPages,
                            streaming: MacCatalogStreaming<Item, Filter>) {
        pages.load(page: request.page) { [weak self] cards in
            // Main queue.
            guard let self, pages === self.servicePages else { return }
            let result: Result<[Item], NSError>
            if let cards {
                result = .success(cards.compactMap(streaming.item))
            } else {
                let message = TMDBStreamingClient.shared.isKeyRefused ? "Grid.Service.Refused.Mac" : "Grid.Service.Unavailable"
                result = .failure(NSError(domain: "TMDB", code: -1, userInfo: [NSLocalizedDescriptionKey: message.localized]))
            }
            switch self.pager.receive(result, for: request) {
            case .continueWith(let next):
                self.run(next)
            case .applied:
                if request.isRefresh, case .success(let page) = result, !page.isEmpty { self.backToTop() }
                self.loadMoreIfLastIsShown()
            case .stale:
                break
            }
        }
    }

    private func arrangement(for filter: Filter) -> (([Item]) -> [Item])? {
        order(filter).map { areInOrder in { (items: [Item]) in items.sorted(by: areInOrder) } }
    }
}

extension MacCatalogModel where Item == Movie, Filter == MovieManager.Filters {
    static func movies(filter: MovieManager.Filters = .trending) -> MacMoviesModel {
        MacMoviesModel(filter: filter, filters: MovieManager.Filters.array, filterTitle: { $0.string },
                       genres: NetworkManager.Genres.movies,
                       streaming: MacCatalogStreaming(kind: .movie, sort: \.streamingSort, fallback: .popularity,
                                                      item: \.movie)) { page, filter, genre, snapshot, completion in
            if let snapshot {
                PopcornKit.loadMovies(page, filterBy: filter, genre: genre, snapshot: snapshot, completion: completion)
            } else {
                PopcornKit.loadMovies(page, filterBy: filter, genre: genre, completion: completion)
            }
        }
    }
}

extension MacCatalogModel where Item == Show, Filter == ShowManager.Filters {
    static func shows(filter: ShowManager.Filters = .trending) -> MacShowsModel {
        MacShowsModel(filter: filter, filters: ShowManager.Filters.array, filterTitle: { $0.string },
                      genres: NetworkManager.Genres.shows,
                      order: { filter -> ((Show, Show) -> Bool)? in
                          // "A - Z": each page is an unordered batch, the list is kept sorted.
                          guard filter == .name else { return nil }
                          return { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                      },
                      streaming: MacCatalogStreaming(kind: .show, sort: \.streamingSort, fallback: .popularity,
                                                     item: \.show)) { page, filter, genre, snapshot, completion in
            if let snapshot {
                PopcornKit.loadShows(page, filterBy: filter, genre: genre, snapshot: snapshot, completion: completion)
            } else {
                PopcornKit.loadShows(page, filterBy: filter, genre: genre, completion: completion)
            }
        }
    }
}

/// What a grid needs for its « Service » filter: the kind of its titles on
/// TMDB, the service order each of its sorts means (nil: one TMDB's lists
/// cannot follow), the sort a service falls back to, and its titles from
/// TMDB's cards.
struct MacCatalogStreaming<Item, Filter> {
    let kind: HomeItem.Kind
    let sort: (Filter) -> StreamingSort?
    let fallback: Filter
    let item: (HomeItem) -> Item?
}

// MARK: - Catalogue grid

/// The Movies / Shows page: posters by pages on the Home's black and its
/// grid, the sort and genre menus and Refresh in the toolbar.
///
/// Once shown, the page stays alive under the other sections, hidden
/// (`isShown` false; `MacRootView`), as the Home does: coming back to it
/// redraws nothing — its posters are still there. Hidden, it has no
/// toolbar and leaves the bar's title alone; the window's title is set
/// by `MacRootView` for the section on screen.
struct MacCatalogGridView<Item: MacCatalogItem, Filter: Hashable>: View {
    @ObservedObject var model: MacCatalogModel<Item, Filter>
    let title: Text
    /// Symbol of the "No results" state.
    let systemImage: String
    /// The section on screen is this page's.
    var isShown = true

    @State private var width = MacPosterGrid.defaultWidth
    /// Bumped when the page is shown again: its posters' cards are made
    /// again (`MacPosterLink.revision`), with the facts the Home recorded
    /// while it was hidden — as when the page was made anew each time.
    @State private var cardsRevision = 0
    @Environment(\.displayScale) private var displayScale

    /// The services the Service menu offers (Settings › Streaming: none
    /// without a TMDB key). Read from the Streaming pane's store, so that a
    /// key or a service changed there redraws the menu.
    private var services: [StreamingService] {
        let store = MacStreamingSettings.store
        _ = (store.chosenServices, store.keyState)
        return HomeSettings().streamingShelves
    }

    var body: some View {
        let pager = model.pager
        let grid = MacPosterGrid(width: width)
        let services = self.services
        // The scroll view the cells below are made for: what they report
        // after another one took its place is not about the new list.
        let list = model.listID
        let columns = grid.columnCount, pixelWidth = (grid.cellWidth * displayScale).rounded(.up)
        // A container of its own, not a Group: before the first load the
        // status draws nothing, and modifiers on nothing (`task`, the
        // toolbar) would never take effect.
        ZStack {
            if pager.items.isEmpty && !pager.isLoading {
                // Nothing to scroll: the status takes the page (as an
                // overlay of an empty scroll view it is given no height).
                MacGridStatus(error: pager.error, isEnded: !pager.hasMore, systemImage: systemImage) { model.retry() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    MacPageTitle(title: title, sideInset: grid.sideInset)
                    if pager.items.isEmpty {
                        MacPosterSkeleton(grid: grid)
                    } else {
                        LazyVGrid(columns: grid.columns, alignment: .leading, spacing: MacPosterGrid.rowSpacing) {
                            ForEach(pager.items, id: \.id) { item in
                                MacPosterLink(item: item, size: grid.cellSize, revision: cardsRevision)
                                    .onAppear { model.posterAppeared(item.id, in: list, columns: columns, pixelWidth: pixelWidth) }
                                    .onDisappear { model.posterDisappeared(item.id, in: list) }
                            }
                        }
                        .scrollTargetLayout()
                        // No badge hidden in a catalogue grid (no shelf): set so no
                        // ancestor's set is inherited, without building cards for it.
                        .environment(\.homeHiddenBadges, [])
                        .macGridKeysSection(ids: pager.items.map(\.id), columns: grid.columnCount) { [items = pager.items] id in
                            items.first { $0.id == id }
                        }
                        .padding(.horizontal, grid.sideInset)
                        .padding(.top, 14)
                        .padding(.bottom, 28)
                        MacGridFooter(isLoading: pager.isLoading && !pager.isRefreshing, error: pager.error) { model.retry() }
                    }
                }
                // Where the grid was when its section was left (the model
                // outlives the view): the row of that poster is at the top again.
                .scrollPosition(id: Binding(get: { model.scrolledID }, set: { model.scrolledID = $0 }), anchor: .top)
                .id(list)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .macGridWidth($width)
        // ← → ↑ ↓, Return, Space, Escape on the posters, as on the Home.
        .modifier(MacGridKeyboard(isShown: isShown))
        .macPageBackground()
        .modifier(MacNoBarTitle(isShown: isShown))
        .toolbar {
            if isShown {
            ToolbarItemGroup {
                // Only with services to offer (a TMDB key, services chosen).
                // "Service: All" / "Genre: All", as on the Apple TV: two bare
                // "All" menus side by side could not be told apart.
                if model.streaming != nil, !services.isEmpty {
                    MacToolbarChoice(label: "Settings.StreamingServices",
                                     current: String(format: "Service: %@".localized, model.service?.name ?? "All".localized),
                                     options: [(nil, "All".localized)] + services.map { ($0.id, $0.name) },
                                     selection: model.service?.id) { id in
                        model.setService(services.first { $0.id == id })
                    }
                }
                MacToolbarChoice(label: "Filter", current: model.filterTitle(model.filter),
                                 options: model.offeredFilters.map { ($0, model.filterTitle($0)) },
                                 selection: model.filter) { model.setFilter($0) }
                MacToolbarChoice(label: "Genre", current: String(format: "Genre: %@".localized, model.genre.string),
                                 options: model.offeredGenres.map { ($0, $0.string) },
                                 selection: model.genre) { model.setGenre($0) }
                if pager.isRefreshing {
                    // In the button's place while the new first page loads.
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28)
                } else {
                    Button {
                        model.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help(Text("Refresh"))
                }
            }
            }
        }
        .task { model.loadIfNeeded() }
        // A service no longer offered (the key removed, the service
        // unchecked in Settings): the usual catalogue.
        .onChange(of: services.map(\.id), initial: true) { _, offered in
            if let service = model.service, !offered.contains(service.id) { model.setService(nil) }
        }
        // Shown again: what the page did at each appearance when it was made
        // anew (a list that failed or was never loaded starts over).
        .onChange(of: isShown) { _, shown in
            guard shown else { return }
            cardsRevision &+= 1
            model.loadIfNeeded()
        }
    }
}

/// The posters of the rows below the ones a grid draws, fetched ahead
/// (PopcornKit's `ArtworkPrefetcher`, the Home's shelves' too) at the size
/// they are drawn: a flick through the grid finds them decoded instead of
/// grey placeholders fading in. One per grid; each poster is asked once.
@MainActor
final class MacGridPrefetch {
    /// Rows fetched below the row of the cell that appeared.
    static let rows = 3

    private let prefetcher = ArtworkPrefetcher()
    /// The last place asked for in this list.
    private var through = -1

    /// Another list (another sort, a refresh back at its top): what was on
    /// its way for the old one stops.
    func reset() {
        prefetcher.cancel()
        through = -1
    }

    /// The cell at `index` of a list of `count` posters appeared, in a grid
    /// `columns` across whose posters are `pixelWidth` pixels wide: the
    /// posters of the `rows` rows below its own are asked (`url` of each place).
    func cellAppeared(at index: Int, count: Int, columns: Int, pixelWidth: CGFloat, url: (Int) -> URL?) {
        let rowEnd = (index / max(columns, 1) + 1) * max(columns, 1)
        let end = min(count, rowEnd + Self.rows * max(columns, 1))
        let start = max(rowEnd, through + 1)
        guard start < end, pixelWidth > 0 else { return }
        through = end - 1
        prefetcher.prefetch(urls: (start..<end).compactMap(url), width: pixelWidth)
    }

    /// The poster a grid's card draws first (`MacGridCard`).
    static func posterURL(of media: Media) -> URL? {
        (media.smallCoverImage ?? media.mediumCoverImage).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}

/// A sort or genre of a grid, in the toolbar: what is chosen, in white
/// semibold, its chevron right after it (not a pale menu with its
/// indicator far off), the choices in a menu with a tick.
struct MacToolbarChoice<Value: Hashable>: View {
    let label: LocalizedStringKey
    let current: String
    let options: [(Value, String)]
    let selection: Value
    let choose: (Value) -> Void

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { option in
                Button {
                    choose(option.0)
                } label: {
                    if option.0 == selection {
                        Label(option.1, systemImage: "checkmark")
                    } else {
                        Text(verbatim: option.1)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: current)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(GlassPalette.primaryText)
            .padding(.horizontal, 6)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: current))
        .help(Text(label))
    }
}

// MARK: - Grid status

/// Load errors of the grids: The Pirate Bay's Top 100 (`PirateBayTop100`)
/// gets its own title and a hint, as the site is blocked on some networks.
enum MacGridError {
    static func title(for error: NSError) -> String {
        return error.domain == PirateBayTop100.errorDomain ? "Top 100 Unavailable".localized : "Error".localized
    }

    static func message(for error: NSError) -> String {
        return PirateBayTop100.message(for: error)
    }
}

/// An empty grid that is not loading: the load error with Try Again, or
/// "No results" for a list that came back empty (the Top 100 filtered by
/// a genre none of its titles has, say). An empty page for a grid not
/// asked for yet.
struct MacGridStatus: View {
    let error: NSError?
    /// The list is complete (and empty).
    let isEnded: Bool
    let systemImage: String
    let retry: () -> Void

    var body: some View {
        if let error {
            ContentUnavailableView {
                Label { Text(verbatim: MacGridError.title(for: error)) } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
            } description: {
                Text(verbatim: MacGridError.message(for: error))
            } actions: {
                Button("Try Again", action: retry)
                    .keyboardShortcut(.defaultAction)
            }
        } else if isEnded {
            ContentUnavailableView {
                Label { Text("No results") } icon: { Image(systemName: systemImage) }
            }
        } else {
            Color.clear
        }
    }
}

/// Under the posters: the next page loading, or the error of a page (or of
/// a refresh) that failed, with Try Again — the posters stay.
struct MacGridFooter: View {
    let isLoading: Bool
    let error: NSError?
    let retry: () -> Void

    var body: some View {
        if let error {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text(verbatim: MacGridError.message(for: error))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                Button("Try Again", action: retry)
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        } else if isLoading {
            ProgressView()
                .controlSize(.small)
                .padding(.bottom, 24)
        }
    }
}
