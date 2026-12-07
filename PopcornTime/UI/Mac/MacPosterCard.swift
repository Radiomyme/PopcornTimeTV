import Foundation
import AppKit
import SwiftUI
import PopcornKit

// MARK: - Poster grid building blocks

/// The grids of the Mac app (Movies, Shows, My List, Search, a shelf's See
/// All) on the Home's grid: its 52-point margin, its gutters, its poster
/// width and its poster card (`HomePosterTile`: the title on two lines,
/// then "★ 7,6 · 2023" and the formats) — one app from the Home to the grids.
struct MacPosterGrid {
    static let rowSpacing: CGFloat = 26
    /// Decode size of a poster (longest side, pixels).
    static let posterPixels: CGFloat = 600
    /// The width a grid is drawn at before it has been measured (one frame:
    /// it then takes its page's width, `macGridWidth`).
    static let defaultWidth: CGFloat = 1100

    let layout: HomeLayout
    let columnCount: Int
    let cellWidth: CGFloat

    init(width: CGFloat) {
        // The Mac's pages have the wide margins in a narrow window too.
        let layout = HomeLayout(width: width, height: 800, sizeClass: .wide)
        self.layout = layout
        let inset = layout.sideInset, gap = layout.cardSpacing
        let row = max(width - 2 * inset, 1)
        columnCount = max(2, Int((row + gap) / (164 + gap)))
        cellWidth = max(((row - CGFloat(columnCount - 1) * gap) / CGFloat(columnCount)).rounded(.down), 1)
    }

    var sideInset: CGFloat { layout.sideInset }

    var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(cellWidth), spacing: layout.cardSpacing, alignment: .top), count: columnCount)
    }

    var cellSize: CGSize { CGSize(width: cellWidth, height: (cellWidth * 1.5).rounded()) }
}

extension View {
    /// Tells the width the view is laid out at (a grid's columns follow it).
    /// The view must take the width it is offered (`minWidth: 0`): a frame
    /// that grows to the grid inside it measures the grid itself, which then
    /// never gets narrower, and its width reaches the window's split view —
    /// macOS then folds the sidebar away to make room for it.
    func macGridWidth(_ width: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            if abs(new - width.wrappedValue) >= 1 { width.wrappedValue = new }
        }
    }
}

/// What a grid shows of a title, beyond `Media`: movies and shows.
protocol MacCatalogItem: Media, Hashable {
    var year: String { get }
}

extension Movie: MacCatalogItem {}
extension Show: MacCatalogItem {}

/// What a grid's card says, as a Home card (`HomeItem`): the title cleaned of
/// what some sources append ("Dune (2021) | Dune: Part One" is "Dune"), the
/// year, the IMDb rating and the badges of `PopcornKit.PosterCard` — then
/// told as the rest of the app tells this title (`HomeTitleFacts`: the
/// Home's rating and badges when it lists it).
enum MacGridCard {
    static func item(_ media: Media, now: Date = Date()) -> HomeItem {
        HomeTitleFacts.shared.harmonize(sourceItem(media, now: now))
    }

    static func sourceItem(_ media: Media, now: Date = Date()) -> HomeItem {
        if let movie = media as? Movie {
            let card = PopcornKit.PosterCard(movie: movie, now: now)
            return HomeItem(imdbId: movie.id, kind: .movie, title: cleanTitle(movie.title), year: card.year,
                            rating: card.rating, posterURL: url(movie.smallCoverImage ?? movie.mediumCoverImage),
                            badges: card.badges)
        }
        if let show = media as? Show {
            let card = PopcornKit.PosterCard(show: show, now: now)
            return HomeItem(imdbId: show.id, kind: .show, title: cleanTitle(show.title), year: card.year,
                            rating: card.rating, posterURL: url(show.smallCoverImage ?? show.mediumCoverImage),
                            badges: card.badges)
        }
        return HomeItem(imdbId: media.id, kind: .movie, title: cleanTitle(media.title))
    }

    /// "Dune (2021) | Dune: Part One" → "Dune"; "Alien (1979)" → "Alien".
    static func cleanTitle(_ title: String) -> String {
        var text = title
        if let bar = text.range(of: "|") { text = String(text[..<bar.lowerBound]) }
        text = text.trimmingCharacters(in: .whitespaces)
        if let year = text.range(of: #"\s*\((19|20)\d\d\)$"#, options: .regularExpression) {
            text.removeSubrange(year)
        }
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? title : cleaned
    }

