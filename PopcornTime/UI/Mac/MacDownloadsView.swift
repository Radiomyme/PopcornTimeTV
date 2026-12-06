// MacDownloadsView.swift — offline downloads on the Mac: the Downloads
// section of the sidebar (its page and its badge), and the Download
// controls of a title page (the movie's button, an episode's mark and
// menu). The store, the folder and the texts are the Apple TV's and the
// iPhone's (`DownloadsStore`, `DownloadsCatalog`).
//
// The page, in the look of the Watchlist and the title pages: the title
// with Pause All and a storage capsule, then « Downloading » — a glass
// card of rows (still, title, one quiet line, the percentage, a slim bar,
// Pause / Resume and Delete) — and « Downloaded », a grid of posters that
// play on a click, offline. A download keeps going with the window closed
// (`DownloadsStore.updateActivity` keeps the Mac awake while one runs).

import SwiftUI
import AppKit
import Combine
import PopcornKit

// MARK: - Page

struct MacDownloadsView: View {
    /// A downloaded title playing from its file. Presented from here, a view
    /// that does not follow the store: the player is not drawn again at each
    /// report of another download.
    @State private var playback: MacPendingPlayback?

    var body: some View {
        MacDownloadsPage(play: { playback = $0 })
            .sheet(item: $playback, onDismiss: { DownloadsStore.shared.refreshNow() }) { item in
                MacPlayerView(playback: item)
                    .frame(minWidth: 1024, minHeight: 576)
            }
    }
}

/// The page itself: it follows the store (two refreshes a second at most
/// while something downloads).
private struct MacDownloadsPage: View {
    @ObservedObject private var store = DownloadsStore.shared
    @EnvironmentObject private var navigator: MacNavigator
    /// Plays a downloaded title (`MacDownloadsView` presents the player).
    let play: (MacPendingPlayback) -> Void
    /// Delete asks first (`MacDownloadDeleteAlert`).
    @State private var deleteID: String?
    /// A Resume or Retry on a hotspot or in Low Data Mode with the setting
    /// off: held while the question shows (`downloadNetworkQuestion`).
    @State private var networkDownload: DownloadNetworkAction?
    /// A download that could not go on: why (not enough space).
    @State private var notice: String?
    /// Ratings learned since the page opened (a kids profile's rows).
    @State private var ratingsLearned = 0
    private let text = DownloadsText()

    static let sideInset: CGFloat = 52

    /// Every download, or a kids profile's — the titles rated for it.
    private var entries: [DownloadsEntry] {
        _ = ratingsLearned
        return DownloadsCatalog.visible(store.entries, restriction: ContentRestriction.current)
    }

    var body: some View {
        let entries = entries
        let sections = DownloadsCatalog.sections(entries)
        Group {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label { Text("Downloads Empty") } icon: { Image(systemName: "arrow.down.circle") }
                } description: {
                    Text("Movies and episodes you download will show up here.")
                }
                .accessibilityIdentifier("Downloads.Empty")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        header(sections.active)
                        if !sections.active.isEmpty {
                            activeSection(sections.active)
                        }
                        if !sections.finished.isEmpty {
                            finishedSection(sections.finished)
                        }
                        Text(verbatim: text.deviceString("Downloads.Footer"))
                            .font(MacGlassFont.caption)
                            .foregroundStyle(GlassPalette.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Self.sideInset)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .macPageBackground()
        .navigationTitle(Text("Downloads"))
        .modifier(MacNoBarTitle())
        .onAppear {
            store.refreshNow()
            store.measureStorage()
        }
        // A kids profile: its titles shown as their ratings come.
        .onReceive(NotificationCenter.default.publisher(for: ContentRatingStore.didChangeNotification)) { _ in
            if ContentRestriction.current != nil { ratingsLearned += 1 }
        }
        .modifier(MacDownloadDeleteAlert(id: $deleteID) { store.delete($0) })
        .downloadNetworkQuestion($networkDownload) { notice = $0 }
        .alert(Text("Downloads.NoSpace.Title"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: notice ?? "")
        }
        .accessibilityIdentifier("Downloads.Page")
    }

