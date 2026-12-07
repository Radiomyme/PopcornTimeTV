import Foundation
import AppKit
import SwiftUI
import PopcornKit

/// NavigationSplitView shell: sidebar → the section's page → detail pages
/// pushed on a stack, so posters behave like links (same flow as the iOS
/// app). The detail is the Liquid Glass page (MacGlassDetailScreen), as on
/// tvOS.
///
/// The window's state lives in `MacNavigator` (sections, pushed pages, the
/// grids' and the search's models, the library state): the pages below
/// are only views of it, so a section left and selected again is exactly
/// as it was. Sections are `MacSection`, « Accueil » (`MacHomeView`)
/// first; the pages that can be pushed are `Movie`, `Show` and `MacRoute`
/// values. popcorntime:// links arrive here (`onOpenURL`) and are shown by
/// the navigator.
struct MacRootView: View {
    @StateObject private var navigator = MacNavigator()
    /// `.key` while this window has the keyboard (`MacFrontNavigator`).
    @Environment(\.controlActiveState) private var controlActiveState
    /// Opens the Settings window (a popcorntime://tab/settings link).
    @Environment(\.openSettings) private var openSettings
    /// Release notes, shown once per version (not on a fresh install, not
    /// over a launch by link).
    @State private var showWhatsNew = false
    @State private var whatsNewCheck = WhatsNewLaunchCheck()
    /// The profile picked in the Switch Profile… sheet.
    @State private var profilePicked: String?
    /// « Vos langues », once per profile, when no other sheet is up
    /// (`LanguagesLaunchQueue`); the profile it was asked for.
    @State private var languagesQueue = LanguagesLaunchQueue()
    @State private var languagesProfile: String?
    #if DEBUG
    /// `-PTDebugPlayTorrent` (BoundedStorageDebugHooks): the player sheet.
    @State private var debugPlayback: MacPendingPlayback?
    #endif