    private static func url(_ string: String?) -> URL? {
        string.flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}

/// A grid's card: the Home's poster card, with the user's marks (in the
/// watchlist, watched) in its top-right corner. The label of a
/// `HomeCardButtonStyle` button: it lifts under the pointer and the keyboard
/// as the Home's cards do.
struct MacPosterCard: View {
    let item: HomeItem
    let size: CGSize
    /// Marked watched: a checkmark in the corner.
    var isWatched = false
    /// In the watchlist: a bookmark in the corner.
    var isInWatchlist = false
    var isSkeleton = false

    var body: some View {
        let text = HomeCardText()
        HomePosterTile(item: item, text: text, size: size, sourceID: "grid/\(item.id)", isSkeleton: isSkeleton)
            .overlay(alignment: .topTrailing) {
                if !isSkeleton { marks.frame(height: size.height, alignment: .topTrailing) }
            }
            .redacted(reason: isSkeleton ? .placeholder : [])
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: isSkeleton ? "" : accessibilityLabel(text)))
            .help(Text(verbatim: item.title))
    }

    private func accessibilityLabel(_ text: HomeCardText) -> String {
        var parts = [text.accessibilityLabel(of: item)]
        if isInWatchlist { parts.append("In Watchlist".localized) }
        if isWatched { parts.append("Watched".localized) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var marks: some View {
        if isWatched || isInWatchlist {
            HStack(spacing: 4) {
                if isInWatchlist { Image(systemName: "bookmark.fill") }
                if isWatched { Image(systemName: "checkmark") }
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .padding(6)
        }
    }
}

/// A poster of a grid: opens the title's page, lifts under the pointer,
/// and offers the library actions on a right click — Play first, then the
/// watchlist for every title, watched / unwatched for a movie (a show's
/// episodes are marked on its page). Under the pointer or the keyboard
/// (`MacGridKeys`), a Play button in the poster's corner plays it at once.
struct MacPosterLink<Item: MacCatalogItem>: View {
    let item: Item
    let size: CGSize
    /// Changed by a grid shown again (`MacCatalogGridView`): the card is
    /// made again, with the facts the Home recorded meanwhile.
    var revision = 0
    @EnvironmentObject private var library: MacLibraryState
    /// The page's keyboard, when it has one.
    @Environment(\.macGridKeys) private var keys
    /// The poster's own window (the context menu's Play).
    @Environment(\.macWindowNavigator) private var navigator

    var body: some View {
        #if DEBUG
        // `-PTDebugTour lift:<n>`: this poster drawn as under the pointer.
        let forced = library.debugLiftedID == item.id
        #else
        let forced = false
        #endif
        // The card is made here, at each library change as before (it reads
        // the Home's facts, which nothing observes); the poster below is
        // drawn again only if its card or its marks changed.
        MacPosterLinkBody(item: item, card: MacGridCard.item(item), size: size, inWatchlist: library.isInWatchlist(item),
                          watched: library.isWatched(item), forced: forced, library: library,
                          navigator: navigator, keys: keys, selection: keys?.selection(of: item.id))
    }
}

/// The poster of `MacPosterLink`, given its card and marks: it does not
/// follow the library itself, so it is not drawn again when another
/// title's marks change. It follows its own keyboard state only
/// (`selection`): the arrows redraw two posters, not the grid.
private struct MacPosterLinkBody<Item: MacCatalogItem>: View {
    let item: Item
    let card: HomeItem
    let size: CGSize
    let inWatchlist: Bool
    let watched: Bool
    let forced: Bool
    /// For the context menu's actions only.
    let library: MacLibraryState
    /// The poster's own window: a right click does not make it key.
    let navigator: MacNavigator?
    let keys: MacGridKeys?
    let selection: MacGridSelection?
    @State private var isHovered = false

    var body: some View {
        let isSelected = selection?.isSelected ?? false
        NavigationLink(value: item) {
            MacPosterCard(item: card, size: size, isWatched: watched, isInWatchlist: inWatchlist)
        }
        // Lifted while the pointer is anywhere on the poster, its Play
        // button included (the card alone would let go over the button).
        .buttonStyle(HomeCardButtonStyle(isSelected: isSelected, isHoverForced: forced || isHovered))
        .overlay(alignment: .topLeading) {
            if isHovered || isSelected {
                MacPosterPlayButton(media: item)
                    .padding(8)
                    .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
            }
        }
        .onAppear { keys?.poster(item.id, isShown: true) }
        .onDisappear { keys?.poster(item.id, isShown: false) }
        .onHover { inside in
            isHovered = inside
            keys?.pointer(inside, on: item.id)
            // The page of the poster the pointer rests on is asked ahead
            // (`DetailStore.prewarm`: 0.4 s on it, two at a time): it then
            // opens with its sources.
            if inside {
                DetailStore.shared.prewarm(item)
            } else {
                DetailStore.shared.stopPrewarm(of: item)
            }
        }
        .contextMenu {
            Button {
                MacPlayTitle.playFromMenu(item, in: navigator ?? MacFrontNavigator.shared.navigator)
            } label: {
                Label { Text("Play") } icon: { Image(systemName: "play.fill") }
            }
            Divider()
            Button {
                library.toggleWatchlist(item)
            } label: {
                Label {
                    inWatchlist ? Text("Remove from Watchlist") : Text("Add to Watchlist")
                } icon: {
                    Image(systemName: inWatchlist ? "bookmark.slash" : "bookmark")
                }
            }
            if let movie = item as? Movie {
                Button {
                    library.toggleWatched(movie)
                } label: {
                    Label {
                        watched ? Text("Mark as Unwatched") : Text("Mark as Watched")
                    } icon: {
                        Image(systemName: watched ? "eye.slash" : "checkmark.circle")
                    }
                }
            }
        }
    }
}

/// A poster's Play: the title's page, then what its Play button does
/// (`MediaPageRequest.autoPlay`) — the release picked as the settings say,
/// or the quality sheet. The Home's resume glyph, larger; white under
/// the pointer.
struct MacPosterPlayButton: View {
    let media: Media
    @EnvironmentObject private var navigator: MacNavigator
    @State private var isHovered = false

    var body: some View {
        Button {
            MacPlayTitle.play(media, in: navigator)
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(isHovered ? Color.black : Color.white)
                .frame(width: 36, height: 36)
                .background(isHovered ? Color.white : Color.black.opacity(0.6), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(isHovered ? 0 : 0.6), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(Text("Play"))
        .accessibilityLabel(Text("Play"))
    }
}

/// A title pushed to play (`MacRootView`'s destination): its page, opened
/// to do what its Play button does.
enum MacPlayTitle: Hashable {
    case movie(Movie)
    case show(Show)

    init?(_ media: Media) {
        if let movie = media as? Movie {
            self = .movie(movie)
        } else if let show = media as? Show {
            self = .show(show)
        } else {
            return nil
        }
    }

    var media: Media {
        switch self {
        case .movie(let movie): return movie
        case .show(let show): return show
        }
    }

    @MainActor
    static func play(_ media: Media, in navigator: MacNavigator?) {
        guard let navigator, let title = MacPlayTitle(media) else { return }
        navigator.path.append(title)
        // A double click on Play: its second click must not land on the
        // page's own buttons.
        MacDoubleClick.swallowSecondClick()
    }

    /// A context menu's Play: the window clicked (a right click leaves it
    /// behind, not key) comes forward first, so its page and its player
    /// are seen and get the keyboard.
    @MainActor
    static func playFromMenu(_ media: Media, in navigator: MacNavigator?) {
        if let window = navigator?.window, !window.isKeyWindow {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        play(media, in: navigator)
    }
}

// MARK: - Keyboard

/// The keyboard of a page of posters (Movies, Shows, Search, Watchlist, a
/// person's titles), as on the Home: the arrows move a ring from poster
/// to poster (`GridCursor`), Return opens the ringed poster (else the one
/// under the pointer), Space plays the ringed one, Escape lets go. Made by
/// `MacGridKeyboard`; each grid of the page registers its posters
/// (`macGridKeysSection`).
@MainActor
@Observable
final class MacGridKeys {
    enum Key {
        case left, right, up, down, open, play, cancel
    }

    /// The poster the page scrolls to, with a count so the same poster twice
    /// still scrolls.
    struct ScrollRequest: Equatable {
        var count = 0
        var id: String?
    }

    private(set) var scrollRequest = ScrollRequest()

    private struct Grid {
        var section: GridCursor.Section
        var media: (String) -> Media?
    }

    @ObservationIgnored private var cursor = GridCursor()
    @ObservationIgnored private var grids: [Int: Grid] = [:]
    /// One per poster drawn: a poster follows its own box only.
    @ObservationIgnored private var boxes: [String: MacGridSelection] = [:]
    /// The poster under the pointer.
    @ObservationIgnored private var pointerID: String?
    /// The posters drawn (on screen, give or take a row): the first arrow
    /// starts from the first of them, not from the top of a scrolled page.
    @ObservationIgnored private var shownIDs: Set<String> = []
    @ObservationIgnored weak var navigator: MacNavigator?

    /// The keyboard state of a poster (read while the poster is drawn).
    func selection(of id: String) -> MacGridSelection {
        if let box = boxes[id] { return box }
        let box = MacGridSelection()
        box.isSelected = cursor.current == id
        boxes[id] = box
        return box
    }

    /// A grid of the page and its posters, `order` from the top.
    func register(_ order: Int, ids: [String], columns: Int, media: @escaping (String) -> Media?) {
        grids[order] = Grid(section: GridCursor.Section(ids: ids, columns: columns), media: media)
        reconcile()
    }

    func unregister(_ order: Int) {
        guard grids.removeValue(forKey: order) != nil else { return }
        reconcile()
    }

    /// A poster's cell appeared or went (the lazy grid's).
    func poster(_ id: String, isShown: Bool) {
        if isShown { shownIDs.insert(id) } else { shownIDs.remove(id) }
    }

    func pointer(_ inside: Bool, on id: String) {
        if inside {
            pointerID = id
        } else if pointerID == id {
            pointerID = nil
        }
    }

    /// The page went out of sight: the pointer's exit may never be told,
    /// and back on the page Return must not open a poster left long ago.
    func pageHidden() {
        pointerID = nil
    }

    /// True when the key was the page's.
    func press(_ key: Key) -> Bool {
        switch key {
        case .left, .right, .up, .down:
            let direction: GridCursor.Direction = key == .left ? .left : key == .right ? .right : key == .up ? .up : .down
            let old = cursor.current
            switch cursor.press(direction, in: sections, pointer: pointerID, visible: shownIDs) {
            case .ignored:
                return false
            case .stayed:
                return true
            case .moved(let id):
                show(from: old, to: id)
                scrollRequest = ScrollRequest(count: scrollRequest.count &+ 1, id: id)
                // Its page asked ahead, as the pointer's poster's.
                DetailStore.shared.prewarm(media(of: id))
                return true
            }
        case .open:
            // The ringed poster, else the one under the pointer.
            guard let id = cursor.current ?? pointerID, let media = media(of: id) else { return false }
            open(media, plays: false)
            return true
        case .play:
            // Only a poster the keyboard was moved to plays: a pointer
            // resting on one never starts a stream (Space then scrolls).
            guard let id = cursor.current, let media = media(of: id) else { return false }
            open(media, plays: true)
            return true
        case .cancel:
            let old = cursor.current
            guard cursor.clear() else { return false }
            show(from: old, to: nil)
            return true
        }
    }

    private var sections: [GridCursor.Section] {
        grids.keys.sorted().compactMap { grids[$0]?.section }
    }

    private func media(of id: String) -> Media? {
        for order in grids.keys.sorted() {
            if let grid = grids[order], grid.section.ids.contains(id) { return grid.media(id) }
        }
        return nil
    }

    private func open(_ media: Media, plays: Bool) {
        guard let navigator else { return }
        if plays {
            MacPlayTitle.play(media, in: navigator)
        } else if let movie = media as? Movie {
            navigator.open(movie)
        } else if let show = media as? Show {
            navigator.open(show)
        }
    }

    /// The lists changed: the ring stays on its poster while it is there.
    private func reconcile() {
        let old = cursor.current
        cursor.reconcile(sections)
        if old != cursor.current { show(from: old, to: cursor.current) }
        if let pointer = pointerID, !sections.contains(where: { $0.ids.contains(pointer) }) { pointerID = nil }
    }

    private func show(from old: String?, to new: String?) {
        if let old, old != new { boxes[old]?.isSelected = false }
        if let new { selection(of: new).isSelected = true }
    }
}

/// A poster's keyboard state (`MacGridKeys.selection(of:)`).
@Observable
final class MacGridSelection {
    var isSelected = false
}

private struct MacGridKeysKey: EnvironmentKey {
    static let defaultValue: MacGridKeys? = nil
}

extension EnvironmentValues {
    /// The keyboard of the page of posters (`MacGridKeyboard`); nil on a
    /// page without one.
    var macGridKeys: MacGridKeys? {
        get { self[MacGridKeysKey.self] }
        set { self[MacGridKeysKey.self] = newValue }
    }
}

/// Gives a page of posters its keyboard (`MacGridKeys`), as the Home has
/// one: the page takes the keyboard when it comes to the front (unless
/// the section was picked with the sidebar's arrows, which keep it) and
/// when it is clicked, and scrolls to the ringed poster.
struct MacGridKeyboard: ViewModifier {
    /// The section on screen is this page's (a page kept alive hidden: no).
    var isShown = true
    /// Takes the keyboard when shown: not the Search page, whose field has it.
    var takesKeyboardOnShow = true

    @State private var keys = MacGridKeys()
    /// Pages pushed over the section's page now, and this page's own depth.
    @Environment(\.macStackDepth) private var stackDepth
    @State private var ownDepth: Int?
    @EnvironmentObject private var navigator: MacNavigator
    @FocusState private var hasKeyboard: Bool

    func body(content: Content) -> some View {
        let isFront = isShown && (ownDepth ?? stackDepth) == stackDepth
        ScrollViewReader { proxy in
            content
                .environment(\.macGridKeys, keys)
                .focusable(isFront)
                .focusEffectDisabled()
                .focused($hasKeyboard)
                .onKeyPress(phases: [.down, .repeat]) { press in
                    // ⌘, ⌥ and ⌃ combinations are the menus' and the system's.
                    guard isFront, press.modifiers.isDisjoint(with: [.command, .option, .control]),
                          let key = MacGridKeyboard.key(press.key) else { return .ignored }
                    return keys.press(key) ? .handled : .ignored
                }
                // A click on the page gives it the keyboard back, from the
                // sidebar or the search field.
                .background(MacClickWatcher(isOn: isFront) { takeKeyboard(isFront: isFront) })
                .onChange(of: keys.scrollRequest) { _, request in
                    guard let id = request.id else { return }
                    // Just enough to show the whole poster.
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id) }
                }
        }
        .onAppear {
            keys.navigator = navigator
            if ownDepth == nil { ownDepth = stackDepth }
            if takesKeyboardOnShow, !MacGridKeyboard.cameByPlainKey { takeKeyboard(isFront: isShown) }
        }
        .onChange(of: isFront) { _, front in
            guard front else {
                keys.pageHidden()
                return
            }
            // Back from a title's page, or the section picked: the arrows
            // work at once, the ring where it was.
            if takesKeyboardOnShow, !MacGridKeyboard.cameByPlainKey { takeKeyboard(isFront: true) }
        }
    }

    /// Makes the page the window's key view. Let go first: the focus state
    /// may still say the page has it when the sidebar took it.
    private func takeKeyboard(isFront: Bool) {
        guard isFront else { return }
        hasKeyboard = false
        // After this update: the page has to be focusable first.
        DispatchQueue.main.async { hasKeyboard = true }
    }

    /// The event being handled is a key without ⌘ (the sidebar's arrows).
    private static var cameByPlainKey: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return !event.modifierFlags.contains(.command)
    }

    private static func key(_ key: KeyEquivalent) -> MacGridKeys.Key? {
        switch key {
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .upArrow: return .up
        case .downArrow: return .down
        case .return: return .open
        case .space: return .play
        case .escape: return .cancel
        default: return nil
        }
    }
}

/// Tells the page's keyboard (`MacGridKeys`) about a grid of posters:
/// its ids in order, its columns, and the title behind an id.
private struct MacGridKeysSection: ViewModifier {
    let order: Int
    let ids: [String]
    let columns: Int
    let media: (String) -> Media?
    @Environment(\.macGridKeys) private var keys

    private struct Shape: Equatable {
        let ids: [String]
        let columns: Int
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Shape(ids: ids, columns: columns), initial: true) { register() }
            .onAppear { register() }
            .onDisappear { keys?.unregister(order) }
    }

    private func register() {
        keys?.register(order, ids: ids, columns: columns, media: media)
    }
}

extension View {
    /// A grid of posters the page's keyboard moves through; `order` from
    /// the top of the page (Search: its movies 0, its shows 1).
    func macGridKeysSection(order: Int = 0, ids: [String], columns: Int, media: @escaping (String) -> Media?) -> some View {
        modifier(MacGridKeysSection(order: order, ids: ids, columns: columns, media: media))
    }
}

/// A grid of posters under an optional section title, on the Home's margin.
struct MacPosterSection<Item: MacCatalogItem>: View {
    var title: Text?
    let items: [Item]
    /// The grid's place on its page, for the keyboard (`MacGridKeys`).
    var order = 0

    @State private var width = MacPosterGrid.defaultWidth
    /// The posters of the rows below the ones drawn, fetched ahead.
    @State private var prefetch = MacGridPrefetch()
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let grid = MacPosterGrid(width: width)
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                title
                    .font(HomeFont.shelfTitle(.wide))
                    .foregroundStyle(GlassPalette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, grid.sideInset)
            }
            LazyVGrid(columns: grid.columns, alignment: .leading, spacing: MacPosterGrid.rowSpacing) {
                ForEach(items, id: \.id) { item in
                    MacPosterLink(item: item, size: grid.cellSize)
                        .onAppear { prefetchBelow(item, grid: grid) }
                }
            }
            .padding(.horizontal, grid.sideInset)
            // No badge hidden in a grid without a shelf: set so no ancestor's
            // set is inherited, without building cards for it.
            .environment(\.homeHiddenBadges, [])
            .macGridKeysSection(order: order, ids: items.map(\.id), columns: grid.columnCount) { [items] id in
                items.first { $0.id == id }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .macGridWidth($width)
        // Other titles (another search): asked from the top again.
        .onChange(of: items.map(\.id)) { _, _ in prefetch.reset() }
    }

    private func prefetchBelow(_ item: Item, grid: MacPosterGrid) {
        let items = self.items
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        prefetch.cellAppeared(at: index, count: items.count, columns: grid.columnCount,
                              pixelWidth: (grid.cellWidth * displayScale).rounded(.up)) { MacGridPrefetch.posterURL(of: items[$0]) }
    }
}

