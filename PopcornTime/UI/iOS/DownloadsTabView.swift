// DownloadsTabView.swift — offline downloads on the iPhone and the iPad: the
// Downloads tab (a list in the iOS way: what downloads, with its progress,
// then what is downloaded, which plays on a tap, offline) and the Download
// controls of a title's page (`MediaDetailView`). The store and the texts
// are the Apple TV's and the Mac's (`DownloadsStore`, `DownloadsCatalog`).
//
// iOS suspends the app soon after it leaves the screen: the downloads pause
// then and go on when it comes back (PopcornTorrent's manager does both);
// the tab's footer says so.
//
// On an iPhone (and an iPad in a narrow window) the tab bar keeps its five
// entries: Downloads opens from a button beside the gear of the root
// screens (`RootToolbar`) and is pushed on the tab in front.

import SwiftUI
import Combine
import PopcornKit

// MARK: - Tab

/// Downloads pushed on the tab in front (`AppRouter.showDownloads`).
struct DownloadsRoute: Hashable {}

struct DownloadsTabView: View {
    /// The Downloads tab's root (the gear, Settings); false when pushed on
    /// another tab's stack.
    var isRoot = true
    /// A downloaded title playing from its file. Presented from here, a view
    /// that does not follow the store: the player is not drawn again at each
    /// report of another download.
    @State private var player: OfflinePlayer?

    var body: some View {
        DownloadsList(isRoot: isRoot, play: { player = $0 })
            .fullScreenCover(item: $player, onDismiss: { DownloadsStore.shared.refreshNow() }) { request in
                OfflinePlayerCover(request: request) { player = nil }
            }
    }
}

/// The list itself: it follows the store (two refreshes a second at most
/// while something downloads).
private struct DownloadsList: View {
    let isRoot: Bool
    let play: (OfflinePlayer) -> Void
    @ObservedObject private var store = DownloadsStore.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.mediaStackTab) private var stackTab
    /// Delete asks first (`IOSDownloadDeleteAlert`).
    @State private var deleteID: String?
    /// A Resume or Retry on cellular data with the setting off: held while
    /// the question shows (`downloadNetworkQuestion`).
    @State private var networkDownload: DownloadNetworkAction?
    /// A download that could not go on: why (not enough space).
    @State private var notice: String?
    /// Ratings learned since the tab showed (a kids profile's rows).
    @State private var ratingsLearned = 0
    private let text = DownloadsText()

    /// Every download, or a kids profile's — the titles rated for it.
    private var entries: [DownloadsEntry] {
        _ = ratingsLearned
        return DownloadsCatalog.visible(store.entries, restriction: ContentRestriction.current)
    }

    var body: some View {
        let entries = entries
        let sections = DownloadsCatalog.sections(entries)
        List {
            if !sections.active.isEmpty {
                Section {
                    ForEach(sections.active) { entry in row(entry) }
                } header: {
                    Text(verbatim: text.localize("Downloads.Section.Downloading"))
                } footer: {
                    if sections.finished.isEmpty { footer }
                }
            }
            if !sections.finished.isEmpty {
                Section {
                    ForEach(sections.finished) { entry in row(entry) }
                } header: {
                    Text(verbatim: text.localize("Downloads.Section.Downloaded"))
                } footer: {
                    footer
                }
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label("Downloads Empty", systemImage: "arrow.down.circle")
                } description: {
                    Text("Movies and episodes you download will show up here.")
                }
                .accessibilityIdentifier("Downloads.Empty")
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            if isRoot { RootToolbar() }
            ToolbarItem(placement: isRoot ? .topBarLeading : .topBarTrailing) {
                // One button that changes its words.
                let running = sections.active.contains(where: \.isRunning)
                if running || sections.active.contains(where: { $0.phase == .paused }) {
                    Button(text.localize(running ? "Downloads.PauseAll" : "Downloads.ResumeAll")) {
                        if running {
                            store.pauseAll()
                        } else {
                            runDownloadAction({ store.resumeAll() }, pending: $networkDownload) { notice = $0 }
                        }
                    }
                    .accessibilityIdentifier(running ? "Downloads.PauseAll" : "Downloads.ResumeAll")
                }
            }
        }
        .onAppear {
            store.refreshNow()
            store.measureStorage()
            if !isRoot, let stackTab { router.downloadsAppeared(in: stackTab) }
        }
        .onDisappear {
            if !isRoot, let stackTab { router.downloadsDisappeared(in: stackTab) }
        }
        // A kids profile: its titles shown as their ratings come.
        .onReceive(NotificationCenter.default.publisher(for: ContentRatingStore.didChangeNotification)) { _ in
            if ContentRestriction.current != nil { ratingsLearned += 1 }
        }
        .modifier(IOSDownloadDeleteAlert(id: $deleteID))
        .downloadNetworkQuestion($networkDownload) { notice = $0 }
        .alert("Downloads.NoSpace.Title", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: notice ?? "")
        }
        .accessibilityIdentifier("Downloads.Page")
    }

    private func row(_ entry: DownloadsEntry) -> some View {
        Button { primary(entry) } label: {
            IOSDownloadsRow(entry: entry, text: text)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(text.title(of: .delete), role: .destructive) { deleteID = entry.id }
        }
        .contextMenu {
            ForEach(DownloadsCatalog.actions(for: entry).filter { $0 != .delete }, id: \.self) { action in
                Button(text.title(of: action)) { perform(action, on: entry) }
            }
            if store.media(of: entry.id) != nil {
                Button(text.localize("Downloads.Action.Page")) { openPage(of: entry) }
            }
            Button(text.title(of: .delete), role: .destructive) { deleteID = entry.id }
        }
        .accessibilityIdentifier("Downloads.Row.\(entry.id)")
    }

    /// The storage line and what happens to downloads on this device.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let free = store.freeBytes {
                Text(verbatim: text.storageCaption(used: store.usedBytes ?? 0, free: free))
                    .monospacedDigit()
                    .accessibilityIdentifier("Downloads.Storage")
            }
            Text(verbatim: text.deviceString("Downloads.Footer"))
        }
    }

    // MARK: Actions

    /// A tap: a downloaded title plays; a download pauses, resumes or tries again.
    private func primary(_ entry: DownloadsEntry) {
        switch entry.phase {
        case .finished: perform(.play, on: entry)
        case .downloading: perform(.pause, on: entry)
        case .paused: perform(.resume, on: entry)
        case .failed: perform(.retry, on: entry)
        case .waiting: break
        }
    }

    private func perform(_ action: DownloadsAction, on entry: DownloadsEntry) {
        switch action {
        case .play:
            guard let media = store.media(of: entry.id) else { return }
            let title = [text.title(of: entry), text.episodeCode(of: entry)].compactMap { $0 }.joined(separator: " — ")
            play(OfflinePlayer(media: media, title: title))
        case .pause: store.pause(entry.id)
        case .resume: runDownloadAction({ store.resume(entry.id) }, pending: $networkDownload) { notice = $0 }
        case .retry: runDownloadAction({ store.retry(entry.id) }, pending: $networkDownload) { notice = $0 }
        case .delete: deleteID = entry.id
        case .showDownloads: break
        }
    }

    /// The movie's page, or the show's an episode belongs to, on this
    /// stack (the Downloads tab's, or the tab it was pushed on).
    private func openPage(of entry: DownloadsEntry) {
        let tab = stackTab ?? .downloads
        switch store.media(of: entry.id) {
        case let movie as Movie: router.open(movie, in: tab)
        case let episode as Episode: if let show = episode.show { router.open(show, in: tab) }
        default: break
        }
    }
}