    var body: some View {
        // Read here, so that the destinations below get the current depth
        // (a value read only inside their closures can be stale).
        let depth = navigator.path.count
        NavigationSplitView {
            List(MacSection.sidebar, selection: $navigator.section) { item in
                Label { item.title } icon: { Image(systemName: item.symbol) }
                    .modifier(MacDownloadsBadge(section: item))
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            NavigationStack(path: $navigator.path) {
                page(sectionPage(depth: depth), depth: depth)
                    .navigationDestination(for: Movie.self) {
                        page(MacGlassDetailScreen(media: $0), depth: depth)
                    }
                    .navigationDestination(for: Show.self) {
                        page(MacGlassDetailScreen(media: $0), depth: depth)
                    }
                    // Pages named by value (`MacRoute`: the Home's cards,
                    // the links), pushed with `navigator.open(_:)` or a
                    // `NavigationLink(value:)`.
                    .navigationDestination(for: MacRoute.self) {
                        page(destination(for: $0), depth: depth)
                    }
                    // A poster's Play (`MacPlayTitle`): its page, playing.
                    .navigationDestination(for: MacPlayTitle.self) {
                        page(MacGlassDetailScreen(media: $0.media, request: MediaPageRequest(autoPlay: true)), depth: depth)
                    }
            }
            // No page's width reaches the split view: a page wider than the
            // column (a grid of posters at its columns' width) would make
            // macOS fold the sidebar away, and keep it folded until a
            // flexible page (a title's) was pushed. The column takes what it
            // is given, its pages lay out in it.
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 0, idealHeight: 0, maxHeight: .infinity)
            // The detail column is black before any page is in it, as the
            // pages are: never the window's grey.
            .background(HomePalette.background.ignoresSafeArea())
        }
        .environmentObject(navigator)
        .environment(\.macWindowNavigator, navigator)
        .environmentObject(navigator.library)
        .background(MacNavigatorWindowReader(navigator: navigator))
        // The Go menu acts on the window in front (MacCommands): the last
        // window that had the keyboard (`MacFrontNavigator`, below).
        .onAppear {
            MacFrontNavigator.shared.windowAppeared(navigator)
            navigator.openSettings = { openSettings() }
        }
        .onDisappear { MacFrontNavigator.shared.windowClosed(navigator) }
        // popcorntime:// links (`DeepLink`): a title's page, a section, a
        // search. Trakt's sign-in redirect has the same scheme and is not
        // one of them (`navigator.open(url:)` is false for it).
        .onOpenURL { url in
            // A link that launched the app: no release notes over its page
            // (they show at the next normal launch).
            if whatsNewCheck.linkOpened() { showWhatsNew = false }
            // Nor « Vos langues »: closed unanswered, asked again next launch.
            if languagesQueue.linkOpened(), let profile = languagesProfile {
                LanguagesScreenGate.didCloseUnanswered(profileID: profile)
                languagesProfile = nil
            }
            if navigator.open(url: url) { return }
            // popcorntime://trakt?code=…&state=…, from the browser.
            if url.scheme == "popcorntime", url.host == "trakt" {
                TraktManager.shared.authenticate(url)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    NotificationCenter.default.post(name: .macTraktDidAuthenticate, object: nil)
                }
            }
        }
        // Initial too: a window that opens already key (a second one) is
        // the menus' window at once, with no change of state to tell it.
        .onChange(of: controlActiveState, initial: true) { _, state in
            if state == .key { MacFrontNavigator.shared.windowBecameKey(navigator) }
        }
        // Back on the section's page: Trakt's lists are asked again, once a
        // minute at most (the local changes already came through
        // `.libraryDidChange`).
        .onChange(of: depth) { _, depth in
            if depth == 0 { navigator.library.reloadIfDue() }
        }
        .task {
            // A link that came while « Who's Watching? » asked: this window
            // is the first to show the content, it opens it — no release
            // notes over its page, as for a launch by link.
            if let url = ProfileLaunchQuestion.shared.takeHeldLink() {
                _ = whatsNewCheck.linkOpened()
                _ = languagesQueue.linkOpened()
                navigator.open(url: url)
            }
            #if DEBUG
            if ProfilesDebugScreen.take(["sheet"]) != nil {
                try? await Task.sleep(for: .seconds(1))
                navigator.showsProfilePicker = true
            }
            // Verification runs (-PTDebug… launch arguments): no release
            // notes over the page, and the requested section / page.
            if MacDebugHooks.isActive || BoundedStorageDebugHooks.isActive {
                // « Vos langues » only with `-PTDebugLanguagesScreen YES`.
                checkLanguages()
                await runDebugHooks()
                return
            }
            #endif
            // A moment for the link of a launch by link (`onOpenURL`) to
            // arrive first; if it comes after, it closes the notes.
            try? await Task.sleep(for: .milliseconds(300))
            showWhatsNew = whatsNewCheck.check(isFreshInstall: WhatsNewGate.looksLikeFreshInstall())
            // Then « Vos langues », once the notes have gone.
            checkLanguages()
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewView { showWhatsNew = false }
        }
        .alert(profilesLocalized("Profiles.Kid.Refused"), isPresented: $navigator.refusedLink) {
            Button(profilesLocalized("OK"), role: .cancel) {}
        } message: {
            Text(verbatim: profilesLocalized("Profiles.Kid.Refused.Message"))
        }
        // « Vos langues » waits for the other sheets of the window.
        .onChange(of: showWhatsNew) { _, _ in presentLanguagesIfDue() }
        .onChange(of: navigator.showsProfilePicker) { _, _ in presentLanguagesIfDue() }
        .sheet(isPresented: Binding(get: { languagesQueue.isPresented }, set: { shown in
            if !shown { languagesQueue.finished() }
        }), onDismiss: {
            languagesQueue.finished()
            languagesProfile = nil
        }) {
            MacLanguagesLaunchSheet(profileID: languagesProfile ?? ProfileManager.shared.activeID) {
                languagesQueue.finished()
            }
        }
        // Popcorn Time › Switch Profile… (`MacProfileCommands`). Another
        // profile is made active once the sheet has gone: the window is
        // then made again for it (`ProfileGate`).
        .sheet(isPresented: $navigator.showsProfilePicker, onDismiss: {
            // Last: a switch made in the sheet (the profile in use deleted)
            // waits for it to go, as the pick does (`ProfileGate`).
            defer { ProfileLaunchQuestion.shared.pickerClosed() }
            guard let id = profilePicked else { return }
            profilePicked = nil
            // The profile in use too: it may be picked with its PIN once
            // the one in use was deleted (`activeNeedsPick`).
            ProfileManager.shared.activate(id)
        }) {
            MacProfilePickerSheet { picked in
                profilePicked = picked
                navigator.showsProfilePicker = false
            }
            .onAppear { ProfileLaunchQuestion.shared.pickerOpened() }
        }
        #if DEBUG
        .sheet(item: $debugPlayback) { item in
            MacPlayerView(playback: item)
                .frame(minWidth: 1024, minHeight: 576)
        }
        // `-PTDebugNoAnimation YES`: a window nobody sees gets no frame,
        // and its animations would never end.
        .transaction { transaction in
            if MacDebugHooks.disablesAnimations {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        #endif
    }

    /// The launch check of « Vos langues » (once per window; the gate lets
    /// one window of the process show it), then shown if nothing else is.
    private func checkLanguages() {
        #if DEBUG
        let harness = MacDebugHooks.isActive || BoundedStorageDebugHooks.isActive
        #else
        let harness = false
        #endif
        let profile = ProfileManager.shared.activeID
        if languagesQueue.check(profileID: profile, harness: harness) { languagesProfile = profile }
        presentLanguagesIfDue()
    }

    /// Shows « Vos langues » when it is due and no other sheet is up; a
    /// sheet that has just gone gets a moment to leave first.
    private func presentLanguagesIfDue() {
        guard languagesQueue.pending else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            _ = languagesQueue.update(blocked: isAnotherSheetUp)
        }
    }