    // MARK: Header

    private func header(_ active: [DownloadsEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Downloads")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(GlassPalette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 16)
                // One button that changes its words.
                let running = active.contains(where: \.isRunning)
                if running || active.contains(where: { $0.phase == .paused }) {
                    Button {
                        if running {
                            store.pauseAll()
                        } else {
                            runDownloadAction({ store.resumeAll() }, pending: $networkDownload) { notice = $0 }
                        }
                    } label: {
                        Label(text.localize(running ? "Downloads.PauseAll" : "Downloads.ResumeAll"),
                              systemImage: running ? "pause.fill" : "arrow.down")
                            .font(MacGlassFont.bodyEmphasis)
                            .padding(.horizontal, 2)
                    }
                    .glassActionStyle()
                    .controlSize(.large)
                    .fixedSize()
                    .accessibilityIdentifier(running ? "Downloads.PauseAll" : "Downloads.ResumeAll")
                }
            }
            if let free = store.freeBytes {
                let used = store.usedBytes ?? 0
                MacDownloadsStorageGauge(used: used, free: free, caption: text.storageCaption(used: used, free: free))
                    .accessibilityIdentifier("Downloads.Storage")
            }
        }
        .padding(.horizontal, Self.sideInset)
    }

    // MARK: Downloading

    private func activeSection(_ entries: [DownloadsEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Downloads.Section.Downloading")
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 1)
                            .padding(.leading, 16 + MacDownloadsRow.stillWidth + 18)
                            .padding(.trailing, 16)
                    }
                    MacDownloadsRow(entry: entry, text: text) { action in perform(action, on: entry) }
                        .contextMenu { contextMenu(for: entry) }
                        .accessibilityIdentifier("Downloads.Row.\(entry.id)")
                }
            }
            .padding(6)
            .glassPanel(cornerRadius: MacGlassMetrics.cardCorner + 4)
            .padding(.horizontal, Self.sideInset)
        }
    }

    // MARK: Downloaded

    private func finishedSection(_ entries: [DownloadsEntry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Downloads.Section.Downloaded")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: MacGlassMetrics.posterWidth, maximum: 190), spacing: 22,
                                         alignment: .top)],
                      alignment: .leading, spacing: 26) {
                ForEach(entries) { entry in
                    MacDownloadedPoster(entry: entry, text: text) { playDownload(entry) }
                        .contextMenu { contextMenu(for: entry) }
                        .accessibilityIdentifier("Downloads.Row.\(entry.id)")
                }
            }
            .padding(.horizontal, Self.sideInset)
        }
    }

    private func sectionTitle(_ key: String) -> some View {
        Text(verbatim: text.localize(key))
            .font(MacGlassFont.sectionTitle)
            .foregroundStyle(GlassPalette.primaryText)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, Self.sideInset)
    }

    @ViewBuilder
    private func contextMenu(for entry: DownloadsEntry) -> some View {
        ForEach(DownloadsCatalog.actions(for: entry).filter { $0 != .delete }, id: \.self) { action in
            Button(text.title(of: action)) { perform(action, on: entry) }
        }
        Divider()
        if let titleID = entry.titleID {
            Button(text.localize("Downloads.Action.Page")) { openPage(of: entry, titleID: titleID) }
        }
        if let file = store.fileURL(of: entry.id) {
            Button(text.localize("Downloads.Action.Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
        Divider()
        Button(text.title(of: .delete), role: .destructive) { deleteID = entry.id }
    }

    // MARK: Actions

    private func perform(_ action: DownloadsAction, on entry: DownloadsEntry) {
        switch action {
        case .play: playDownload(entry)
        case .pause: store.pause(entry.id)
        case .resume: runDownloadAction({ store.resume(entry.id) }, pending: $networkDownload) { notice = $0 }
        case .retry: runDownloadAction({ store.retry(entry.id) }, pending: $networkDownload) { notice = $0 }
        case .delete: deleteID = entry.id
        case .showDownloads: break
        }
    }

    /// A downloaded title from its file, in the player (`MacPlayerController`
    /// finds the download by the title's id: no torrent, no network).
    private func playDownload(_ entry: DownloadsEntry) {
        guard entry.phase == .finished, store.finishedDownload(of: entry.id) != nil,
              let media = store.media(of: entry.id) else { return }
        let title = [text.title(of: entry), text.episodeCode(of: entry)].compactMap { $0 }.joined(separator: " — ")
        play(MacPendingPlayback(torrent: store.release(of: entry.id), media: media, title: title))
    }

    /// The movie's page, or the show's an episode belongs to.
    private func openPage(of entry: DownloadsEntry, titleID: String) {
        switch entry.kind {
        case .movie: navigator.open(.movie(id: titleID, title: entry.title))
        case .episode(let show, _, _): navigator.open(.show(id: titleID, title: show))
        }
    }
}

/// « Downloads take 3.4 GB · 21 GB free », beside a slim capsule of the
/// downloads' share of the disk.
private struct MacDownloadsStorageGauge: View {
    let used: Int64
    let free: Int64
    let caption: String

    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { geometry in
                let share = Double(used) / Double(max(used + free, 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(GlassPalette.accent)
                        .frame(width: max(4, geometry.size.width * CGFloat(min(max(share, 0), 1))))
                }
            }
            .frame(width: 150, height: 6)
            .accessibilityHidden(true)
            Text(verbatim: caption)
                .font(MacGlassFont.caption)
                .foregroundStyle(GlassPalette.secondaryText)
                .monospacedDigit()
        }
    }
}

/// A row of « Downloading »: the still, the title (an episode's code beside
/// it, quieter), one quiet line, the percentage, a slim bar, then Pause /
/// Resume / Try Again and Delete.
private struct MacDownloadsRow: View {
    let entry: DownloadsEntry
    let text: DownloadsText
    let perform: (DownloadsAction) -> Void

    static let stillWidth: CGFloat = 128

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            GlassRemoteImage(url: entry.stillURL ?? entry.artworkURL,
                             alternates: [entry.artworkURL].compactMap { $0 },
                             maxPixelSize: Self.stillWidth * 2) {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: entry.kind == .movie ? "film" : "tv")
                        .font(.system(size: 20, weight: .medium))
                        .opacity(0.4)
                }
            }
            .frame(width: Self.stillWidth, height: Self.stillWidth * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        (Text(verbatim: text.title(of: entry))
                            + Text(verbatim: text.episodeCode(of: entry).map { "   " + $0 } ?? "")
                                .foregroundStyle(GlassPalette.tertiaryText))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(GlassPalette.primaryText)
                            .lineLimit(1)
                        Text(verbatim: text.detail(of: entry))
                            .font(MacGlassFont.caption)
                            .foregroundStyle(GlassPalette.tertiaryText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    trailing
                }
                if showsBar {
                    MacDownloadsBar(progress: entry.progress, active: entry.phase == .downloading)
                }
            }

            HStack(spacing: 8) {
                ForEach(DownloadsCatalog.actions(for: entry), id: \.self) { action in
                    Button { perform(action) } label: {
                        Image(systemName: Self.symbol(of: action))
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 16, height: 16)
                    }
                    .buttonBorderShape(.circle)
                    .glassActionStyle()
                    .controlSize(.large)
                    .help(Text(verbatim: text.title(of: action)))
                    .accessibilityLabel(Text(verbatim: text.title(of: action)))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: [text.title(of: entry), text.episodeCode(of: entry), text.status(of: entry)]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    static func symbol(of action: DownloadsAction) -> String {
        switch action {
        case .play: return "play.fill"
        case .pause: return "pause.fill"
        case .resume: return "arrow.down"
        case .retry: return "arrow.clockwise"
        case .delete: return "xmark"
        case .showDownloads: return "arrow.down.circle"
        }
    }

    /// The state at a glance: the percentage, a spinner while it looks for
    /// its sources, a mark when it failed.
    @ViewBuilder private var trailing: some View {
        switch entry.phase {
        case .downloading, .paused:
            Text(verbatim: text.percent(entry.progress))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(GlassPalette.primaryText)
                .monospacedDigit()
                .opacity(entry.phase == .paused ? 0.55 : 1)
        case .waiting:
            MacGlassSpinner(diameter: 16, color: .white)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(GlassPalette.accent)
        case .finished:
            EmptyView()
        }
    }

    private var showsBar: Bool {
        switch entry.phase {
        case .downloading, .paused, .waiting: return true
        case .failed, .finished: return false
        }
    }
}