/// A row: the still, the title (an episode's code under it), one status
/// line, the bar while it downloads, and what a tap does at the end.
private struct IOSDownloadsRow: View {
    let entry: DownloadsEntry
    let text: DownloadsText

    var body: some View {
        HStack(spacing: 12) {
            GlassRemoteImage(url: entry.stillURL ?? entry.artworkURL,
                             alternates: [entry.artworkURL].compactMap { $0 },
                             maxPixelSize: 240) {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: entry.kind == .movie ? "film" : "tv")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: text.title(of: entry))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let subtitle = text.subtitle(of: entry) {
                    Text(verbatim: subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(verbatim: text.status(of: entry))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if showsBar {
                    ProgressView(value: min(max(entry.progress, 0), 1))
                        .tint(entry.phase == .downloading ? Color.accentColor : Color.secondary)
                        .padding(.top, 3)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// What a tap does: play, pause, resume, try again — a spinner while it
    /// looks for its sources.
    @ViewBuilder private var trailing: some View {
        switch entry.phase {
        case .finished:
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
        case .downloading:
            Image(systemName: "pause.circle").font(.title2).foregroundStyle(.secondary)
        case .paused:
            Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(.tint)
        case .failed:
            Image(systemName: "arrow.clockwise.circle").font(.title2).foregroundStyle(.tint)
        case .waiting:
            ProgressView()
        }
    }

    private var showsBar: Bool {
        switch entry.phase {
        case .downloading, .paused, .waiting: return true
        case .failed, .finished: return false
        }
    }
}

/// The Downloads button of the root screens where the tab bar has no
/// Downloads tab (`RootToolbar`): its count of downloads running or
/// waiting, followed alone (not each progress report).
struct DownloadsToolbarIcon: View {
    @State private var count = DownloadsStore.shared.activeCount

    var body: some View {
        Image(systemName: "arrow.down.circle")
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text(verbatim: count.formatted())
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Capsule().fill(Color.accentColor))
                        .offset(x: 7, y: -6)
                }
            }
            .onReceive(DownloadsStore.shared.$entries.map(DownloadsCatalog.activeCount).removeDuplicates()) { count = $0 }
            .accessibilityLabel(Text("Downloads"))
            .accessibilityValue(count > 0 ? Text(verbatim: count.formatted()) : Text(verbatim: ""))
    }
}

// MARK: - Title page controls

/// Stop or Delete asks first: the title, what it frees (or that it stops).
struct IOSDownloadDeleteAlert: ViewModifier {
    @Binding var id: String?

