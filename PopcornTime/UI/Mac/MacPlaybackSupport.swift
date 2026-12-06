import SwiftUI
import AppKit
import MediaPlayer
import PopcornKit
import PopcornTorrent

/// Everything the player sheet needs to start streaming.
struct MacPendingPlayback: Identifiable {
    let id = UUID()
    let torrent: Torrent
    let media: Media
    let title: String
    /// The title's releases (the quality sheet's list): where the player
    /// looks for another source (a source that does not answer) and for a
    /// lighter release (a download slower than the video). Empty:
    /// `media.torrents`.
    var sources: [Torrent] = []
    /// 0…1 position the user already chose to start at — a switch to a
    /// lighter release continues where the other one was; 0: the player
    /// starts at the title's saved position, if any (`ResumePolicy.start`).
    var startFraction: Float = 0
    /// A release remembered for the title (« Resume », a Home card:
    /// `MacUpNextResume`): seconds without a peer before the loading screen
    /// offers another source (decision D5, `UpNextResume.patience`) — and the
    /// release is forgotten then, or when it fails. nil: the usual 45 s.
    var patience: TimeInterval?
    /// A finished offline download of the title plays from its file instead
    /// of `torrent` (Play, Resume, the next episode, the Downloads page).
    /// false: the user picked this release (« Choose Source », « Choose
    /// Version », another source, a lighter release) — it streams.
    var playsDownloadIfAny = true

    /// The finished download this playback plays from its file, if any.
    @MainActor
    var offlineDownload: PTTorrentDownload? {
        playsDownloadIfAny ? DownloadsStore.shared.finishedDownload(of: media.id) : nil
    }

    /// `sources`, else the media's own list (DEBUG: plus
    /// `-PTDebugLighterTorrent`), each with the media's runtime when it has
    /// none: its bitrate for the « Choose another source » picker.
    var knownSources: [Torrent] {
        let runtime = Torrent.mediaRuntime(of: media)
        return PlaybackStreamContext.withDebugSources(sources.isEmpty ? media.torrents : sources)
            .map { $0.mediaRuntime == nil ? $0.withMediaRuntime(runtime) : $0 }
    }
}

/// A movie's or an episode's sources, driving the quality-picker sheet.
struct MacEpisodeSources: Identifiable {
    let id = UUID()
    let title: String
    let media: Media
    let torrents: [Torrent]
    /// « Choose Source » (`SourceChoice`): what « Resume » replays, marked;
    /// a pick plays from the saved position.
    var remembered: UpNextResume.Choice? = nil
    /// The line under the title.
    var hint: String? = nil
    /// « Choose Source » (`choosingSource`): the sheet says so, the title
    /// under it, and a pick starts from the saved position, decided —
    /// whether or not a release is remembered (as on the Apple TV).
    var choosingSource = false

    /// The sheet of `media`'s `torrents` (sorted) as « Choose Source » shows
    /// it: the release « Resume » replays marked (and listed when the
    /// sources no longer have it).
    static func choosingSource(title: String, media: Media, torrents: [Torrent]) -> MacEpisodeSources {
        let remembered = SourceChoice.remembered(for: media.id)
        let listed = SourceChoice.releases(listed: torrents, remembered: remembered)
        return MacEpisodeSources(title: title, media: media,
                                 torrents: listed.count == torrents.count ? torrents : listed.withMediaRuntime(of: media).sorted(by: >),
                                 remembered: remembered,
                                 hint: SourceChoice.hint(savedProgress: MacPlaybackProgress.saved(for: media)),
                                 choosingSource: true)
    }

    /// The sheet's title: « Choose Source », as on the Apple TV and the
    /// iPhone, or the title played.
    var sheetTitle: String { choosingSource ? "Sources.Choose".localized : title }

    /// The line under it: « Choose Source »'s title played.
    var sheetSubtitle: String? { choosingSource ? title : nil }
}

/// Quality picker sheet — the Mac equivalent of the iPad QualityPickerSheet.
struct MacQualityPickerSheet: View {
    let title: String
    let torrents: [Torrent]
    /// « Choose Source »: the release « Resume » replays, marked.
    var remembered: UpNextResume.Choice? = nil
    /// The line under the title.
    var hint: String? = nil
    /// The title played, under the sheet's « Choose Source ».
    var subtitle: String? = nil
    let onPick: (Torrent?) -> Void

    /// Under the title: the title played, then the hint.
    private var lines: [String] { [subtitle, hint].compactMap { $0 } }