/// The row's bar: the app's red while it downloads, neutral while paused.
private struct MacDownloadsBar: View {
    let progress: Double
    let active: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(active ? AnyShapeStyle(GlassPalette.accent) : AnyShapeStyle(Color.white.opacity(0.45)))
                    .frame(width: max(4, geometry.size.width * CGFloat(min(max(progress, 0), 1))))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// A poster of « Downloaded »: a click plays it, from its file.
private struct MacDownloadedPoster: View {
    let entry: DownloadsEntry
    let text: DownloadsText
    let play: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: play) {
                GlassRemoteImage(url: entry.artworkURL, maxPixelSize: 190 * 2) {
                    ZStack {
                        Color.white.opacity(0.08)
                        Text(verbatim: text.title(of: entry))
                            .font(MacGlassFont.captionBold)
                            .foregroundStyle(GlassPalette.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(12)
                    }
                }
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: MacGlassMetrics.posterCorner, style: .continuous))
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(.black.opacity(0.45)))
                        .opacity(isHovering ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: isHovering)
                }
            }
            .buttonStyle(MacGlassHoverButtonStyle())
            .onHover { isHovering = $0 }
            .help(Text(verbatim: text.title(of: .play)))
            .accessibilityLabel(Text(verbatim: [text.title(of: entry), text.episodeCode(of: entry), text.status(of: entry)]
                .compactMap { $0 }.joined(separator: ", ")))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: text.title(of: entry))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GlassPalette.primaryText)
                    .lineLimit(1)
                Text(verbatim: [text.episodeCode(of: entry), text.status(of: entry)]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(MacGlassFont.small)
                    .foregroundStyle(GlassPalette.tertiaryText)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Sidebar badge

/// The Downloads row of the sidebar: how many downloads run or wait. Only
/// that row follows the store, and only its count (not each progress tick).
struct MacDownloadsBadge: ViewModifier {
    let section: MacSection

    func body(content: Content) -> some View {
        if section == .downloads {
            content.modifier(Count())
        } else {
            content
        }
    }

    private struct Count: ViewModifier {
        @State private var count = DownloadsStore.shared.activeCount

        func body(content: Content) -> some View {
            content
                .badge(count)
                .onReceive(DownloadsStore.shared.$entries.map(DownloadsCatalog.activeCount).removeDuplicates()) { count = $0 }
        }
    }
}

// MARK: - Title page controls

/// Delete asks first: the title, what it frees (or that it stops), Delete.
struct MacDownloadDeleteAlert: ViewModifier {
    @Binding var id: String?
    let delete: (String) -> Void

    func body(content: Content) -> some View {
        let text = DownloadsText()
        let entry = id.flatMap { DownloadsStore.shared.entry($0) }
        content.alert(Text("Delete Download"),
                      isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }),
                      presenting: entry) { entry in
            Button("Delete", role: .destructive) { delete(entry.id) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(verbatim: [text.title(of: entry), text.episodeCode(of: entry)].compactMap { $0 }.joined(separator: " — ")
                 + "\n" + text.deleteMessage(of: entry))
        }
    }
}