    /// The window's other sheets: the release notes, Switch Profile…, the
    /// debug player.
    private var isAnotherSheetUp: Bool {
        var up = showWhatsNew || navigator.showsProfilePicker
        #if DEBUG
        up = up || debugPlayback != nil
        #endif
        return up
    }

    /// The root of the detail stack: the section's page — over the Home,
    /// which stays alive once it has been shown. The Home's page state is
    /// the views' own (where the page and each shelf are scrolled to, the
    /// carousel's page, the artwork on screen), so the page itself is kept,
    /// hidden: not drawn, not clickable, out of the keyboard loop and of
    /// VoiceOver, its carousel stopped (`MacHomeView.isShown`). The Movies
    /// and Shows grids are kept the same way once shown
    /// (`MacNavigator.keptGrids`): their models outlive them anyway, and
    /// coming back to one then redraws none of its posters.
    ///
    /// The Home gets plain values and the navigator itself, not the
    /// navigator as an observed object: hidden under another section, it is
    /// then not drawn again at each section change, push or pop there.
    private func sectionPage(depth: Int) -> some View {
        let showsHome = navigator.section == .home
        return ZStack {
            if navigator.keepsHome {
                MacHomeView(isShown: showsHome, isFront: showsHome && depth == 0, navigator: navigator)
                    // Hidden, its cards stop following the pointer: they
                    // would cost at each frame of the page scrolled over it.
                    .environment(\.homeTracksPointer, showsHome)
                    .modifier(MacKeptPageSize(isShown: showsHome))
                    .environment(\.homeArtworkHidden, !showsHome)
                    .opacity(showsHome ? 1 : 0)
                    .allowsHitTesting(showsHome)
                    .disabled(!showsHome)
                    .accessibilityHidden(!showsHome)
            }
            // Movies and Shows: kept alive once shown, as the Home.
            ForEach([MacSection.movies, .shows], id: \.self) { grid in
                if navigator.keptGrids.contains(grid) || navigator.section == grid {
                    let shown = navigator.section == grid
                    catalogGrid(grid, isShown: shown)
                        .modifier(MacKeptPageSize(isShown: shown))
                        .environment(\.homeArtworkHidden, !shown)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        .disabled(!shown)
                        .accessibilityHidden(!shown)
                }
            }
            if !showsHome, !navigator.section.isCatalogGrid { sectionRoot(navigator.section) }
        }
        // Black from the window's first frame, under every section: no
        // grey flash before the Home's page (or its placeholders) arrives.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(HomePalette.background.ignoresSafeArea())
        // The window's title is the section's: the Home and the grids set
        // none of their own (hidden, it would still be their page's), the
        // other pages set this same one.
        .navigationTitle(navigator.section.title)
    }

    /// The page of a sidebar section other than the Home.
    @ViewBuilder
    private func sectionRoot(_ section: MacSection) -> some View {
        switch section {
        case .home:
            // Drawn by `sectionPage`, under the others.
            EmptyView()
        case .movies, .shows:
            // Drawn by `sectionPage`, kept alive (`catalogGrid`).
            EmptyView()
        case .watchlist:
            MacWatchlistView()
        case .downloads:
            MacDownloadsView()
        case .search:
            MacSearchView(model: navigator.search, focusRequest: navigator.searchFocusRequest)
        }
    }