/// The grid before its first page has arrived: the cards themselves,
/// emptied, so the page does not jump when the titles land.
struct MacPosterSkeleton: View {
    let grid: MacPosterGrid
    var count = 24

    var body: some View {
        LazyVGrid(columns: grid.columns, alignment: .leading, spacing: MacPosterGrid.rowSpacing) {
            ForEach(0..<count, id: \.self) { index in
                MacPosterCard(item: .skeleton(index), size: grid.cellSize, isSkeleton: true)
            }
        }
        .padding(.horizontal, grid.sideInset)
        .padding(.top, 20)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: NSLocalizedString("Spinner.Loading", value: "Loading…",
                                                              comment: "VoiceOver: a spinner (something is loading)")))
    }
}

/// The black of the Home under a grid's page, the window's bar included
/// once it scrolls (the system's own bar keeps it legible).
struct MacPageBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(HomePalette.background.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    func macPageBackground() -> some View { modifier(MacPageBackground()) }
}

/// A grid's own title at its top, on the grid's edge, in the Home's
/// type (28 points, bold): the page says what it is, not the window's
/// small grey bar title — which it then leaves out (macOS 15+).
struct MacPageTitle: View {
    let title: Text
    var sideInset: CGFloat = 52

    var body: some View {
        title
            .font(.system(size: 28, weight: .bold))
            .foregroundStyle(GlassPalette.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, sideInset)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The page draws its own title (`MacPageTitle`): none in the bar. A page
/// kept alive while hidden (`isShown` false) leaves the bar to the page
/// on screen.
struct MacNoBarTitle: ViewModifier {
    var isShown = true

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: isShown ? .title : nil)
        } else {
            content
        }
    }
}

/// A rank in a Top's See All: a small dark pill in the poster's top-left
/// corner, drawn as the user's marks in the top-right one. Not on the
/// bottom of the poster: that is where posters print their title, and a
/// numeral there covered it ("5" over "Allen").
struct MacRankMark: View {
    let rank: Int
    /// The card's badge of that corner (« NOUVEAU »), set beside the rank.
    var badge: (label: String, tone: HomeBadgePill.Tone)?

    var body: some View {
        HStack(spacing: 6) {
            number
            if let badge { HomeBadgePill(label: badge.label, tone: badge.tone) }
        }
        .padding(6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var number: some View {
        Text(verbatim: "\(rank)")
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            // 28 × 28 for one or two digits; a third one widens it.
            .padding(.horizontal, 6)
            .frame(minWidth: 28, minHeight: 28)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