/// The items of a download's menu (an episode's context menu, the movie's
/// button's): Download, Pause / Resume, Try Again or another release, Stop
/// or Delete, Show in Downloads. Stop and Delete go through
/// `perform(.delete)`, which asks first.
struct MacDownloadMenuItems: View {
    let state: GlassDownloadState
    /// The releases to choose from, then the download (`DownloadsStore.start`).
    let start: () -> Void
    let perform: (DownloadsAction) -> Void

    var body: some View {
        switch state {
        case .idle:
            Button(action: start) { Label("Download", systemImage: "arrow.down.circle") }
        case .failed:
            Button { perform(.retry) } label: { Label("Try Again", systemImage: "arrow.clockwise") }
            Button(action: start) { Label("Sources.Choose", systemImage: "list.bullet") }
            Button(role: .destructive) { perform(.delete) } label: { Label("Delete Download", systemImage: "trash") }
        case .pending:
            Button(role: .destructive) { perform(.delete) } label: { Label("Stop Download", systemImage: "xmark") }
        case .downloading:
            Button { perform(.pause) } label: { Label("Pause", systemImage: "pause.fill") }
            Button(role: .destructive) { perform(.delete) } label: { Label("Stop Download", systemImage: "xmark") }
        case .paused:
            Button { perform(.resume) } label: { Label("Resume", systemImage: "arrow.down") }
            Button(role: .destructive) { perform(.delete) } label: { Label("Stop Download", systemImage: "xmark") }
        case .downloaded:
            Button(role: .destructive) { perform(.delete) } label: { Label("Delete Download", systemImage: "trash") }
        }
        if state != .idle {
            Button { perform(.showDownloads) } label: {
                Label("Downloads.Action.Show", systemImage: "arrow.down.circle")
            }
        }
    }
}

