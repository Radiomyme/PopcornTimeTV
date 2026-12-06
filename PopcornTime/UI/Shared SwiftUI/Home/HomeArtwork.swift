// HomeArtwork.swift — an image of the Home (iOS and macOS): the first of
// several addresses that answers, drawn in a box whose size never depends
// on it. Through the Glass pages' cache (`GlassImageCache`: decoded once at
// the size drawn, kept in memory, one request per address), so a card that
// scrolls back in shows its artwork at once.
//
// Several addresses because the sources' artwork is not always there: an
// episode's still may answer 404 (then the show's backdrop), a title may
// have no logo (then its name in text: the placeholder is told so).
//
// The size drawn can grow while the image shows (a Mac window made larger
// or full screen, moved to a Retina screen): the picture is then loaded
// again at the new size and replaces the shown one without a fade — once
// its page shows, for a page kept alive hidden (`homeArtworkHidden`).
import Foundation
import SwiftUI
import PopcornKit

struct HomeArtwork<Placeholder: View>: View {
    /// Best first.
    let urls: [URL]
    /// Longest side to decode, in pixels.
    let maxPixelSize: CGFloat
    var contentMode: ContentMode = .fill
    var alignment: Alignment = .center
    /// A backdrop made of tiles (`HomeCollage`) is passed over like an
    /// address that gives nothing (the carousel's, as on the Apple TV).
    var rejectsMontages = false
    /// Drawn until an image arrives. `failed`: none of the addresses gave
    /// one — what stands in for the artwork for good.
    @ViewBuilder var placeholder: (_ failed: Bool) -> Placeholder

    @State private var image: GlassPlatformImage?
    @State private var loaded: [URL] = []
    /// The address the shown picture came from, and the size step it was
    /// decoded for (`ArtworkNeed.step`).
    @State private var source: URL?
    @State private var step = 0
    @State private var failed = false
    /// A row of the Mac's Home far below what shows (`HomeRowNearness`).
    @Environment(\.homeArtworkDeferred) private var deferred
    /// A page of the Mac kept alive under another one (`MacRootView`).
    @Environment(\.homeArtworkHidden) private var hidden

    init(urls: [URL], maxPixelSize: CGFloat, contentMode: ContentMode = .fill, alignment: Alignment = .center,
         rejectsMontages: Bool = false, @ViewBuilder placeholder: @escaping (_ failed: Bool) -> Placeholder) {
        self.urls = urls
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
        self.alignment = alignment
        self.rejectsMontages = rejectsMontages
        self.placeholder = placeholder
        // Already decoded: no placeholder, no fade (a recycled card).
        let hit = urls.lazy.compactMap { url in
            Self.cached(url, maxPixelSize: maxPixelSize, rejectsMontages: rejectsMontages).map { (url, $0) }
        }.first
        _image = State(initialValue: hit?.1)
        _loaded = State(initialValue: hit == nil ? [] : urls)
        _source = State(initialValue: hit?.0)
        _step = State(initialValue: ArtworkNeed.step(ofSide: maxPixelSize))
    }

    private var shown: GlassPlatformImage? { loaded == urls ? image : nil }

    var body: some View {
        ZStack(alignment: alignment) {
            if let shown {
                Image(glassImage: shown)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder(failed && loaded == urls)
                    .transition(.opacity)
            }
        }
        // Started again when the addresses change, or the size drawn moves
        // to another step (not at every point of a live resize), or the
        // page of a shown picture comes back (a sharper one may be due).
        .task(id: Load(urls: urls, step: ArtworkNeed.step(ofSide: maxPixelSize), waits: shown != nil && hidden)) {
            await load()
        }
        .onChange(of: deferred || hidden) { _, behind in
            // The row came near, the page shows again: its loads go ahead
            // of the other rows' and pages'.
            guard !behind, shown == nil else { return }
            let need = ArtworkNeed(longestSide: maxPixelSize)
            urls.forEach { GlassImageCache.shared.promote($0, need: need) }
        }
    }

    private struct Load: Equatable {
        let urls: [URL]
        let step: Int
        /// A shown picture on a hidden page: no sharper one until it shows.
        let waits: Bool
    }

    @MainActor
    private func load() async {
        let need = ArtworkNeed(longestSide: maxPixelSize)
        let wanted = ArtworkNeed.step(ofSide: maxPixelSize)
        if loaded == urls, image != nil {
            // Shown: loaded again only for a larger step, on a page that
            // shows, once the size has settled (a live resize goes through
            // several), and swapped without a fade: the same picture,
            // sharper.
            guard wanted > step, !hidden, let source else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            if let sharper = await picture(source, need: need), !Task.isCancelled {
                image = sharper
                step = wanted
            }
            return
        }
        // None of the addresses gave a picture: asked again only when they
        // change, not at each size step (a source's route would be counted
        // down for nothing).
        if loaded == urls, failed { return }
        for url in urls {
            // Decoded meanwhile (a prefetch, another card): at once.
            if let hit = Self.cached(url, maxPixelSize: maxPixelSize, rejectsMontages: rejectsMontages) {
                show(hit, from: url, step: wanted, fades: false)
                return
            }
            let found = await picture(url, need: need)
            if Task.isCancelled { return }
            if let found {
                show(found, from: url, step: wanted, fades: true)
                return
            }
        }
        withAnimation(.easeOut(duration: 0.3)) {
            image = nil
            loaded = urls
            source = nil
            failed = true
        }
    }

