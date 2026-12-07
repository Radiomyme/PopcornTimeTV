// MacHomeView.swift — « Accueil », the first section of the Mac app: the
// Home screen shared with iOS (`HomeScreen`) in the window's detail column,
// with what a Mac adds to it — the wide layout at any window width, glass
// chevrons under the pointer, a keyboard cursor (← → ↑ ↓, Return, Space),
// ⌘R, and the window's navigation (`MacNavigator`): a card opens its
// title's page on the stack, « See All » pushes the shelf's own grid on
// the same stack (`MacShelfGridView`): the sidebar stays on Accueil, Back
// returns to the Home as it was.
import Foundation
import AppKit
import SwiftUI
import PopcornKit

/// The Home of the Mac app: its hub, and what a card and a shelf's « See
/// All » do in a window.
@MainActor
enum MacHome {
    /// PopcornKit's hub (`HomeState.shared`: the real hosts, the disk
    /// cache), or — DEBUG launches with `-PTDebugHomeFixtures` — one fed
    /// from recorded answers. One for the app: every window shows it.
    static let state: HomeState = {
        #if DEBUG
        if let recorded = MacDebugHooks.homeState() { return recorded }
        #endif
        return .shared
    }()

    /// A card picked — clicked, or under the keyboard when Return or Space
    /// is pressed: its title's page is pushed, and told what it was opened
    /// for (`MediaPageRequest.home`, the rule iOS follows too).
    static func open(_ selection: HomeSelection, in navigator: MacNavigator) {
        let item = selection.item
        // A card of the « Services » row filters the page through the
        // window's hub (the screen does it already; the verification
        // tour's `homeopen` and `press` come here): never a title's page
        // for « service-8 ».
        if navigator.home.pick(service: item) { return }
        var request = MediaPageRequest.home(item: item, shelfID: selection.shelfID, plays: selection.intent == .play)
        // A show badged "NOUVEL ÉPISODE" opens on that episode, as its
        // episode card would: its season, and Play on it — not the pilot.
        if let episode = HomeTitleFacts.shared.newEpisode(of: item), selection.intent == .details, request.season == nil {
            request.season = episode.season
            request.episode = episode.number
        }
        switch item.kind {
        case .movie: navigator.open(.movie(id: item.imdbId, title: item.title, request: request))
        case .show: navigator.open(.show(id: item.imdbId, title: item.title, request: request))
        }
        MacDoubleClick.swallowSecondClick()
    }

    /// « See All »: the shelf's own cards in its order, under its name,
    /// then its catalogue's next pages — pushed over the Home (Back returns
    /// to it). The watchlist has its own section.
    static func seeAll(_ shelf: HomeShelf, in navigator: MacNavigator) {
        if shelf.seeAll?.catalogue == .watchlist {
            navigator.select(.watchlist)
        } else {
            navigator.open(.shelf(id: shelf.id))
        }
        MacDoubleClick.swallowSecondClick()
    }

    /// Every shelf of posters has a « See All » (Nouveautés 4K, Top 100,
    /// the genres too); a shelf of episodes or resume cards only when a
    /// catalogue continues it.
    static func showsSeeAll(_ shelf: HomeShelf) -> Bool {
        switch shelf.style {
        case .posters, .ranked: return shelf.items.count > 3 || shelf.seeAll != nil
        case .landscape, .hero: return shelf.seeAll != nil
        }
    }
}

struct MacHomeView: View {
    /// The Home is the section on screen. Its page stays alive under the
    /// other sections (`MacRootView`): hidden, it shows no toolbar item,
    /// stops its carousel and takes no key.
    let isShown: Bool
    /// On screen and not covered by a title's page (`MacRootView`: shown,
    /// and nothing pushed over the section's page).
    let isFront: Bool
    /// The window's navigator, held, not observed (`MacRootView` passes
    /// it): its changes in other sections — a section picked, a page
    /// pushed or popped — do not draw the hidden Home again. What the
    /// Home shows of it comes from `isShown`, `isFront` and the hub
    /// (`navigator.home`, observed by itself).
    let navigator: MacNavigator
    /// `.inactive` while another window, or another app, is in front.
    @Environment(\.controlActiveState) private var controlActiveState
    /// The page scrolled past its carousel: the window's bar gets its
    /// shade. Held, not observed: only the shade draws again when the page
    /// crosses the carousel's end. Read here, the whole Home was drawn
    /// again mid-scroll — a 35 ms stall in each trackpad flick.
    @State private var barShadeState = MacHomeBarShadeState()