    /// The Movies or Shows grid.
    @ViewBuilder
    private func catalogGrid(_ section: MacSection, isShown: Bool) -> some View {
        if section == .movies {
            MacCatalogGridView(model: navigator.movies, title: section.title, systemImage: "film", isShown: isShown)
        } else {
            MacCatalogGridView(model: navigator.shows, title: section.title, systemImage: "tv", isShown: isShown)
        }
    }

    /// The page a `MacRoute` names.
    @ViewBuilder
    private func destination(for route: MacRoute) -> some View {
        switch route {
        // A placeholder with the IMDb id: the page loads the real title,
        // then does what it was opened for (`MediaPageRequest`).
        case .movie(let id, let title, let request):
            MacGlassDetailScreen(media: Movie(title: title.isEmpty ? id : title, id: id), request: request)
        case .show(let id, let title, let request):
            MacGlassDetailScreen(media: Show(title: title.isEmpty ? id : title, id: id), request: request)
        case .shelf(let id):
            MacShelfGridView(shelfID: id, navigator: navigator)
        case .person(let name, let imdbId, let tmdbId):
            MacPersonGridView(person: Actor(name: name, imdbId: imdbId, tmdbId: tmdbId))
        }
    }

    /// What every page of the stack gets. A page covered by a pushed one
    /// gets no onDisappear, nor onAppear when it is on top again (Back) —
    /// the section's page neither when the stack is popped to it: they
    /// follow the stack's depth instead. Set on each destination: a value
    /// set around the NavigationStack (or on its root) does not reach the
    /// pushed pages — the window's objects are passed the same way.
    private func page<Content: View>(_ content: Content, depth: Int) -> some View {
        content
            .environment(\.macStackDepth, depth)
            .environmentObject(navigator)
            .environment(\.macWindowNavigator, navigator)
            .environmentObject(navigator.library)
    }

    #if DEBUG
    /// `-PTDebugSection`, `-PTDebugSearch`, then `-PTDebugOpenMovie` /
    /// `-PTDebugOpenShow` / `-PTDebugOpenRoute` (pushed once the section
    /// change has emptied the stack; never plays), `-PTDebugOpenURL` (a
    /// link, as `onOpenURL` gets it), `-PTDebugTour`, then the window size
    /// and snapshot hooks (MacDebugHooks).
    @MainActor
    private func runDebugHooks() async {
        await MacDebugHooks.prepareWindow()
        // `-PTDebugPlayTorrent <file>` (BoundedStorageDebugHooks): the
        // player on a local .torrent, as a placeholder movie.
        // `-PTDebugPlayEpisode S01E01` (UpNextDebugHooks): an episode of the
        // made-up show instead, for episode chaining.
        if let episode = MacUpNextDebug.playback {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            debugPlayback = episode
        } else if let file = BoundedStorageDebugHooks.torrentFile {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            print("[BoundedDebug] playing \(file)")
            debugPlayback = MacPendingPlayback(torrent: Torrent(url: file, quality: "1080p"),
                                               media: Movie(title: "Bounded storage test", id: "tt0000000"),
                                               title: "Bounded storage test")
        }
        if let requested = MacDebugHooks.section { navigator.select(requested) }
        if let query = MacDebugHooks.searchQuery {
            navigator.focusSearch()
            navigator.search.text = query
        }
        if let media = MacDebugHooks.media {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if let movie = media as? Movie {
                navigator.open(movie)
            } else if let show = media as? Show {
                navigator.open(show)
            }
        }
        if let route = MacDebugHooks.route {
            try? await Task.sleep(nanoseconds: 600_000_000)
            navigator.open(route)
        }
        if let url = MacDebugHooks.url {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            print("[MacDebug] link \(url.absoluteString): \(navigator.open(url: url) ? "opened" : "refused")")
        }
        await MacDebugHooks.runTour(navigator)
        MacDebugHooks.scheduleSnapshot()
    }
    #endif
}

// MARK: - Kept pages

/// A page kept alive under the section on screen (the Home, the Movies and
/// Shows grids): hidden, it keeps the size it was last shown at. A window
/// resized meanwhile — dragged, tiled, put in full screen — lays out the
/// page on screen only, not every hidden page under it at each frame. Shown
/// again, the page takes the window's size (once).
private struct MacKeptPageSize: ViewModifier {
    let isShown: Bool
    @State private var shownSize = MacKeptSize()