    @MainActor
    private func show(_ picture: GlassPlatformImage, from url: URL, step: Int, fades: Bool) {
        let apply = {
            image = picture
            loaded = urls
            source = url
            self.step = step
            failed = false
        }
        if fades {
            withAnimation(.easeOut(duration: 0.3), apply)
        } else {
            apply()
        }
    }

    /// The picture of `url`; nil when it gives none, or is a montage this
    /// view turns away.
    @MainActor
    private func picture(_ url: URL, need: ArtworkNeed) async -> GlassPlatformImage? {
        let priority: ArtworkPriority = deferred || hidden ? .prefetch : .visible
        guard let image = await GlassImageCache.shared.image(for: url, need: need, priority: priority) else { return nil }
        guard rejectsMontages, let cgImage = image.glassCGImage else { return image }
        return await HomeMontages.shared.isMontage(cgImage, of: url) ? nil : image
    }

    /// The picture in memory for `url` at this size; for a view that turns
    /// montages away, only one already found not to be.
    private static func cached(_ url: URL, maxPixelSize: CGFloat, rejectsMontages: Bool) -> GlassPlatformImage? {
        if rejectsMontages, HomeMontages.shared.verdict(url) != false { return nil }
        return GlassImageCache.shared.cachedImage(for: url, maxPixelSize: maxPixelSize)
    }
}

/// What the backdrops tested this session were (`HomeCollage`): a montage
/// is not decoded and measured again at each turn of the carousel.
final class HomeMontages: @unchecked Sendable {
    static let shared = HomeMontages()

    private let lock = NSLock()
    private var verdicts: [URL: Bool] = [:]

    /// True: a montage; nil: not tested yet.
    func verdict(_ url: URL) -> Bool? {
        lock.withLock { verdicts[url] }
    }

    /// Whether `image`, the picture of `url`, is a montage: measured once,
    /// off the main thread.
    func isMontage(_ image: CGImage, of url: URL) async -> Bool {
        if let verdict = verdict(url) { return verdict }
        let isMontage = await Task.detached(priority: .utility) { HomeCollage.isCollage(image) }.value
        lock.withLock {
            if verdicts.count >= 2000 { verdicts.removeAll() }
            verdicts[url] = isMontage
        }
        return isMontage
    }

    /// Loads `url` for `need` behind every picture a screen waits for, and
    /// measures it: the carousel's next page is then shown at once.
    func prefetch(_ url: URL, need: ArtworkNeed) {
        guard verdict(url) == nil else { return }
        Task.detached(priority: .utility) { [self] in
            guard let image = await GlassImageCache.shared.image(for: url, need: need, priority: .prefetch),
                  let cgImage = image.glassCGImage else { return }
            _ = await isMontage(cgImage, of: url)
        }
    }
}

// MARK: - Rows far below, pages hidden

private struct HomeArtworkDeferredKey: EnvironmentKey {
    static let defaultValue = false
}

private struct HomeArtworkHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The artwork inside loads behind every picture a screen waits for
    /// (`ArtworkPriority.prefetch`): a row of the Mac's Home far below what
    /// shows (`HomeRowNearness`).
    var homeArtworkDeferred: Bool {
        get { self[HomeArtworkDeferredKey.self] }
        set { self[HomeArtworkDeferredKey.self] = newValue }
    }

    /// The artwork inside is on a page kept alive under another one (the
    /// Mac's Home and grids, `MacRootView`): its loads go behind the shown
    /// page's, and a picture shown is not loaded again sharper (the window
    /// resized meanwhile) until the page shows.
    var homeArtworkHidden: Bool {
        get { self[HomeArtworkHiddenKey.self] }
        set { self[HomeArtworkHiddenKey.self] = newValue }
    }
}

/// When a row of the Home counts as near. The Mac builds every row at once
/// (`HomePageStack`), so every card's artwork would start at launch with the
/// same priority as the cards on screen: a row more than a screen below the
/// visible part loads its artwork behind the rest until it comes near, and
/// only then is the shelf after it fetched ahead (`onNear`). Elsewhere the
/// page is lazy: a row is near when it appears.
struct HomeRowNearness: ViewModifier {
    /// The page's height: a row is near within one of it below what shows.
    let viewport: CGFloat
    let onNear: () -> Void

    #if os(macOS)
    @State private var isNear = false
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .environment(\.homeArtworkDeferred, !isNear)
            .background {
                // Measured until the row has been near once: it then stays
                // so (the page keeps its rows and their pictures).
                if !isNear {
                    Color.clear
                        .onGeometryChange(for: Bool.self) { [viewport] proxy in
                            HomeRowNearness.isNear(proxy.frame(in: .scrollView), viewport: viewport)
                        } action: { near in
                            guard near, !isNear else { return }
                            isNear = true
                            onNear()
                        }
                }
            }
        #else
        content.onAppear(perform: onNear)
        #endif
    }

    /// `frame`: the row in the page's scroll view (its visible part starts
    /// at 0).
    nonisolated static func isNear(_ frame: CGRect, viewport: CGFloat) -> Bool {
        frame.minY < viewport * 2 && frame.maxY > -viewport
    }
}