    /// When the Home was last brought up to date on the app's return
    /// (`comeBack`). Not observed.
    @State private var returns = MacHomeReturns()

    var body: some View {
        HomeScreen(state: navigator.home,
                   isActive: isFront,
                   // The carousel turns by itself in the window in front
                   // only: not behind the Settings, not behind another app.
                   turnsByItself: controlActiveState != .inactive,
                   initialShelf: initialShelf,
                   pinnedHeroPage: pinnedHeroPage,
                   onPastHero: { [barShadeState] past in
                       guard barShadeState.pastHero != past else { return }
                       withAnimation(.easeInOut(duration: 0.2)) { barShadeState.pastHero = past }
                   },
                   // The margins of the Mac's title pages, in a narrow window too.
                   sizeClass: .wide,
                   controls: navigator.homeControls,
                   open: { MacHome.open($0, in: navigator) },
                   seeAll: { MacHome.seeAll($0, in: navigator) },
                   showsSeeAll: MacHome.showsSeeAll)
            #if DEBUG
            // `-PTDebugGlassFallback YES`: the macOS 14 / 15 look.
            .environment(\.glassFallback, UserDefaults.standard.bool(forKey: "PTDebugGlassFallback"))
            #endif
            .toolbar {
                if isShown {
                    // On the trailing side, where the grids have theirs:
                    // without the window's title (over the carousel)
                    // nothing else pushes it there.
                    if #available(macOS 26.0, *) {
                        ToolbarSpacer(.flexible)
                    } else {
                        ToolbarItem { Spacer() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        // A view of its own: a refresh starting or ending
                        // redraws the button, not the whole Home.
                        MacHomeRefreshItem(home: navigator.home) { navigator.refresh() }
                    }
                }
            }
            // Past the carousel the cards go under the window's bar.
            .overlay(alignment: .top) {
                MacHomeBarShade(state: barShadeState, isShown: isShown)
            }
            .modifier(MacHomeToolbarStyle(overHero: isShown, isShown: isShown))
            // A click on the page gives it the keyboard back — from the
            // sidebar's list, say — as a click in a list does.
            .background(MacClickWatcher(isOn: isFront) { navigator.homeControls.requestKeyboard() })
            .onChange(of: isFront) { _, front in
                guard front else {
                    navigator.homeControls.pageHidden()
                    return
                }
                // Back on the Home — from a title's page, the player, another
                // section: the resume cards and the watchlist as they are now
                // (no request), and the lists that are not fresh any more.
                // `start()` reads the local shelves itself.
                navigator.home.start()
                returns.cameBack = Date()
                // The page takes the keyboard back, unless the section was
                // reached with the arrow keys in the sidebar: they stay there.
                if !MacHomeView.cameByPlainKey { navigator.homeControls.requestKeyboard() }
            }
            // The app back in front, the Mac or its screen awake again: the
            // lists whose freshness lapsed meanwhile are asked, as the Apple
            // TV does back in the foreground (`start()` asks no other: the
            // page stays as it is when everything is still fresh).
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                comeBack(after: 0)
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                returns.wokeAt = Date()
                comeBack(after: 0)
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)) { _ in
                comeBack(after: 0)
            }
    }

    /// The Home brought up to date after `delay` seconds, if it is still in
    /// front then — read from the navigator, not from this view's values,
    /// which may be stale by then — and was not in the last minute. Right
    /// after the Mac wakes the network takes a moment to come back: asked
    /// at once, every host would fail and the page say it is offline.
    private func comeBack(after delay: TimeInterval) {
        let navigator = navigator, returns = returns
        let sinceWake = Date().timeIntervalSince(returns.wokeAt)
        let wait = max(delay, sinceWake >= 0 ? MacHomeReturns.wakeDelay - sinceWake : 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard navigator.section == .home, navigator.path.isEmpty, NSApp.isActive,
                  Date().timeIntervalSince(returns.cameBack) >= MacHomeReturns.minimumInterval else { return }
            returns.cameBack = Date()
            navigator.home.start()
        }
    }

    /// The shade under the window's bar, from the window's top: solid over
    /// the bar's height (the toolbar of a window with a sidebar, 52 points),
    /// then fading over `fade` points.
    static let barShade: (bar: CGFloat, fade: CGFloat) = (52, 40)

    /// The event being handled is a key without ⌘ (the sidebar's arrows;
    /// the Go menu's shortcuts all have ⌘).
    private static var cameByPlainKey: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return !event.modifierFlags.contains(.command)
    }

    private var initialShelf: String? {
        #if DEBUG
        return MacDebugHooks.homeShelf
        #else
        return nil
        #endif
    }

    private var pinnedHeroPage: Int? {
        #if DEBUG
        return MacDebugHooks.homeHeroPage
        #else
        return nil
        #endif
    }
}