/// The movie's Download button, beside Watchlist: a glass circle with the
/// download's ring. Idle, a click chooses the release and starts it; then
/// a click shows where it is and what can be done (a popover).
struct MacGlassDownloadControl: View {
    let state: GlassDownloadState
    let mediaID: String
    let title: String
    /// Idle: the release sheet, then the download (`GlassDetailActions.download`).
    let start: () -> Void
    /// Pause, Resume, Delete, Show in Downloads (`MacGlassPageState.downloadAction`).
    let menu: (_ id: String, _ action: DownloadsAction) -> Void

    @State private var isHovering = false
    @State private var showsPopover = false
    @State private var deleteID: String?

    static func caption(_ state: GlassDownloadState) -> Text {
        let text = DownloadsText()
        switch state {
        case .idle: return Text("Download")
        case .failed: return Text("Download Failed")
        case .pending: return Text("Pending")
        case .downloading(let p): return Text("Downloading") + Text(verbatim: "  " + text.percent(p))
        case .paused(let p): return Text("Paused") + Text(verbatim: "  " + text.percent(p))
        case .downloaded: return Text("Downloaded")
        }
    }

    static func symbol(_ state: GlassDownloadState) -> String {
        switch state {
        case .idle, .pending, .downloading: return "arrow.down"
        case .paused: return "pause.fill"
        case .downloaded: return "arrow.down.to.line"
        case .failed: return "exclamationmark.arrow.circlepath"
        }
    }