    func body(content: Content) -> some View {
        let frozen = isShown ? nil : shownSize.value
        content
            // The page's own size: it follows the window only while shown.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [shownSize] size in
                if isShown { shownSize.value = size }
            }
            .frame(width: frozen?.width, height: frozen?.height)
            // Hidden in a smaller window, it overflows to the bottom right,
            // where nothing shows it: the window's page is not moved.
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, minHeight: 0, idealHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The size a kept page was last shown at. Not observed: written while the
/// window is resized, read when the page is hidden.
private final class MacKeptSize {
    var value: CGSize?
}

// MARK: - The window

/// The AppKit window the main scene's content is drawn in, as soon as it has
/// one (put by `MacMainWindowScene`, around « Who's Watching? » and the root
/// view alike).
/// Tells a window's navigator its window (`MacNavigator.window`).
private struct MacNavigatorWindowReader: NSViewRepresentable {
    let navigator: MacNavigator

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.navigator = navigator
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        weak var navigator: MacNavigator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { navigator?.window = window }
        }

        /// Never a click's target.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct MacWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> ReaderView { ReaderView() }
    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            MacWindowReader.prepare(window)
        }

        /// Never a click's target.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The window is black under everything (the pages are): not the
    /// system's dark grey, in a first frame or round the sidebar. It is not
    /// restorable on macOS 14 (macOS 15+: the scene's
    /// `restorationBehavior(.disabled)`), and the safety net knows it is one
    /// of the app's main windows (`MacWindowNet`).
    @MainActor
    static func prepare(_ window: NSWindow) {
        window.backgroundColor = .black
        if #unavailable(macOS 15.0) { window.isRestorable = false }
        MacWindowNet.register(window)
        #if DEBUG
        MacFirstPaintProbe.start(window)
        #endif
    }
}

#if DEBUG
/// `-PTDebugFirstPaint <directory>` (with a MacDebugHooks argument, so that
/// the run is a verification run): the window as the window server has it
/// — the pixels on screen — from the moment the root view is put in it, at
/// 0, 50, 100, 200, 400 and 800 ms, into `<directory>/fp-<ms>.png`. Earlier
/// than the snapshot hooks, which start once the window's task runs.
@MainActor
enum MacFirstPaintProbe {
    private static var started = false

    static func start(_ window: NSWindow) {
        guard MacDebugHooks.isActive, !started,
              let directory = UserDefaults.standard.string(forKey: "PTDebugFirstPaint") else { return }
        started = true
        let folder = URL(fileURLWithPath: directory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let launch = processStart ?? Date()
        print("[FirstPaint] window #\(window.windowNumber) put in at \(String(format: "%.3f", Date().timeIntervalSince(launch))) s after the launch")
        for ms in [0, 50, 100, 200, 400, 800] {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) {
                let url = folder.appendingPathComponent("fp-\(ms).png")
                guard let image = windowServerImage(of: window), image.width > 1 else {
                    print("[FirstPaint] \(ms) ms: no image from the window server (on screen: \(window.isVisible))")
                    return
                }
                let rep = NSBitmapImageRep(cgImage: image)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
                print("[FirstPaint] \(ms) ms (\(String(format: "%.3f", Date().timeIntervalSince(launch))) s after the launch): \(image.width)×\(image.height) → \(url.lastPathComponent)")
            }
        }
    }

    /// When this process started (the kernel's record of it).
    private static var processStart: Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    /// CGWindowListCreateImage of the app's own window, looked up at run
    /// time (the macOS 15+ SDKs mark it unavailable), as MacDebugHooks does.
    private typealias WindowImageFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    static func windowServerImage(of window: NSWindow) -> CGImage? {
        guard window.windowNumber > 0, let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: WindowImageFunction.self)
        return create(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue()
    }
}
#endif

// MARK: - Stack depth

private struct MacStackDepthKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// How many pages are pushed over the section's page (0 = it is on
    /// top). In a NavigationSplitView's NavigationStack (seen on macOS
    /// 27), pushing a page over another does not call the covered page's
    /// onDisappear, and popping back does not call its onAppear (nor the
    /// section page's, popped back to it): a view that must know whether
    /// it is on top compares this with its own depth. MacRootView sets it
    /// on the section's page and on each pushed page.
    var macStackDepth: Int {
        get { self[MacStackDepthKey.self] }
        set { self[MacStackDepthKey.self] = newValue }
    }
}