/// The Home runs under the window's bar: no bar background (macOS 15+) —
/// over the carousel the artwork, past it a black shade (`MacHomeView`),
/// never the bar's hairline. While another section covers the Home, the
/// bar is the system's. The
/// Home never shows the window's title in its bar (as the Apple TV app):
/// the sidebar says where one is, and a title off the shelves' 52-point
/// edge sat over the scrolling cards.
private struct MacHomeToolbarStyle: ViewModifier {
    let overHero: Bool
    var isShown = true

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .toolbarBackgroundVisibility(overHero ? .hidden : .automatic, for: .windowToolbar)
                .toolbar(removing: isShown ? .title : nil)
        } else {
            content.toolbarBackground(overHero ? .hidden : .automatic, for: .windowToolbar)
        }
    }
}

/// Tells when a click lands on the view it is the background of, without
/// taking it: a monitor on the app's events, not a gesture — a click in a
/// scroll view never reaches a gesture set around or behind its content.
struct MacClickWatcher: NSViewRepresentable {
    let isOn: Bool
    let onClick: () -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView() }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.isOn = isOn
        view.onClick = onClick
    }

    final class WatcherView: NSView {
        var isOn = false
        var onClick: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, self.isOn, event.window === self.window,
                   self.convert(self.bounds, to: nil).contains(event.locationInWindow) {
                    // Once the click has done what it does.
                    DispatchQueue.main.async { self.onClick() }
                }
                return event
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        /// Never a click's target itself.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - See All

/// A Home shelf's « See All »: its cards in the order the Home shows them,
/// under its name, as the Home's poster cards on the Home's grid — then,
/// for a shelf a catalogue continues (`HomeShelf.seeAll`), that catalogue's
/// pages, without the titles already listed. Pushed on the Home's stack.
struct MacShelfGridView: View {
    let shelfID: String
    /// Held, not observed: a push over this page, or Back to it, does not
    /// draw its posters again. What it shows of the navigator is the hub's
    /// shelves (`navigator.home`, observed by itself).
    let navigator: MacNavigator
    @StateObject private var more = MacShelfMore()
    @State private var width = MacPosterGrid.defaultWidth
    /// The shelf as last harmonised, and the hub's shelves it came from.
    /// Not observed: written while the page is drawn.
    @State private var memo = ShelfMemo()

    private final class ShelfMemo {
        var source: [HomeShelf]?
        var shelf: HomeShelf?
    }

    /// Harmonised again only when the hub's shelves changed: a page loaded
    /// below, a resize or a push does not walk every Home title again.
    private var shelf: HomeShelf? {
        // Read here, in the body: the page still follows the hub's shelves.
        let shelves = navigator.home.shelves
        if let source = memo.source, source == shelves { return memo.shelf }
        let shelf = HomeHarmony(shelves: shelves, hero: []).shelves.first { $0.id == shelfID }
        memo.source = shelves
        memo.shelf = shelf
        return shelf
    }

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shelf = self.shelf
        let own = shelf?.items ?? []
        let grid = MacPosterGrid(width: width)
        // The catalogue's titles the shelf does not list (`MacShelfMore`).
        let movies = more.movies
        let shows = more.shows
        let text = HomeCardText()
        let ranked = shelf?.style == .ranked
        let hidden = HomeListBadges.hidden(shelfID: shelfID, items: own)
        let columns = grid.columnCount, pixelWidth = (grid.cellWidth * displayScale).rounded(.up)
        ScrollView {
            MacPageTitle(title: Text(verbatim: shelf.map(text.title(of:)) ?? ""), sideInset: grid.sideInset)
            LazyVGrid(columns: grid.columns, alignment: .leading, spacing: MacPosterGrid.rowSpacing) {
                ForEach(own) { item in
                    Button {
                        MacHome.open(HomeSelection(item: item, shelfID: shelfID, intent: .details), in: navigator)
                    } label: {
                        if ranked, let rank = item.rank {
                            // A Top's ranks: the reason the shelf exists —
                            // in the top-left corner, off the title the
                            // posters print at their bottom. The card's
                            // own badge there (« NOUVEAU ») is drawn
                            // beside the rank instead of under it.
                            let editorial = text.editorialBadge(of: item).flatMap { hidden.contains($0) ? nil : $0 }
                            MacPosterCard(item: item, size: grid.cellSize)
                                .environment(\.homeHiddenBadges, editorial.map { hidden.union([$0]) } ?? hidden)
                                .overlay(alignment: .topLeading) {
                                    MacRankMark(rank: rank, badge: editorial.map { (text.cardLabel(of: $0), HomeBadgePill.tone(of: $0)) })
                                }
                        } else {
                            MacPosterCard(item: item, size: grid.cellSize)
                        }
                    }
                    .buttonStyle(HomeCardButtonStyle())
                    .contextMenu { HomeCardMenu(item: item, shelfID: shelfID, open: { MacHome.open($0, in: navigator) }) }
                    .accessibilityIdentifier("SeeAll.Card.\(item.id)")
                    .modifier(MacShelfCell(id: item.id, more: more, columns: columns, pixelWidth: pixelWidth))
                }
                ForEach(movies, id: \.id) { movie in
                    MacPosterLink(item: movie, size: grid.cellSize)
                        .modifier(MacShelfCell(id: movie.id, more: more, columns: columns, pixelWidth: pixelWidth))
                }
                ForEach(shows, id: \.id) { show in
                    MacPosterLink(item: show, size: grid.cellSize)
                        .modifier(MacShelfCell(id: show.id, more: more, columns: columns, pixelWidth: pixelWidth))
                }
            }
            .padding(.horizontal, grid.sideInset)
            .padding(.top, 14)
            .padding(.bottom, 28)
            .environment(\.homeHiddenBadges, hidden)
            // The next page loading, or the error of one that failed, with
            // Try Again: a failure is not the end of the list.
            MacGridFooter(isLoading: more.isLoading, error: more.error) { more.retry() }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .macGridWidth($width)
        .macPageBackground()
        .navigationTitle(Text(verbatim: shelf.map(text.title(of:)) ?? ""))
        .modifier(MacNoBarTitle())
        .accessibilityIdentifier("SeeAll.\(shelfID)")
        .onChange(of: shelf, initial: true) { _, shelf in more.show(shelf) }
    }
}

/// A cell of a See All grid, told to its `MacShelfMore` as it comes and goes.
private struct MacShelfCell: ViewModifier {
    let id: String
    let more: MacShelfMore
    let columns: Int
    let pixelWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .onAppear { more.cellAppeared(id, columns: columns, pixelWidth: pixelWidth) }
            .onDisappear { more.cellDisappeared(id) }
    }
}

