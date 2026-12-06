// DownloadsTabView.swift — offline downloads on the iPhone and the iPad: the
// Downloads tab (a list in the iOS way: what downloads, with its progress,
// then what is downloaded, which plays on a tap, offline) and the Download
// controls of a title's page (`MediaDetailView`). The store and the texts
// are the Apple TV's and the Mac's (`DownloadsStore`, `DownloadsCatalog`).
//
// iOS suspends the app soon after it leaves the screen: the downloads pause
// then and go on when it comes back (PopcornTorrent's manager does both);
// the tab's footer says so.

import SwiftUI
import Combine
import PopcornKit

// MARK: - Tab

struct DownloadsTabView: View {
    @ObservedObject private var store = DownloadsStore.shared
    @Environment(AppRouter.self) private var router
    /// A downloaded title playing from its file.
    @State private var player: OfflinePlayer?
    /// Delete asks first (`IOSDownloadDeleteAlert`).
    @State private var deleteID: String?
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
            RootToolbar()
            ToolbarItem(placement: .topBarLeading) {
                // One button that changes its words.
                let running = sections.active.contains(where: \.isRunning)
                if running || sections.active.contains(where: { $0.phase == .paused }) {
                    Button(text.localize(running ? "Downloads.PauseAll" : "Downloads.ResumeAll")) {
                        running ? store.pauseAll() : store.resumeAll()
                    }
                    .accessibilityIdentifier(running ? "Downloads.PauseAll" : "Downloads.ResumeAll")
                }
            }
        }
        .onAppear {
            store.refreshNow()
            store.measureStorage()
        }
        // A kids profile: its titles shown as their ratings come.
        .onReceive(NotificationCenter.default.publisher(for: ContentRatingStore.didChangeNotification)) { _ in
            if ContentRestriction.current != nil { ratingsLearned += 1 }
        }
        .modifier(IOSDownloadDeleteAlert(id: $deleteID))
        .fullScreenCover(item: $player, onDismiss: { store.refreshNow() }) { request in
            OfflinePlayerCover(request: request) { player = nil }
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
            player = OfflinePlayer(media: media, title: title)
        case .pause: store.pause(entry.id)
        case .resume: store.resume(entry.id)
        case .retry: store.retry(entry.id)
        case .delete: deleteID = entry.id
        case .showDownloads: break
        }
    }

    /// The movie's page, or the show's an episode belongs to, on this tab.
    private func openPage(of entry: DownloadsEntry) {
        switch store.media(of: entry.id) {
        case let movie as Movie: router.open(movie, in: .downloads)
        case let episode as Episode: if let show = episode.show { router.open(show, in: .downloads) }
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
/// button's), live: Download, Pause / Resume, Play, Stop or Delete (which
/// ask first, through `perform(.delete)`), Show in Downloads.
struct IOSDownloadMenuItems: View {
    @ObservedObject private var store = DownloadsStore.shared
    let mediaID: String
    let start: () -> Void
    let perform: (DownloadsAction) -> Void

    var body: some View {
        if let state = store.controlState(of: mediaID) {
            Divider()
            switch state {
            case .idle:
                Button(action: start) { Label("Download", systemImage: "arrow.down.circle") }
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
struct IOSDownloadButton: View {
    @ObservedObject private var store = DownloadsStore.shared
    let mediaID: String
    let title: String
    /// The releases are known: a download can be chosen.
    let canStart: Bool
    let start: () -> Void
    let perform: (DownloadsAction) -> Void

    var body: some View {
        if let state = store.controlState(of: mediaID) {
            if state == .idle {
                Button(action: start) { icon(state) }
                    .glassActionStyle()
                    .disabled(!canStart)
                    .accessibilityLabel(Text("Download"))
                    .accessibilityIdentifier("Detail.Download")
            } else {
                Menu {
                    if let entry = store.entry(mediaID) {
                        Text(verbatim: DownloadsText().status(of: entry))
                    }
                    IOSDownloadMenuItems(mediaID: mediaID, start: start, perform: perform)
                } label: {
                    icon(state)
                }
                .menuStyle(.button)
                .glassActionStyle()
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(Text(verbatim: store.entry(mediaID).map { DownloadsText().status(of: $0) } ?? ""))
                .accessibilityIdentifier("Detail.Download")
            }
        }
    }

    private func icon(_ state: GlassDownloadState) -> some View {
        Image(systemName: Self.symbol(state))
            .font(.system(size: state.progress != nil || state == .pending ? 13 : 19, weight: .semibold))
            .foregroundStyle(state == .downloaded ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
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
        }
    }
}

/// An episode's row, downloaded or downloading: a small mark in its corner.
struct IOSDownloadMark: View {
    @ObservedObject private var store = DownloadsStore.shared
    let mediaID: String

    var body: some View {
        if let state = store.controlState(of: mediaID), state != .idle {
            Image(systemName: IOSDownloadButton.symbol(state))
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(state == .downloaded ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.black.opacity(0.55))))
                .overlay { GlassDownloadRing(state: state, lineWidth: 2).padding(1) }
                .accessibilityHidden(true)
        }
    }
}