    var body: some View {
        let caption = Self.caption(state)
        let ringed = state.progress != nil || state == .pending
        Button {
            if state == .idle { start() } else { showsPopover = true }
        } label: {
            Image(systemName: Self.symbol(state))
                .font(.system(size: ringed ? 13 : 17, weight: .bold))
                .foregroundStyle(state == .downloaded || state == .failed ? AnyShapeStyle(GlassPalette.accent)
                                                                          : AnyShapeStyle(.primary))
                .frame(width: 24, height: 24)
                .overlay {
                    GlassDownloadRing(state: state, lineWidth: 2.5)
                        .frame(width: 30, height: 30)
                }
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonBorderShape(.circle)
        .glassActionStyle()
        .controlSize(.extraLarge)
        .help(caption)
        .onHover { isHovering = $0 }
        .overlay(alignment: .bottom) {
            caption
                .font(MacGlassFont.small)
                .foregroundStyle(GlassPalette.primaryText)
                .monospacedDigit()
                .fixedSize()
                .shadow(color: .black.opacity(0.7), radius: 5, y: 1)
                .offset(y: 24)
                .opacity(isHovering || showsPopover ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isHovering)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
            MacDownloadPopover(mediaID: mediaID, title: title, chooseRelease: {
                showsPopover = false
                start()
            }) { action in
                showsPopover = false
                menu(mediaID, action)
            }
        }
        .contextMenu {
            MacDownloadMenuItems(state: state, start: start) { action in
                if action == .delete { deleteID = mediaID } else { menu(mediaID, action) }
            }
        }
        .modifier(MacDownloadDeleteAlert(id: $deleteID) { menu($0, .delete) })
        .accessibilityLabel(caption)
        .accessibilityIdentifier("Detail.Download")
    }
}

/// Where a download is, live, and what can be done with it; Delete asks in
/// place (the popover stays).
private struct MacDownloadPopover: View {
    @ObservedObject private var store = DownloadsStore.shared
    let mediaID: String
    let title: String
    /// A failed download: another release (`DownloadsStore.start` replaces it).
    let chooseRelease: () -> Void
    let perform: (DownloadsAction) -> Void

    @State private var confirmsDelete = false
    private let text = DownloadsText()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(2)
            if let entry = store.entry(mediaID) {
                Text(verbatim: text.status(of: entry))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if entry.isActive, entry.phase != .waiting {
                    ProgressView(value: min(max(entry.progress, 0), 1))
                        .tint(GlassPalette.accent)
                }
                if confirmsDelete {
                    Text(verbatim: text.deleteMessage(of: entry))
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Cancel") { confirmsDelete = false }
                            .keyboardShortcut(.cancelAction)
                        Button(text.title(of: .delete), role: .destructive) { perform(.delete) }
                    }
                } else {
                    // The link beside the buttons, or under them when the
                    // language makes them too wide.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            buttons(for: entry)
                            Spacer(minLength: 12)
                            showDownloads
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) { buttons(for: entry) }
                            showDownloads
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 330, alignment: .leading)
    }

    @ViewBuilder private func buttons(for entry: DownloadsEntry) -> some View {
        ForEach(DownloadsCatalog.actions(for: entry), id: \.self) { action in
            Button(text.title(of: action), role: action == .delete ? .destructive : nil) {
                if action == .delete { confirmsDelete = true } else { perform(action) }
            }
            // A failed download: another release, beside Try Again.
            if action == .retry {
                Button("Sources.Choose", action: chooseRelease)
            }
        }
    }

    private var showDownloads: some View {
        Button(text.title(of: .showDownloads)) { perform(.showDownloads) }
            .buttonStyle(.link)
    }
}

/// An episode's still, downloaded or downloading: a small mark in its top
/// leading corner (its ring while it downloads).
struct MacEpisodeDownloadMark: View {
    let state: GlassDownloadState

    var body: some View {
        if state != .idle {
            Image(systemName: MacGlassDownloadControl.symbol(state))
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(state == .downloaded || state == .failed ? AnyShapeStyle(GlassPalette.accent)
                                                                                    : AnyShapeStyle(Color.black.opacity(0.55))))
                .overlay { GlassDownloadRing(state: state, lineWidth: 2).padding(1) }
                .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                .padding(8)
                .accessibilityHidden(true)
        }
    }
}