/// When the Home was last brought up to date on the app's return
/// (`MacHomeView.comeBack`): each ⌘-Tab back to the app does not read the
/// library again.
final class MacHomeReturns {
    static let minimumInterval: TimeInterval = 60
    /// After a wake: the time the network takes to come back.
    static let wakeDelay: TimeInterval = 5
    var cameBack = Date.distantPast
    var wokeAt = Date.distantPast
}

/// The Home's Refresh in the window's bar, or a spinner in its place while
/// the lists load. The spinner waits a moment: a refresh with nothing to
/// ask (everything fresh) ends at once and does not blink the button.
private struct MacHomeRefreshItem: View {
    let home: HomeState
    let refresh: () -> Void
    @State private var showsSpinner = false

    var body: some View {
        let isRefreshing = home.isRefreshing
        ZStack {
            if showsSpinner {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28)
            } else {
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help(Text("Refresh"))
            }
        }
        .task(id: isRefreshing) {
            guard isRefreshing else {
                showsSpinner = false
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { showsSpinner = true }
        }
    }
}

/// Whether the Home's page is scrolled past its carousel (`MacHomeView`).
final class MacHomeBarShadeState: ObservableObject {
    @Published var pastHero = false
}

/// Past the carousel the cards go under the window's bar: a black shade,
/// not the bar's material and hairline. Solid black over the whole bar — at
/// 92 % the text of the row under it still showed through, a ghost under
/// the window's buttons — then a fade to nothing below it.
private struct MacHomeBarShade: View {
    @ObservedObject var state: MacHomeBarShadeState
    let isShown: Bool