    func body(content: Content) -> some View {
        let text = DownloadsText()
        let entry = id.flatMap { DownloadsStore.shared.entry($0) }
        content.alert(Text("Delete Download"),
                      isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }),
                      presenting: entry) { entry in
            Button("Delete", role: .destructive) { DownloadsStore.shared.delete(entry.id) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(verbatim: [text.title(of: entry), text.episodeCode(of: entry)].compactMap { $0 }.joined(separator: " — ")
                 + "\n" + text.deleteMessage(of: entry))
        }
    }
}

/// A download's items in a context menu (an episode's, the movie's
/// button's): Download, Pause / Resume, Try Again or another release, Stop
/// or Delete (which ask first, through `perform(.delete)`), Show in
/// Downloads. `state`: the page's (`DownloadsStore.controlStates`), nil
/// where there are no downloads.
struct IOSDownloadMenuItems: View {
    let state: GlassDownloadState?
    /// The releases to choose from, then the download (`DownloadsStore.start`).
    let start: () -> Void
    let perform: (DownloadsAction) -> Void

    var body: some View {
        if let state {
            Divider()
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
}

/// The movie's Download button, beside Watchlist: its ring while it
/// downloads. Idle, a tap chooses the release; then a tap shows the menu.
/// Drawn again when `state` changes (a whole percent), not at each report.
struct IOSDownloadButton: View {
    let state: GlassDownloadState?
    let mediaID: String
    let title: String
    /// The releases are known: a download can be chosen.
    let canStart: Bool
    let start: () -> Void
    let perform: (DownloadsAction) -> Void

    var body: some View {
        if let state {
            // Its line as of this state (the menu is a snapshot).
            let status = DownloadsStore.shared.entry(mediaID).map { DownloadsText().status(of: $0) }
            if state == .idle {
                Button(action: start) { icon(state) }
                    .glassActionStyle()
                    .disabled(!canStart)
                    .accessibilityLabel(Text("Download"))
                    .accessibilityIdentifier("Detail.Download")
            } else {
                Menu {
                    if let status {
                        Text(verbatim: status)
                    }
                    IOSDownloadMenuItems(state: state, start: start, perform: perform)
                } label: {
                    icon(state)
                }
                .menuStyle(.button)
                .glassActionStyle()
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(Text(verbatim: status ?? ""))
                .accessibilityIdentifier("Detail.Download")
            }
        }
    }

    private func icon(_ state: GlassDownloadState) -> some View {
        Image(systemName: Self.symbol(state))
            .font(.system(size: state.progress != nil || state == .pending ? 13 : 19, weight: .semibold))
            .foregroundStyle(state == .downloaded || state == .failed ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .frame(width: 30, height: 36)
            .overlay {
                GlassDownloadRing(state: state, lineWidth: 2.5)
                    .frame(width: 28, height: 28)
            }
            .contentTransition(.symbolEffect(.replace))
    }

    static func symbol(_ state: GlassDownloadState) -> String {
        switch state {
        case .idle, .pending, .downloading: return "arrow.down"
        case .paused: return "pause.fill"
        case .downloaded: return "arrow.down.to.line"
        case .failed: return "exclamationmark.arrow.circlepath"
        }
    }
}

/// An episode's row, downloaded, downloading or failed: a small mark in its
/// corner. `state`: the page's (`DownloadsStore.controlStates`).
struct IOSDownloadMark: View {
    let state: GlassDownloadState?

    var body: some View {
        if let state, state != .idle {
            Image(systemName: IOSDownloadButton.symbol(state))
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(state == .downloaded || state == .failed ? AnyShapeStyle(.tint)
                                                                                    : AnyShapeStyle(Color.black.opacity(0.55))))
                .overlay { GlassDownloadRing(state: state, lineWidth: 2).padding(1) }
                .accessibilityHidden(true)
        }
    }
}