    var body: some View {
        // The Settings sheets' build: the title, the list, then a bar with
        // Cancel at its trailing end (Escape).
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, lines.isEmpty ? 10 : 2)
            if !lines.isEmpty {
                Text(verbatim: lines.joined(separator: "\n"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            ScrollView {
                let recommended = Torrent.recommendedURL(in: torrents)
                VStack(spacing: 8) {
                    ForEach(torrents, id: \.url) { torrent in
                        Button {
                            onPick(torrent)
                        } label: {
                            TorrentPickerRow(torrent: torrent, recommended: torrent.url == recommended,
                                             current: SourceChoice.isRemembered(torrent, remembered),
                                             seedsKnown: !SourceChoice.seedsUnknown(torrent, remembered))
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onPick(nil) }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 460, minHeight: 380)
    }
}

/// The "Auto Select Quality" setting (MacSettingsView, key
/// "autoSelectQuality"), applied the same way as the iOS page.
enum MacAutoQuality {
    /// The setting picks a release itself (anything but "Always Ask").
    static var picksAlone: Bool {
        !(UserDefaults.standard.string(forKey: "autoSelectQuality") ?? "Balanced").isEmpty
    }

    /// The torrent to play without asking, or nil when the setting is
    /// "Always Ask" ("") and the picker must be shown.
    static func pick(from torrents: [Torrent], defaults: UserDefaults = .standard) -> Torrent? {
        let setting = defaults.string(forKey: "autoSelectQuality") ?? "Balanced"
        guard !setting.isEmpty else { return nil }
        // Balanced, with its priority (Quick Start / Balanced / Best
        // Picture: `SourcePreferences`).
        return Torrent.balancedPick(from: torrents.sorted(by: >))
    }
}

/// Saves how far the Mac players got: when they close, and every 30 s of
/// native playback (`isCheckpointDue`). The next play resumes there
/// (`ResumePolicy.start`), ≥ 80 % marks the movie / episode watched
/// (WatchedlistManager.setCurrentProgress), the show page's "up next"
/// advances and the title has its Continue Watching entry (`PlaybackRecorder`).
/// Same rules as the iOS players (VideoPlayerWrapper
/// `saveProgressIfNeeded`, VLCWatchProgress): the session protects its
/// `resumePoint` — read when the player opens, nothing for a finished
/// title — and a smaller fraction replaces it only when the session played
/// past it (`highWater`, the furthest position reached;
/// `ResumePolicy.progressToSave`).
enum MacPlaybackProgress {
    /// One stream at a time on the Mac (`MacPlayerController.start` closes
    /// another window's), and one player of it ticking: the native one, or
    /// once it handed over, VLC (`fallBackToVLC` stops the native tick).
    private static var checkpoint = PlaybackCheckpoint()

    /// From a player's 1 Hz tick: true every 30 s (`PlaybackCheckpoint`) —
    /// time to save the position, so a crash or a forced quit loses half a
    /// minute of an uninterrupted session, not all of it.
    static func isCheckpointDue() -> Bool {
        checkpoint.isDue()
    }

    /// The native player at close (`.finished`), at a pause or the Mac's
    /// sleep (`.paused`) or at a checkpoint (`.watching`): `fraction` where
    /// it is, into `profileID`'s library — the profile that started the play
    /// (`PlaybackRecorder.save`). `duration`: the file's length in seconds
    /// when known (the card's « N min left », as on the Apple TV).
    static func save(_ fraction: Float, for media: Media, resumePoint: Float, highWater: Float,
                     duration: Double? = nil, status: Trakt.WatchedStatus, profileID: String) {
        guard fraction.isFinite, fraction > 0 else { return }
        let current = min(fraction, 1)
        guard let value = ResumePolicy.progressToSave(current: current, resumePoint: resumePoint,
                                                      highWater: max(highWater, current), userRestarted: false) else {
            print("[Player] progress \(Int(current * 100)) % not saved — keeps the resume point at \(Int(resumePoint * 100)) %")
            return
        }
        store(value, for: media, duration: duration, status: status, profileID: profileID)
    }

    /// The point a session opening now protects: the saved progress, 0
    /// for none or a finished title (`ResumePolicy.startPosition(forSavedProgress:)`).
    static func resumePoint(for media: Media) -> Float {
        ResumePolicy.startPosition(forSavedProgress: saved(for: media))
    }

    /// The progress saved for the movie / episode (0 = none).
    static func saved(for media: Media) -> Float {
        if let movie = media as? Movie { return WatchedlistManager<Movie>.movie.currentProgress(movie.id) }
        if let episode = media as? Episode { return WatchedlistManager<Episode>.episode.currentProgress(episode.id) }
        return 0
    }

    /// Writes a value already checked against the saved one (`save`, or
    /// the VLC fallback's own check, MacVLCController.stop).
    static func store(_ value: Float, for media: Media, duration: Double? = nil, status: Trakt.WatchedStatus,
                      profileID: String) {
        guard value.isFinite, value > 0 else { return }
        // With the titles: the Continue Watching entry (its time left from
        // the file's real length when the player knows it).
        let length = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        PlaybackRecorder.save(min(value, 1), of: media, duration: length, status: status, profileID: profileID)
    }
}

// MARK: - The stream and the system

/// The Mac players and the system they run on. A player — the native one
/// when its stream starts loading, the VLC one when it takes over — joins
/// here and leaves when it stops:
/// - App Nap and idle sleep (`StreamSleepGuard`): while a player is here
///   the app holds a `ProcessInfo` activity — a stream buffering behind
///   another app's window is never napped — and while one loads or plays,
///   the Mac does not idle-sleep. Sudden and automatic termination are off.
/// - The Mac going to sleep: each player pauses and saves its position.
/// - The app quitting (`applicationShouldTerminate`): each player saves and
///   stops its stream, then the app waits a moment (at most
///   `terminationWait`) for libtorrent and the remux to delete their files.
/// - Another window's stream (`stopOthers`): the VLC fallback of a stream
///   saves and stops before the stream under it is deleted.
@MainActor
final class MacPlaybackLifecycle {
    static let shared = MacPlaybackLifecycle()

    private struct Participant {
        weak var owner: AnyObject?
        /// The stream it plays (the torrent streamer): the native player
        /// and its VLC fallback share it.
        weak var stream: AnyObject?
        var keepsSystemAwake: Bool
        var willSleep: () -> Void
        /// Saves and stops; the folders whose deletion the quit waits for.
        var willTerminate: () -> [String]
    }

    private var participants: [Participant] = []
    private var activity: NSObjectProtocol?
    private var activityMode: StreamSleepGuard?
    private var sleepObserver: NSObjectProtocol?
    private var isTerminating = false

    /// The longest a quit waits for the streams' files to be deleted.
    nonisolated static let terminationWait: TimeInterval = 1.5

    private init() {}

    /// `owner` plays `stream` from now on (again: its entry is replaced).
    func join(_ owner: AnyObject, stream: AnyObject?, keepsSystemAwake: Bool = true, willSleep: @escaping () -> Void,
              willTerminate: @escaping () -> [String]) {
        participants.removeAll { $0.owner == nil || $0.owner === owner }
        participants.append(Participant(owner: owner, stream: stream, keepsSystemAwake: keepsSystemAwake,
                                        willSleep: willSleep, willTerminate: willTerminate))
        if sleepObserver == nil {
            sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MacPlaybackLifecycle.shared.systemWillSleep() }
            }
        }
        updateActivity()
    }

    /// Whether `owner` keeps the Mac awake: it loads or plays (true), or
    /// the user paused it, or another player took its stream over (false).
    func setKeepsSystemAwake(_ awake: Bool, for owner: AnyObject) {
        guard let index = participants.firstIndex(where: { $0.owner === owner }),
              participants[index].keepsSystemAwake != awake else { return }
        participants[index].keepsSystemAwake = awake
        updateActivity()
    }

    /// `owner` stopped.
    func leave(_ owner: AnyObject) {
        let count = participants.count
        participants.removeAll { $0.owner == nil || $0.owner === owner }
        if participants.count != count { updateActivity() }
    }

    /// The players of `stream` other than `owner` (its VLC fallback) save
    /// and stop now — before `owner` deletes the stream under them.
    func stopOthers(of stream: AnyObject, besides owner: AnyObject) {
        let others = participants.filter { $0.owner != nil && $0.owner !== owner && $0.stream === stream }
        others.forEach { _ = $0.willTerminate() }
    }

    /// A stream lives (some player joined and has not left).
    var hasLiveStream: Bool { participants.contains { $0.owner != nil } }

    private func updateActivity() {
        participants.removeAll { $0.owner == nil }
        let mode = StreamSleepGuard.mode(awake: participants.map(\.keepsSystemAwake))
        guard mode != activityMode else { return }
        let info = ProcessInfo.processInfo
        if activityMode == nil {
            // A stream begins: a quit or a logout goes through
            // `applicationShouldTerminate` (its position saved, its files deleted).
            info.disableSuddenTermination()
            info.disableAutomaticTermination("Streaming")
        }
        let previous = activity
        // The new activity first: no gap between the two.
        activity = mode.map { info.beginActivity(options: $0.activityOptions, reason: "Streaming a video") }
        if let previous { info.endActivity(previous) }
        if mode == nil {
            info.enableSuddenTermination()
            info.enableAutomaticTermination("Streaming")
        }
        print("[Player] power: " + (mode.map { $0 == .keepsSystemAwake ? "no App Nap, no idle sleep" : "no App Nap (paused)" }
                                    ?? "nothing held (no stream)"))
        activityMode = mode
    }

    /// The Mac goes to sleep: every player pauses and saves where it is.
    private func systemWillSleep() {
        let live = participants.filter { $0.owner != nil }
        guard !live.isEmpty else { return }
        print("[Player] the Mac goes to sleep: \(live.count) player(s) paused, positions saved")
        live.forEach { $0.willSleep() }
    }

    /// `MacAppDelegate.applicationShouldTerminate`: with a stream, its
    /// players save and stop it (the VLC fallback first — it saves its own
    /// position before the stream under it goes), then the app quits once
    /// their folders are gone, at most `terminationWait` later.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        let live = participants.filter { $0.owner != nil }
        guard !live.isEmpty, !isTerminating else { return .terminateNow }
        isTerminating = true
        let folders = live.reversed().flatMap { $0.willTerminate() }
        print("[Player] quitting during playback: \(live.count) player(s) saved and stopped, "
              + "waiting for \(folders.count) stream folder(s) to be deleted")
        let started = ProcessInfo.processInfo.systemUptime
        // A run-loop timer: while the reply is pending, AppKit runs the
        // modal-panel mode (part of the common modes).
        let timer = Timer(timeInterval: 0.1, repeats: true) { timer in
            let waited = ProcessInfo.processInfo.systemUptime - started
            let pending = folders.filter { FileManager.default.fileExists(atPath: $0) }
            // A few turns at least: the remux deletes its copy on its own queue.
            guard (pending.isEmpty && waited >= 0.3) || waited >= Self.terminationWait else { return }
            timer.invalidate()
            print("[Player] quitting after \(String(format: "%.1f", waited)) s"
                  + (pending.isEmpty ? "" : " (\(pending.count) folder(s) left for the next launch's purge)"))
            app.reply(toApplicationShouldTerminate: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }
}

// MARK: - Now Playing

/// What the Mac's Now Playing (Control Center, the menu bar's Now Playing,
/// the media keys, AirPods) shows and sends for the player in use. AVKit on
/// macOS has no `externalMetadata`, and its own Now Playing names the item
/// after its URL (`master.m3u8`, the torrent's file): the native player
/// turns AVKit's off (`updatesNowPlayingInfoCenter`) and publishes here —
/// title, episode, artwork, length, time and rate — and the remote commands
/// come back to it. One owner at a time; another one's `begin` replaces it.
@MainActor
final class MacNowPlaying {
    static let shared = MacNowPlaying()

    /// What the remote commands do to the owner's player.
    struct Commands {
        var play: () -> Void
        var pause: () -> Void
        var togglePlay: () -> Void
        /// Seconds forward (negative: back).
        var skip: (Double) -> Void
        /// To a position (seconds).
        var seek: (Double) -> Void
    }

    private weak var owner: AnyObject?
    private var targets: [(command: MPRemoteCommand, target: Any)] = []
    private var info: [String: Any] = [:]
    private var refresh = NowPlayingRefresh()
    private var artworkTask: Task<Void, Never>?

    private init() {}

    /// `owner`'s player plays `media` from now on.
    func begin(_ owner: AnyObject, media: Media, fallbackTitle: String, commands: Commands) {
        clear()
        self.owner = owner
        var info: [String: Any] = [MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
                                   MPNowPlayingInfoPropertyPlaybackRate: 0.0,
                                   MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0]
        let names = Self.names(of: media, fallback: fallbackTitle)
        info[MPMediaItemPropertyTitle] = names.title
        if let artist = names.artist { info[MPMediaItemPropertyArtist] = artist }
        // A real summary only, not the models' placeholder.
        let summary = media.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty, summary != "No summary available.".localized, summary != "No summary available." {
            info[MPMediaItemPropertyComments] = summary
        }
        self.info = info
        refresh.reset()
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = .paused
        addTargets(commands)
        loadArtwork(for: media, owner: owner)
    }

    /// The owner's player now: where it is, how fast (0: paused or
    /// waiting) and the file's length when known. Written only when the
    /// system's own count would be wrong (`NowPlayingRefresh`).
    func update(_ owner: AnyObject, elapsed: Double, rate: Float, duration: Double?) {
        guard owner === self.owner, elapsed.isFinite else { return }
        let length = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        guard refresh.needsWrite(elapsed: elapsed, rate: rate, duration: length,
                                 now: ProcessInfo.processInfo.systemUptime) else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, elapsed)
        info[MPNowPlayingInfoPropertyPlaybackRate] = Double(rate)
        info[MPMediaItemPropertyPlaybackDuration] = length
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = rate != 0 ? .playing : .paused
    }

    /// `owner` stopped or handed over: nothing of it is left.
    func end(_ owner: AnyObject) {
        guard owner === self.owner else { return }
        clear()
    }

    private func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        for registration in targets { registration.command.removeTarget(registration.target) }
        targets = []
        guard owner != nil else { return }
        owner = nil
        info = [:]
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }

    private func addTargets(_ commands: Commands) {
        let center = MPRemoteCommandCenter.shared()
        // The system calls the handlers on the main thread; a hop anyway when not.
        func add(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { event in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { action(event) }
                } else {
                    DispatchQueue.main.async { action(event) }
                }
                return .success
            }
            targets.append((command, target))
        }
        let interval = MacPlaybackCommands.skipSeconds
        add(center.playCommand) { _ in commands.play() }
        add(center.pauseCommand) { _ in commands.pause() }
        add(center.togglePlayPauseCommand) { _ in commands.togglePlay() }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: interval)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: interval)]
        add(center.skipForwardCommand) { _ in commands.skip(interval) }
        add(center.skipBackwardCommand) { _ in commands.skip(-interval) }
        add(center.changePlaybackPositionCommand) { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return }
            commands.seek(event.positionTime)
        }
    }

    /// The poster (the show's for an episode), through the artwork
    /// pipeline (its disk store, its fallbacks), at a size the system shows.
    private func loadArtwork(for media: Media, owner: AnyObject) {
        let urls = Self.artworkURLs(of: media)
        guard let first = urls.first else { return }
        artworkTask = Task { @MainActor [weak self, weak owner] in
            let image = await GlassImageCache.shared.image(for: first, need: ArtworkNeed(longestSide: 600),
                                                           alternates: Array(urls.dropFirst()))
            guard let self, let owner, !Task.isCancelled, owner === self.owner, let image else { return }
            self.info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
        }
    }

    /// The title, and the line under it: an episode is « S1 · E3 — Title »
    /// under its show's name, a movie its title alone.
    static func names(of media: Media, fallback: String) -> (title: String, artist: String?) {
        if let episode = media as? Episode {
            let show = episode.show?.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = episode.season >= 0 && episode.episode > 0 ? UpNextText.episodeTitle(episode) : fallback
            return (title.isEmpty ? fallback : title, show?.isEmpty == false ? show : nil)
        }
        let title = media.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? fallback : title, nil)
    }

    /// The poster first (the show's for an episode), then the backdrops.
    static func artworkURLs(of media: Media) -> [URL] {
        var urls: [URL?] = []
        if let episode = media as? Episode, let show = episode.show {
            urls = [OpenMetadata.posterURL(imdbId: show.id), GlassDetailAdapter.url(show.largeCoverImage),
                    GlassDetailAdapter.url(episode.largeBackgroundImage), GlassDetailAdapter.url(show.largeBackgroundImage)]
        } else {
            urls = [OpenMetadata.posterURL(imdbId: media.id), GlassDetailAdapter.url(media.largeCoverImage),
                    GlassDetailAdapter.url(media.largeBackgroundImage)]
        }
        var seen = Set<URL>()
        return urls.compactMap { $0 }.filter { seen.insert($0).inserted }
    }

    /// The loading screen's backdrop: the title's (the show's for an
    /// episode), its fallbacks after it.
    static func backdropURLs(of media: Media) -> [URL] {
        var urls: [URL?] = []
        if let episode = media as? Episode, let show = episode.show {
            urls = [OpenMetadata.backgroundURL(imdbId: show.id), GlassDetailAdapter.url(show.largeBackgroundImage),
                    GlassDetailAdapter.url(episode.largeBackgroundImage)]
        } else {
            urls = [OpenMetadata.backgroundURL(imdbId: media.id), GlassDetailAdapter.url(media.largeBackgroundImage)]
        }
        var seen = Set<URL>()
        return urls.compactMap { $0 }.filter { seen.insert($0).inserted }
    }
}