    var body: some View {
        let bar = MacHomeView.barShade.bar, fade = MacHomeView.barShade.fade
        LinearGradient(stops: [.init(color: .black, location: 0),
                               .init(color: .black, location: bar / (bar + fade)),
                               .init(color: .black.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: bar + fade)
            .ignoresSafeArea(.container, edges: .top)
            .opacity(isShown && state.pastHero ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The catalogue pages after a shelf's own cards (`MacShelfGridView`):
/// asked 12 posters before the end, as the Apple TV's See All does; a
/// page whose titles were all on the shelf asks the next one at once (a
/// few times in a row at most, `LastPosterWatch`); a page that failed is
/// said, with Try Again — it is not the end of the list.
@MainActor
final class MacShelfMore: ObservableObject {
    /// The catalogue's titles the shelf does not list, in its order.
    @Published private(set) var movies: [Movie] = []
    @Published private(set) var shows: [Show] = []
    @Published private(set) var isLoading = false
    /// The last page failed (`retry`).
    @Published private(set) var error: NSError?

    /// How many posters before the end the next page is asked.
    static var ahead: Int { 12 }

    private var page = 0
    private var isOver = false
    /// A streaming shelf's catalogue (TMDB), page after page.
    private var pages: TMDBStreamingClient.CataloguePages?
    /// The shelf's catalogue, its own cards and their titles.
    private var seeAll: HomeSeeAll?
    private var own: [HomeItem] = []
    private var listed: Set<String> = []
    /// Every title of the catalogue's pages, the shelf's included.
    private var allMovies: [Movie] = []
    private var allShows: [Show] = []
    /// The grid's cells in order — the shelf's cards, then `movies`, then
    /// `shows` — and their posters.
    private var cellIDs: [String] = []
    private var cellURLs: [URL?] = []
    private var cells = LastPosterWatch()
    private let prefetch = MacGridPrefetch()

    /// The shelf as the Home has it now (it may change under the page).
    func show(_ shelf: HomeShelf?) {
        seeAll = shelf?.seeAll
        own = shelf?.items ?? []
        listed = Set(own.map(\.imdbId))
        arrange()
        // A short shelf: its catalogue's first page at once.
        if page == 0, own.count < Self.ahead {
            loadNext()
        } else if cells.answered(last: cellIDs.last, mark: loadMark) {
            loadNext()
        }
    }

    /// A cell came on screen: the mark or the last one asks for the next
    /// page, and the posters of the rows below are fetched ahead.
    func cellAppeared(_ id: String, columns: Int, pixelWidth: CGFloat) {
        if cells.appeared(id, in: 0, last: cellIDs.last, mark: loadMark) { loadNext() }
        guard let index = cellIDs.firstIndex(of: id) else { return }
        let urls = cellURLs
        prefetch.cellAppeared(at: index, count: urls.count, columns: columns, pixelWidth: pixelWidth) { urls[$0] }
    }

    func cellDisappeared(_ id: String) {
        cells.disappeared(id, in: 0)
    }

    /// Try Again: the page that failed, again.
    func retry() {
        error = nil
        loadNext()
    }

    private var loadMark: String? { LastPosterWatch.mark(in: cellIDs, ahead: Self.ahead) }

    func loadNext() {
        guard let seeAll, !isLoading, !isOver, error == nil else { return }
        let next = page + 1
        switch seeAll.catalogue {
        case .movies:
            isLoading = true
            PopcornKit.loadMovies(next, filterBy: seeAll.movieFilter ?? .trending, genre: seeAll.genreFilter) { [weak self] movies, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isLoading = false
                    guard error == nil, let movies else { return self.failed() }
                    // An empty page from a source that answered: the end.
                    guard !movies.isEmpty else { self.isOver = true; return }
                    self.page = next
                    let known = Set(self.allMovies.map(\.id))
                    self.allMovies += movies.filter { !known.contains($0.id) }
                    self.received()
                }
            }
        case .shows:
            isLoading = true
            PopcornKit.loadShows(next, filterBy: seeAll.showFilter ?? .trending, genre: seeAll.genreFilter) { [weak self] shows, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isLoading = false
                    guard error == nil, let shows else { return self.failed() }
                    guard !shows.isEmpty else { self.isOver = true; return }
                    self.page = next
                    let known = Set(self.allShows.map(\.id))
                    self.allShows += shows.filter { !known.contains($0.id) }
                    self.received()
                }
            }
        case .watchlist:
            isOver = true
        case .streaming:
            if pages == nil { pages = seeAll.streamingPages() }
            guard let pages else { isOver = true; return }
            isLoading = true
            pages.load { [weak self] items in
                guard let self else { return }
                self.isLoading = false
                guard let items else {
                    // Nothing more to ask, or a failure.
                    if pages.isOver { self.isOver = true } else { self.failed() }
                    return
                }
                if items.isEmpty, pages.isOver { self.isOver = true; return }
                self.page = next
                let media = items.compactMap(\.media)
                let movies = Set(self.allMovies.map(\.id)), shows = Set(self.allShows.map(\.id))
                self.allMovies += media.compactMap { $0 as? Movie }.filter { !movies.contains($0.id) }
                self.allShows += media.compactMap { $0 as? Show }.filter { !shows.contains($0.id) }
                self.received()
            }
        }
    }

    /// A page landed: the grid's cells again, and the next page now if the
    /// mark or the last cell is still on screen — a page of titles all on
    /// the shelf added no cell that would come into view to ask for it.
    private func received() {
        arrange()
        if cells.answered(last: cellIDs.last, mark: loadMark) { loadNext() }
    }

    private func failed() {
        error = NSError(domain: "PopcornTime.SeeAll", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Couldn't load more titles.".localized])
    }

    /// The titles the shelf does not list, published only when they changed.
    private func arrange() {
        let movies = allMovies.filter { !listed.contains($0.id) }
        let shows = allShows.filter { !listed.contains($0.id) }
        if movies.map(\.id) != self.movies.map(\.id) { self.movies = movies }
        if shows.map(\.id) != self.shows.map(\.id) { self.shows = shows }
        cellIDs = own.map(\.id) + movies.map(\.id) + shows.map(\.id)
        cellURLs = own.map(\.posterURL) + movies.map { MacGridPrefetch.posterURL(of: $0) } + shows.map { MacGridPrefetch.posterURL(of: $0) }
    }
}

// MARK: - Double click

/// A double click on a card opens its page once. The first click has
/// already pushed the page (a single click opens, as on the grids); the
/// second one lands on whatever the new page has under the pointer — its
/// Play button, on a bad day. It is swallowed here.
@MainActor
enum MacDoubleClick {
    private static var monitor: Any?

    /// Call right after a click changed the page: the clicks that complete
    /// a double click (same place, within the system's interval) are
    /// dropped. Nothing happens when the page was changed by a key.
    static func swallowSecondClick() {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return }
        disarm()
        let deadline = event.timestamp + NSEvent.doubleClickInterval
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { next in
            guard next.timestamp <= deadline, next.clickCount >= 2 else {
                disarm()
                return next
            }
            if next.type == .leftMouseUp { disarm() }
            #if DEBUG
            if MacDebugHooks.isActive { print("[MacHome] debug: the second click of a double click is dropped (\(next.type == .leftMouseUp ? "up" : "down"))") }
            #endif
            return nil
        }
        // Nothing clicked again: the watch ends with the interval.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.1))
            if ProcessInfo.processInfo.systemUptime > deadline { disarm() }
        }
    }

    private static func disarm() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - A page opened for more than itself

extension MacGlassDetailController {
    /// What the page was opened for besides showing itself (a Home card
    /// that plays, a popcorntime:// link), once the title is on the page:
    /// - a season: the episode list opens on it, when the show has it;
    /// - `autoPlay`: what the page's Play button does, on the same path
    ///   and behind the same choices (the automatic quality or the picker)
    ///   — or, with a season and an episode, what a click on that
    ///   episode's row does; nothing if the show has no such episode.
    ///
    /// A link (`MediaPageRequest.fromLink`) never picks a release by
    /// itself: the quality picker comes up whatever the setting. Nor does a
    /// verification launch (DEBUG, `-PTDebug…`): nothing plays unless a
    /// release is picked there.
    func run(_ request: MediaPageRequest) {
        let loaded: GlassDetailModel? = model
        guard let model = loaded else { return }
        if let season = request.season, model.seasons.contains(season), model.selectedSeason != season {
            model.selectedSeason = season
            actions.selectSeason(season)
        }
        guard request.autoPlay else { return }
        var alwaysAsk = request.fromLink
        #if DEBUG
        if MacDebugHooks.isActive {
            alwaysAsk = true
            print("[MacHome] debug: play asked of \(media.id) — the quality picker, nothing starts by itself")
        }
        #endif
        if let season = request.season, let episode = request.episode {
            guard let id = model.episodes.first(where: { $0.season == season && $0.number == episode })?.id else { return }
            playEpisode(id, alwaysAsk: alwaysAsk)
        } else {
            play(alwaysAsk: alwaysAsk)
        }
    }
}
