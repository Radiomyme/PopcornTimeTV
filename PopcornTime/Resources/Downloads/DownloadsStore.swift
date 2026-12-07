// DownloadsStore.swift — the offline downloads of the three apps, between
// PopcornTorrent's download manager and the Downloads pages (Apple TV,
// iPhone / iPad, Mac): the rows they show, and what the manager leaves to
// the app.
//
// The manager (PopcornTorrent, frozen) drops a failed download from both of
// its lists, saves a download's progress only when its file is chosen and
// when it finishes, and resumes nothing after a relaunch on tvOS and macOS
// (its foreground observer is iOS-only). So, app-side:
// - a failed download stays listed, with the engine's reason, until it is
//   tried again or deleted (its files with it);
// - the progress is saved every 5 % or 30 s and when the app leaves the
//   foreground: a relaunch shows the percentage reached, not 0 %;
// - at launch, the downloads that were running resume; the ones the user
//   paused stay paused (`userPausedKey`);
// - at launch, folders of the download directory that no download owns (a
//   download stopped while its magnet resolved, a crash before its first
//   save) are deleted.
// Per platform:
// - Mac: the manager's folder would be ~/Documents/Downloads (the user's own
//   Documents: the app is not sandboxed). `DownloadsLocation` moves it into
//   the app's Application Support folder before the manager first loads;
//   nothing here touches the manager when that failed (`isAvailable`).
//   While a download moves the app holds an activity (no App Nap, no idle
//   sleep): downloads go on with the window closed or hidden. Five minutes
//   without a byte (no network, no seed) and the Mac may sleep again.
// - iPhone / iPad: the manager pauses every download when the app goes to
//   the background and resumes them all when it comes back (iOS suspends
//   the app: libtorrent cannot run then). The ones the user had paused are
//   paused again (`foregroundReturned`).
// - iPhone / iPad and Mac: on cellular data, a personal hotspot or (Mac) a
//   network in Low Data Mode, with « Stream on Cellular Data » (Mac: « on
//   Hotspot or Low Data Mode ») off, the downloads wait: the ones running
//   are paused (`heldForNetwork`, not the user's pause) and go on once the
//   connection or the setting allows it; a new download, a Resume or a
//   Retry asks first (`networkAsksFirst`, `downloadNetworkQuestion`).

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import ObjectiveC
import MediaPlayer.MPMediaItem
import PopcornKit
import PopcornTorrent

final class DownloadsStore: NSObject, ObservableObject, PTTorrentDownloadManagerListener {

    static let shared = DownloadsStore()

    /// Every download, active and finished (`DownloadsCatalog.sections`
    /// orders them).
    @Published private(set) var entries: [DownloadsEntry] = []
    /// Bytes the downloads take on disk; nil until measured.
    @Published private(set) var usedBytes: Int64?
    /// Free bytes on the device; nil when unknown.
    @Published private(set) var freeBytes: Int64?

    /// Downloads downloading, waiting or paused (the tab's badge).
    var activeCount: Int { DownloadsCatalog.activeCount(entries) }

    /// Whether this app has offline downloads: always on the Apple TV and
    /// the iPhone / iPad; on the Mac once their folder is the app's own
    /// (`DownloadsLocation`). False: no Download button, no Downloads page,
    /// and the manager is never asked (it would create its folder).
    static var isAvailable: Bool {
        #if os(macOS)
        return DownloadsLocation.isInstalled
        #else
        return true
        #endif
    }

    private var manager: PTTorrentDownloadManager { PTTorrentDownloadManager.shared() }

    /// Failed downloads the manager no longer lists, by media id.
    private var failed: [String: (download: PTTorrentDownload, reason: String?, folder: String?)] = [:]
    /// Ids being deleted: their stop (a « failed » status) is no failure.
    private var deleting: Set<String> = []
    /// When each download's progress was last saved, and at what value.
    private var lastSaves: [String: (progress: Double, date: Date)] = [:]
    private var refreshScheduled = false
    private var lastMeasure = Date.distantPast
    private var started = false
    private let saveQueue = DispatchQueue(label: "DownloadsStore.save", qos: .utility)
    #if os(macOS)
    /// Held while a download moves (`updateActivity`).
    private var activity: NSObjectProtocol?
    /// When each running download last moved (`DownloadsCatalog.motion`).
    private var motion: [String: DownloadsCatalog.Motion] = [:]
    /// Looks again once the grace of the last motion is over: a stalled
    /// download reports nothing that would.
    private var awakeCheck: DispatchWorkItem?
    #endif
    #if !os(tvOS)
    /// Downloads paused because the connection is metered and the setting
    /// is off (not the user's pause): they go on when it allows them.
    private var heldForNetwork: Set<String> = []
    /// The launch's resume waits for the first network path.
    private var resumesWhenPathKnown = false
    #endif

    private static let userPausedKey = "downloadsUserPaused"
    /// The file size, kept in the download's plist (`mediaMetadata`): a
    /// download reloaded paused knows it before the torrent's metadata.
    static let fileSizeKey = BoundedStorageSession.downloadFileSizeKey
    /// The release's quality and tags (HDR, Atmos…), kept in the plist too:
    /// the players read them from a download as from a stream (`release`).
    static let qualityKey = "downloadQuality"
    static let tagsKey = "downloadTags"

    private override init() {
        super.init()
    }

    // MARK: - Launch

    /// At launch (the app delegate, the Mac's and the iPhone's launch):
    /// listens to the manager, cleans the download directory, resumes what
    /// was running.
    func start() {
        guard !started, Self.isAvailable else { return }
        started = true
        DownloadsLocation.excludeFromBackup()
        manager.add(self)
        removeOrphanFolders()
        let center = NotificationCenter.default
        #if !os(tvOS)
        // A metered connection holds the downloads (`applyNetworkPolicy`):
        // the path is watched from now on, and the launch's resume waits
        // for it to be known.
        NetworkPathObserver.shared.start()
        center.addObserver(self, selector: #selector(networkChanged), name: NetworkPathObserver.didChange, object: nil)
        center.addObserver(self, selector: #selector(networkChanged), name: UserDefaults.didChangeNotification, object: nil)
        if NetworkPathObserver.shared.hasPath {
            resumeInterruptedDownloads()
        } else {
            resumesWhenPathKnown = true
        }
        #else
        resumeInterruptedDownloads()
        #endif
        #if os(macOS)
        // A Mac app is not suspended: saved when it goes behind another, is
        // hidden, and when it quits.
        let saves: [Notification.Name] = [NSApplication.didResignActiveNotification, NSApplication.didHideNotification]
        let terminate = NSApplication.willTerminateNotification
        #else
        let saves: [Notification.Name] = [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification]
        let terminate = UIApplication.willTerminateNotification
        #endif
        for name in saves {
            center.addObserver(self, selector: #selector(saveAll), name: name, object: nil)
        }
        // Written before the process exits, not on a queue it never reaches.
        center.addObserver(self, selector: #selector(saveAllBeforeQuitting), name: terminate, object: nil)
        #if os(iOS)
        center.addObserver(self, selector: #selector(foregroundReturned), name: UIApplication.willEnterForegroundNotification, object: nil)
        #endif
        #if os(macOS)
        // What the downloads in progress still have to write is not free
        // for a stream's bounded storage (`pendingDownloadBytes`).
        BoundedStorageSession.countsOfflineDownloads = true
        #endif
        refreshNow()
        measureStorage()
    }

    /// The downloads paused when the app quit (the manager reloads every
    /// unfinished one paused) go on, unless the user had paused them.
    private func resumeInterruptedDownloads() {
        #if DEBUG
        // Fixtures are never resumed: they would start libtorrent on a fake magnet.
        if DownloadsDebug.isActive { return }
        #endif
        let paused = manager.activeDownloads.filter { $0.downloadStatus == .paused }
        let ids = Set(DownloadsCatalog.resumedAtLaunch(paused: paused.compactMap(Self.mediaID(of:)), userPaused: userPaused))
        for download in paused {
            guard let id = Self.mediaID(of: download), ids.contains(id) else { continue }
            #if !os(tvOS)
            if Self.networkAsksFirst {
                print("[Downloads] \(id): metered connection, waits to resume after the relaunch")
                heldForNetwork.insert(id)
                continue
            }
            #endif
            print("[Downloads] resuming \(id) after a relaunch")
            download.resume()
            BoundedStorageSession.noteDownloadStarted(download)
        }
    }

    #if !os(tvOS)
    /// On a metered connection (cellular data, a hotspot; the Mac: Low Data
    /// Mode too) with the setting off: downloads ask first, and wait.
    static var networkAsksFirst: Bool {
        #if os(macOS)
        let metered = NetworkPathObserver.shared.meteredConnection != nil
        #else
        let metered = NetworkPathObserver.shared.isExpensive
        #endif
        return CellularStreamingPolicy.decision(isExpensive: metered) == .askFirst
    }

    /// The path or the setting changed.
    @objc private func networkChanged() {
        guard Thread.isMainThread else {
            return DispatchQueue.main.async { [weak self] in self?.networkChanged() }
        }
        if resumesWhenPathKnown, NetworkPathObserver.shared.hasPath {
            resumesWhenPathKnown = false
            resumeInterruptedDownloads()
        }
        applyNetworkPolicy()
    }

    /// Metered and the setting off: the running downloads wait (paused,
    /// not as the user's pause). Otherwise the ones that waited go on.
    private func applyNetworkPolicy() {
        guard started, !resumesWhenPathKnown else { return }
        #if DEBUG
        if DownloadsDebug.isActive { return }
        #endif
        var changed = false
        if Self.networkAsksFirst {
            for download in manager.activeDownloads
            where download.downloadStatus == .downloading || download.downloadStatus == .processing {
                guard let id = Self.mediaID(of: download), !userPaused.contains(id) else { continue }
                // Still getting its metadata: the engine's pause does
                // nothing yet; it waits once it runs (`downloadStatusDidChange`).
                guard download.downloadStatus == .downloading else {
                    heldForNetwork.insert(id)
                    continue
                }
                print("[Downloads] \(id): metered connection, waits")
                download.pause()
                save(download)
                heldForNetwork.insert(id)
                changed = true
            }
        } else if !heldForNetwork.isEmpty {
            let held = heldForNetwork
            heldForNetwork = []
            for id in held where !userPaused.contains(id) {
                guard let download = download(id), download.downloadStatus == .paused else { continue }
                print("[Downloads] \(id): the connection allows it, goes on")
                download.resume()
                BoundedStorageSession.noteDownloadStarted(download)
                changed = true
            }
        }
        if changed { refreshNow() }
    }

    /// A download that starts running (its metadata came) on a metered
    /// connection with the setting off waits too: paused before it pulls
    /// the film over it.
    private func holdForNetworkIfNeeded(_ download: PTTorrentDownload) {
        guard started, !resumesWhenPathKnown, Self.networkAsksFirst, download.downloadStatus == .downloading,
              let id = Self.mediaID(of: download), !userPaused.contains(id), !deleting.contains(id) else { return }
        #if DEBUG
        if DownloadsDebug.isActive { return }
        #endif
        print("[Downloads] \(id): metered connection, waits")
        download.pause()
        save(download)
        heldForNetwork.insert(id)
        refreshNow()
    }
    #endif

    #if os(iOS)
    /// Back from the background: the manager resumed every download, the
    /// ones the user paused included (after its own observer, one turn later).
    @objc private func foregroundReturned() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let running = self.manager.activeDownloads.filter { $0.downloadStatus == .downloading }
            let ids = Set(DownloadsCatalog.pausedAgain(running: running.compactMap(Self.mediaID(of:)), userPaused: self.userPaused))
            for download in running {
                guard let id = Self.mediaID(of: download), ids.contains(id) else {
                    // Resumed by the manager: counted by a stream from now.
                    BoundedStorageSession.noteDownloadStarted(download)
                    continue
                }
                download.pause()
            }
            // On a metered connection they wait again.
            self.applyNetworkPolicy()
            self.refreshNow()
        }
    }
    #endif

    // MARK: - Rows

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        // Two refreshes a second at most: the engine reports every download
        // several times a second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshNow()
        }
    }

    func refreshNow() {
        guard started else { return }
        var seen = Set<String>()
        var rows: [DownloadsEntry] = []
        for download in manager.activeDownloads + manager.completedDownloads {
            guard let entry = entry(of: download), seen.insert(entry.id).inserted else { continue }
            rows.append(entry)
        }
        for (id, failure) in failed where !seen.contains(id) {
            guard var entry = entry(of: failure.download) else { continue }
            entry.phase = .failed(failure.reason)
            entry.bytesPerSecond = 0
            seen.insert(id)
            rows.append(entry)
        }
        if rows != entries { entries = rows }
        #if os(macOS)
        updateActivity()
        #endif
        if Date().timeIntervalSince(lastMeasure) > 10 { measureStorage() }
    }

    private func entry(of download: PTTorrentDownload) -> DownloadsEntry? {
        let metadata = download.mediaMetadata
        guard let id = Self.mediaID(of: download) else { return nil }
        let title = metadata[MPMediaItemPropertyTitle] as? String ?? ""
        let kind: DownloadsEntry.Kind
        var titleID: String? = id
        var artwork = metadata[MPMediaItemPropertyArtwork] as? String
        if let type = metadata[MPMediaItemPropertyMediaType] as? NSNumber, type.uintValue == Self.episodeMediaType {
            let show = metadata[MPMediaItemPropertyShow] as? [String: Any]
            kind = .episode(show: show?[MPMediaItemPropertyTitle] as? String ?? "",
                            season: metadata[MPMediaItemPropertySeason] as? Int ?? 0,
                            number: metadata[MPMediaItemPropertyEpisode] as? Int ?? 0)
            titleID = show?[MPMediaItemPropertyPersistentID] as? String
            // The show's poster: every row has a poster of the same shape.
            if let poster = show?[MPMediaItemPropertyArtwork] as? String, !poster.isEmpty { artwork = poster }
        } else {
            kind = .movie
        }
        // The still: an episode's own picture, a movie's backdrop.
        let still = [metadata[MPMediaItemPropertyBackgroundArtwork] as? String,
                     metadata[MPMediaItemPropertyArtwork] as? String]
            .compactMap { $0 }.first { !$0.isEmpty }
        // A YTS cover kept by the download: metahub's pictures of the title
        // first (its host is out of reach on some networks).
        if let titleID {
            ArtworkAlternates.registerYTS(imdbID: titleID, poster: artwork, backdrop: still)
        }
        var entry = DownloadsEntry(id: id, kind: kind, title: title,
                                   artworkURL: artwork.flatMap { $0.isEmpty ? nil : URL(string: $0) },
                                   stillURL: still.flatMap(URL.init(string:)),
                                   phase: Self.phase(of: download.downloadStatus),
                                   progress: Double(download.torrentStatus.totalProgress),
                                   bytesPerSecond: Int64(max(download.torrentStatus.downloadSpeed, 0)),
                                   totalBytes: Self.fileSize(of: download))
        entry.titleID = titleID
        if entry.phase == .finished { entry.progress = 1 }
        if entry.phase != .downloading { entry.bytesPerSecond = 0 }
        if let failure = failed[id] {
            entry.phase = .failed(failure.reason)
            entry.bytesPerSecond = 0
        }
        #if DEBUG
        DownloadsDebug.apply(to: &entry)
        #endif
        return entry
    }

    private static func phase(of status: PTTorrentDownloadStatus) -> DownloadsEntry.Phase {
        switch status {
        case .processing: return .waiting
        case .downloading: return .downloading
        case .paused: return .paused
        case .finished: return .finished
        case .failed: return .failed(nil)
        @unknown default: return .waiting
        }
    }

    /// The file's size: the engine's once it knows the torrent (or of the
    /// file on disk, finished), else the one saved with the download.
    private static func fileSize(of download: PTTorrentDownload) -> Int64? {
        let live = download.fileSize.longLongValue
        if live > 0, download.downloadStatus == .downloading || download.downloadStatus == .finished { return live }
        if let saved = download.mediaMetadata[fileSizeKey] as? NSNumber, saved.int64Value > 0 { return saved.int64Value }
        return live > 0 ? live : nil
    }

    /// PopcornKit's media type of an episode (`Episode.mediaItemDictionary`):
    /// the tvOS app's own `MPMediaType`, which the Mac and the iPhone have not.
    static let episodeMediaType: UInt = 1 << 14

    static func mediaID(of download: PTTorrentDownload) -> String? {
        download.mediaMetadata[MPMediaItemPropertyPersistentID] as? String
    }

    /// The download of a row: listed by the manager, or failed.
    func download(_ id: String) -> PTTorrentDownload? {
        guard started else { return nil }
        return (manager.activeDownloads + manager.completedDownloads).first { Self.mediaID(of: $0) == id } ?? failed[id]?.download
    }

    /// The finished download of a movie or an episode: what plays instead of
    /// a stream (its file, no torrent), as `Media.completedDownload` on tvOS.
    /// Nil when its file is gone (deleted in the Finder): the title streams.
    func finishedDownload(of id: String) -> PTTorrentDownload? {
        guard started, let download = manager.completedDownloads.first(where: {
            Self.mediaID(of: $0) == id && $0.downloadStatus == .finished
        }), let folder = download.savePath, let name = download.fileName,
              FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent(name)) else { return nil }
        return download
    }

    /// The row of `id`, as last refreshed.
    func entry(_ id: String) -> DownloadsEntry? {
        entries.first { $0.id == id }
    }

    /// The state a title page's Download control shows for `id`; nil where
    /// the app has no downloads.
    func controlState(of id: String) -> GlassDownloadState? {
        guard Self.isAvailable else { return nil }
        return entry(id).map(Self.controlState(of:)) ?? .idle
    }

    /// A row's control state. The progress by whole percents: a page that
    /// shows it is drawn again once a percent, not at every report.
    static func controlState(of entry: DownloadsEntry) -> GlassDownloadState {
        let percent = DownloadsCatalog.wholePercent(entry.progress)
        switch entry.phase {
        case .waiting: return .pending
        case .downloading: return .downloading(progress: percent)
        case .paused: return .paused(progress: percent)
        case .finished: return .downloaded
        case .failed: return .failed
        }
    }

    /// The control state of every listed download (a title not listed is
    /// idle), published only when one changes: what a title page follows,
    /// rather than each report of the engine.
    private(set) lazy var controlStates: AnyPublisher<[String: GlassDownloadState], Never> = $entries
        .map(Self.controlStates(of:))
        .removeDuplicates()
        .eraseToAnyPublisher()

    /// The same, now.
    var currentControlStates: [String: GlassDownloadState] { Self.controlStates(of: entries) }

    private static func controlStates(of entries: [DownloadsEntry]) -> [String: GlassDownloadState] {
        Dictionary(entries.map { ($0.id, controlState(of: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The movie or the episode a download was made of (its plist): what the
    /// players are given for a download played from its file.
    func media(of id: String) -> Media? {
        guard let metadata = download(id)?.mediaMetadata else { return nil }
        return Movie(metadata) ?? Episode(metadata)
    }

    /// The release a download was made from, as far as the players care
    /// (its quality and tags: Atmos, HDR…), without a link: what they are
    /// given for a download played from its file.
    func release(of id: String) -> Torrent {
        let metadata = download(id)?.mediaMetadata ?? [:]
        let tags = (metadata[Self.tagsKey] as? NSNumber).map { VideoTags(rawValue: $0.intValue) } ?? []
        return Torrent(quality: metadata[Self.qualityKey] as? String ?? "", tags: tags)
    }

    /// The downloaded file (finished or not), for the Mac's « Show in Finder ».
    func fileURL(of id: String) -> URL? {
        guard let download = download(id), let folder = download.savePath ?? failed[id]?.folder else { return nil }
        guard let name = download.fileName, !name.isEmpty else { return URL(fileURLWithPath: folder, isDirectory: true) }
        return URL(fileURLWithPath: folder).appendingPathComponent(name)
    }

    // MARK: - Actions

    /// What `start` did.
    enum StartResult: Equatable {
        case started
        /// The release does not fit: the sentence to show (`spaceWarning`).
        case noSpace(String)
        /// Already listed (running, paused or downloaded): nothing started.
        case alreadyListed
        case unavailable
    }

    /// A new download of `media` (a movie or an episode) from `torrent`, its
    /// file chosen as a stream's (`PTTorrentStreamer.fileSelection`). When
    /// the title's download failed: the same release is tried again, another
    /// one replaces it (a season pack without the episode, a dead torrent).
    @discardableResult
    func start(_ media: Media, torrent: Torrent) -> StartResult {
        guard started else { return .unavailable }
        let existing: DownloadsCatalog.Existing
        if let failure = failed[media.id] {
            existing = .failed(link: failure.download.mediaMetadata["filePathOrLink"] as? String)
        } else {
            existing = download(media.id) == nil ? .none : .listed
        }
        let decision = DownloadsCatalog.startDecision(existing, pickedLink: torrent.url)
        switch decision {
        case .alreadyListed: return .alreadyListed
        case .retry:
            if let warning = retry(media.id) { return .noSpace(warning) }
            return .started
        case .start, .replaceFailed: break
        }
        // Too big for the space left: said now, not as a failure later.
        if let warning = spaceWarning(for: torrent) { return .noSpace(warning) }
        if decision == .replaceFailed { discardFailed(media.id) }
        markUserPaused(media.id, false)
        var metadata = media.mediaItemDictionary
        if let quality = torrent.quality, !quality.isEmpty { metadata[Self.qualityKey] = quality }
        metadata[Self.tagsKey] = NSNumber(value: torrent.tags.rawValue)
        // The file's expected size until the torrent's metadata gives the
        // real one (`save`): a stream starting meanwhile counts it
        // (`BoundedStorageSession.pendingDownloadBytes`). Never a whole
        // pack's (`streamedFileBytes` is nil then).
        if let expected = torrent.streamedFileBytes, expected > 0 { metadata[Self.fileSizeKey] = NSNumber(value: expected) }
        let download = manager.startDownloading(fromFileOrMagnetLink: torrent.url, mediaMetadata: metadata,
                                                selectFileTDownload: PTTorrentStreamer.fileSelection(for: torrent.url, media: media, torrent: torrent))
        BoundedStorageSession.noteDownloadStarted(download)
        print("[Downloads] started \(media.id) (\(torrent.quality ?? "?"))")
        refreshNow()
        return .started
    }

    func pause(_ id: String) {
        markUserPaused(id, true)
        #if !os(tvOS)
        heldForNetwork.remove(id)
        #endif
        #if DEBUG
        if DownloadsDebug.pause(id) { return refreshNow() }
        #endif
        guard let download = download(id), download.downloadStatus == .downloading else { return }
        download.pause()
        save(download)
        refreshNow()
    }

    /// nil when it goes on, else why it cannot: what it still has to write
    /// does not fit next to what the other downloads and a stream will.
    @discardableResult
    func resume(_ id: String) -> String? {
        #if DEBUG
        if DownloadsDebug.resume(id) {
            markUserPaused(id, false)
            refreshNow()
            return nil
        }
        #endif
        guard let download = download(id), download.downloadStatus == .paused else {
            markUserPaused(id, false)
            return nil
        }
        #if !os(tvOS)
        if let warning = DownloadsText().spaceWarning(needed: Self.remainingBytes(of: download),
                                                      free: freeSpaceLeft(besides: id)) {
            print("[Downloads] \(id): not resumed, it does not fit")
            return warning
        }
        heldForNetwork.remove(id)
        #endif
        markUserPaused(id, false)
        download.resume()
        BoundedStorageSession.noteDownloadStarted(download)
        refreshNow()
        return nil
    }

    func pauseAll() {
        for entry in entries where entry.isRunning { pause(entry.id) }
    }

    /// Each one counted as it goes: nil when all went on, else the first
    /// reason one could not.
    @discardableResult
    func resumeAll() -> String? {
        var refused: String?
        for entry in entries where entry.phase == .paused {
            if let warning = resume(entry.id), refused == nil { refused = warning }
        }
        return refused
    }

    #if os(tvOS)
    /// Plays a finished download from its file (no torrent).
    func play(_ id: String) {
        guard let download = download(id), download.downloadStatus == .finished else { return }
        let metadata = download.mediaMetadata
        guard let media: Media = Movie(metadata) ?? Episode(metadata) else { return }
        AppDelegate.shared.play(media, torrent: Torrent())
    }
    #endif

    /// Stops the download if it runs and deletes its files; `completion`
    /// once the folder is gone (or after a few seconds).
    func delete(_ id: String, completion: (() -> Void)? = nil) {
        guard let download = download(id) else { completion?(); return }
        #if DEBUG
        DownloadsDebug.forget(id)
        #endif
        deleting.insert(id)
        markUserPaused(id, false)
        #if !os(tvOS)
        heldForNetwork.remove(id)
        #endif
        lastSaves[id] = nil
        let folder = download.savePath ?? failed[id]?.folder
        let sharesFolder = folder.map { Self.folderHoldsOtherDownloads($0, of: download) } ?? false
        switch download.downloadStatus {
        case .finished:
            manager.delete(download)
        case .failed:
            // Neither list has it: its files only.
            _ = download.delete()
        default:
            // Stops the torrent, deletes its folder (its own file only when
            // the folder holds another download's episode).
            manager.stop(download)
        }
        failed[id] = nil
        refreshNow()
        // libtorrent deletes a running torrent's files once its writes are
        // done: the folder is checked again, and removed if it is still
        // there and is this download's alone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if let folder, !sharesFolder, Self.isInsideDownloadDirectory(folder),
               FileManager.default.fileExists(atPath: folder) {
                try? FileManager.default.removeItem(atPath: folder)
            }
            self?.deleting.remove(id)
            self?.refreshNow()
            self?.measureStorage()
            completion?()
        }
    }

    /// A failed download's files, now, before another release of the title
    /// starts (its folder is another: it is named after the link). Not
    /// `delete`: that one ignores the title's failures for a while.
    private func discardFailed(_ id: String) {
        guard let failure = failed.removeValue(forKey: id) else { return }
        let download = failure.download
        let folder = download.savePath ?? failure.folder
        let sharesFolder = folder.map { Self.folderHoldsOtherDownloads($0, of: download) } ?? false
        _ = download.delete()
        if let folder, !sharesFolder, Self.isInsideDownloadDirectory(folder), FileManager.default.fileExists(atPath: folder) {
            try? FileManager.default.removeItem(atPath: folder)
        }
        lastSaves[id] = nil
        print("[Downloads] \(id): the failed release is replaced")
    }

    /// Starts a failed download again, from its magnet, on the file it had.
    /// nil when it starts (or there is nothing to retry), else why it
    /// cannot: its file does not fit next to what the others will write.
    @discardableResult
    func retry(_ id: String) -> String? {
        #if DEBUG
        if DownloadsDebug.resume(id) {
            refreshNow()
            return nil
        }
        #endif
        guard let failure = failed[id] else { return nil }
        var metadata = failure.download.mediaMetadata
        guard let link = metadata["filePathOrLink"] as? String, !link.isEmpty else { return nil }
        #if !os(tvOS)
        if let warning = DownloadsText().spaceWarning(needed: (metadata[Self.fileSizeKey] as? NSNumber)?.int64Value,
                                                      free: freeSpaceLeft(besides: id)) {
            print("[Downloads] \(id): not retried, it does not fit")
            return warning
        }
        #endif
        failed[id] = nil
        markUserPaused(id, false)
        let stored = (metadata["selectedFileIndex"] as? NSNumber)?.intValue
        metadata["downloadStatus"] = nil
        metadata["progress"] = nil
        let fallback = PTTorrentStreamer.fileSelection(for: link)
        let download = manager.startDownloading(fromFileOrMagnetLink: link, mediaMetadata: metadata) { names, sizes in
            if let stored, stored >= 0, stored < names.count { return Int32(stored) }
            return fallback(names, sizes)
        }
        BoundedStorageSession.noteDownloadStarted(download)
        refreshNow()
        return nil
    }

    // MARK: - Space

    /// Measures the downloads' size and the free space, off the main thread:
    /// the bytes on disk of each download's folder (allocated, not the
    /// files' nominal size: a download in progress takes what it has).
    func measureStorage() {
        guard started else { return }
        lastMeasure = Date()
        guard let directory = PTTorrentDownload.downloadDirectory() else { return }
        let folders = Set((manager.activeDownloads + manager.completedDownloads).compactMap(\.savePath)
                          + failed.values.compactMap(\.folder))
            .filter(Self.isInsideDownloadDirectory)
        #if DEBUG
        // The fixtures' files are sparse: what they would take.
        let simulated: Int64? = DownloadsDebug.isActive ? DownloadsDebug.simulatedUsedBytes : nil
        #else
        let simulated: Int64? = nil
        #endif
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let used = simulated ?? folders.reduce(Int64(0)) {
                $0 + TorrentCachePurge.allocatedSize(of: URL(fileURLWithPath: $1, isDirectory: true))
            }
            let free = Self.freeSpace(at: directory)
            DispatchQueue.main.async {
                if self?.usedBytes != used { self?.usedBytes = used }
                if self?.freeBytes != free { self?.freeBytes = free }
            }
        }
    }

    static func freeSpace(at path: String) -> Int64? {
        let url = URL(fileURLWithPath: path)
        #if !os(tvOS)
        // What the system can make room for (purgeable files included), as
        // the Finder and Settings › Storage count it.
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage, capacity > 0 {
            return capacity
        }
        #endif
        // tvOS has no « important usage » capacity: the volume's free space.
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let capacity = values.volumeAvailableCapacity, capacity > 0 {
            return Int64(capacity)
        }
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    /// Before a new download: nil when `torrent` fits, else why it cannot.
    func spaceWarning(for torrent: Torrent) -> String? {
        guard Self.isAvailable else { return nil }
        return DownloadsText().spaceWarning(needed: torrent.streamedFileBytes ?? torrent.sizeInBytes,
                                            free: freeSpaceLeft())
    }

    /// The free space less what is already promised: the files of the
    /// downloads running (`besides` one: its own share is the caller's)
    /// and of a stream in full storage are sparse, so the free space does
    /// not show what they will still write. nil when unknown.
    private func freeSpaceLeft(besides id: String? = nil) -> Int64? {
        guard let directory = PTTorrentDownload.downloadDirectory(), let free = Self.freeSpace(at: directory) else { return nil }
        var promised = BoundedStorageSession.fullStreamPendingBytes()
        for download in manager.activeDownloads
        where download.downloadStatus == .downloading || download.downloadStatus == .processing {
            if let id, Self.mediaID(of: download) == id { continue }
            promised += Self.remainingBytes(of: download)
        }
        return max(0, free - promised)
    }

    /// What a download still has to write: its file less what is on disk,
    /// or its expected size before the torrent's metadata.
    private static func remainingBytes(of download: PTTorrentDownload) -> Int64 {
        let size = download.fileSize.longLongValue
        if size > 0 { return max(0, size - BoundedStorageSession.onDiskBytes(of: download)) }
        return (download.mediaMetadata[fileSizeKey] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Saving the progress

    private func saveIfNeeded(_ download: PTTorrentDownload) {
        guard let id = Self.mediaID(of: download), !deleting.contains(id) else { return }
        let progress = Double(download.torrentStatus.totalProgress)
        let last = lastSaves[id]
        guard DownloadsCatalog.shouldSave(progress: progress, lastSavedProgress: last?.progress,
                                          now: Date(), lastSaved: last?.date) else { return }
        save(download)
    }

    /// Writes the download's plist (progress, status, size) off the main
    /// thread, or before returning (`synchronously`: the app quits).
    private func save(_ download: PTTorrentDownload, synchronously: Bool = false) {
        guard let id = Self.mediaID(of: download), download.savePath != nil,
              download.downloadStatus != .failed else { return }
        let size = download.fileSize.longLongValue
        if size > 0, (download.mediaMetadata[Self.fileSizeKey] as? NSNumber)?.int64Value != size {
            var metadata = download.mediaMetadata
            metadata[Self.fileSizeKey] = NSNumber(value: size)
            download.mediaMetadata = metadata
        }
        lastSaves[id] = (Double(download.torrentStatus.totalProgress), Date())
        if synchronously {
            // After the writes already queued: the last one wins.
            saveQueue.sync { _ = download.save() }
        } else {
            saveQueue.async { _ = download.save() }
        }
    }

    /// Every unfinished download, now (the app leaves the foreground).
    @objc private func saveAll() {
        for download in manager.activeDownloads where download.downloadStatus != .processing {
            save(download)
        }
    }

    /// The same as the app quits: a few small plists, written before it exits.
    @objc private func saveAllBeforeQuitting() {
        for download in manager.activeDownloads where download.downloadStatus != .processing {
            save(download, synchronously: true)
        }
    }

    // MARK: - Keeping the Mac awake

    #if os(macOS)
    /// An activity while a download moves: App Nap would slow the torrent's
    /// timers down to a crawl with the window hidden, and idle sleep would
    /// stop it. The display may sleep. Released five minutes after the last
    /// motion (`DownloadsCatalog.awakeUntil`), taken again when bytes flow.
    private func updateActivity() {
        let now = Date()
        motion = DownloadsCatalog.motion(entries, previous: motion, now: now)
        let until = DownloadsCatalog.awakeUntil(motion, now: now)
        awakeCheck?.cancel()
        awakeCheck = nil
        if let until {
            if activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                 reason: "Offline downloads in progress")
                print("[Downloads] activity held: a download moves")
            }
            let check = DispatchWorkItem { [weak self] in self?.updateActivity() }
            awakeCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + until.timeIntervalSince(now) + 1, execute: check)
        } else if let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
            print("[Downloads] activity released: " + (motion.isEmpty ? "nothing runs" : "no download moved for five minutes"))
        }
    }
    #endif

    // MARK: - User-paused downloads

    private var userPaused: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.userPausedKey) ?? [])
    }

    private func markUserPaused(_ id: String, _ paused: Bool) {
        var set = userPaused
        let changed = paused ? set.insert(id).inserted : set.remove(id) != nil
        guard changed else { return }
        UserDefaults.standard.set(Array(set).sorted(), forKey: Self.userPausedKey)
    }

    #if DEBUG
    /// The fixtures (`DownloadsDebug`) are never resumed at launch.
    func noteFixturesUserPaused(_ ids: [String]) {
        for id in ids { markUserPaused(id, true) }
    }
    #endif

    // MARK: - Folders

    /// Folders of the download directory that hold no download and belong
    /// to none: deleted, in the background.
    private func removeOrphanFolders() {
        guard let directory = PTTorrentDownload.downloadDirectory() else { return }
        let owned = Set((manager.activeDownloads + manager.completedDownloads).compactMap {
            $0.savePath.map { ($0 as NSString).lastPathComponent }
        })
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let names = (try? fm.contentsOfDirectory(atPath: directory)) ?? []
            let folders: [DownloadsCatalog.Folder] = names.map { name in
                let path = (directory as NSString).appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                fm.fileExists(atPath: path, isDirectory: &isDirectory)
                let children = isDirectory.boolValue ? ((try? fm.contentsOfDirectory(atPath: path)) ?? []) : []
                let modified = (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date()
                return .init(name: name, isDirectory: isDirectory.boolValue,
                             hasMetadata: children.contains(where: DownloadsCatalog.isMetadataFile),
                             modified: modified)
            }
            for name in DownloadsCatalog.orphans(folders, owned: owned, now: Date()) {
                let path = (directory as NSString).appendingPathComponent(name)
                let size = TorrentCachePurge.allocatedSize(of: URL(fileURLWithPath: path, isDirectory: true))
                try? fm.removeItem(atPath: path)
                print("[Downloads] removed an orphan folder (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))")
            }
        }
    }

    /// Whether `folder` holds the plist of another download than `download`
    /// (two episodes of one season pack, from before each got its own folder).
    private static func folderHoldsOtherDownloads(_ folder: String, of download: PTTorrentDownload) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let index = (download.mediaMetadata["selectedFileIndex"] as? NSNumber).map { "Metadata-file-\($0.intValue).plist" }
        return names.contains { DownloadsCatalog.isMetadataFile($0) && $0 != index && $0 != "Metadata.plist" }
    }

    /// Whether `folder` is a child of the download directory: never the
    /// directory itself, never anything else.
    private static func isInsideDownloadDirectory(_ folder: String) -> Bool {
        guard let directory = PTTorrentDownload.downloadDirectory() else { return false }
        let parent = (URL(fileURLWithPath: folder).standardizedFileURL.deletingLastPathComponent().path as NSString).standardizingPath
        return parent == (URL(fileURLWithPath: directory).standardizedFileURL.path as NSString).standardizingPath
    }

    // MARK: - PTTorrentDownloadManagerListener

    func torrentStatusDidChange(_ torrentStatus: PTTorrentStatus, for download: PTTorrentDownload) {
        onMain { [weak self] in
            self?.saveIfNeeded(download)
            self?.scheduleRefresh()
        }
    }

    func downloadStatusDidChange(_ downloadStatus: PTTorrentDownloadStatus, for download: PTTorrentDownload) {
        onMain { [weak self] in
            guard let self else { return }
            // Coalesced: a failure reports its status, then the error
            // (`downloadDidFail`), which lists it again as failed.
            self.scheduleRefresh()
            if downloadStatus == .finished {
                self.lastSaves[Self.mediaID(of: download) ?? ""] = nil
                self.measureStorage()
            }
            #if os(iOS)
            // The manager's foreground resume also restarts one the user
            // paused that was still finding its file (`foregroundReturned`
            // sees it « processing »): paused again once it runs.
            if downloadStatus == .downloading, let id = Self.mediaID(of: download), self.userPaused.contains(id) {
                download.pause()
            }
            #endif
            #if !os(tvOS)
            if downloadStatus == .downloading { self.holdForNetworkIfNeeded(download) }
            #endif
        }
    }

    func downloadDidFail(_ download: PTTorrentDownload, withError error: Error) {
        onMain { [weak self] in
            guard let self, let id = Self.mediaID(of: download), !self.deleting.contains(id) else { return }
            print("[Downloads] \(id) failed: \(error.localizedDescription)")
            // In the UI's language and short: the engine's own sentence is
            // English.
            let failure = Self.failure(of: error, download: download)
            let text = DownloadsText()
            self.failed[id] = (download, text.failureReason(failure), download.savePath)
            self.refreshNow()
            Self.tell(title: "Download Failed".localized, message: text.failureSentence(failure) + ".")
        }
    }

    /// An alert wherever the user is, as on the Apple TV. The Mac: over the
    /// window in front; none open, the row says it.
    private static func tell(title: String, message: String) {
        #if os(macOS)
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK".localized)
        alert.beginSheetModal(for: window)
        #else
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK".localized, style: .default, handler: nil))
        alert.show(animated: true)
        #endif
    }

    /// The failure in the app's terms, as streaming reads it (`StreamFailure`).
    static func failure(of error: Error, download: PTTorrentDownload) -> DownloadsFailure {
        switch StreamFailure(error, streamer: download) {
        case .notEnoughSpace:
            let free = PTTorrentDownload.downloadDirectory().flatMap(freeSpace(at:))
            return .notEnoughSpace(bytesToFree: DownloadsFailure.bytesToFree(fileSize: fileSize(of: download), free: free))
        case .notEnoughSpaceForBoundedStorage(let bytes):
            return .notEnoughSpace(bytesToFree: bytes > 0 ? bytes : nil)
        case .fileError:
            return .fileError
        case .episodeNotInTorrent:
            return .episodeNotInTorrent
        case .other:
            let isEngines = (error as NSError).domain == PTTorrentStreamerError.errorDomain
            return .other(isEngines ? nil : error.localizedDescription)
        }
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}

// MARK: - Playing a download

extension PTTorrentStreamer {
    /// `startStreaming`, or — a finished offline download — its file at once
    /// (`PTTorrentDownload.play`: no torrent, no web server; the file's URL
    /// as both URLs). The players' start paths stay the same for both.
    func startStreamingOrPlayingDownload(fromMultiTorrentFileOrMagnetLink link: String,
                                         progress: @escaping PTTorrentStreamerProgress,
                                         readyToPlay: @escaping PTTorrentStreamerReadyToPlay,
                                         failure: @escaping PTTorrentStreamerFailure,
                                         selectFileToStream: @escaping PTTorrentStreamerSelection) {
        if let download = self as? PTTorrentDownload, download.downloadStatus == .finished {
            download.play { videoFileURL, videoFilePath in readyToPlay(videoFileURL, videoFilePath) }
            return
        }
        startStreaming(fromMultiTorrentFileOrMagnetLink: link, progress: progress, readyToPlay: readyToPlay,
                       failure: failure, selectFileToStream: selectFileToStream)
    }
}

// MARK: - Where the downloads are

/// The folder of the offline downloads: PopcornTorrent's own
/// (`PTTorrentDownload.downloadDirectory`) — Caches/Downloads on the Apple
/// TV, Documents/Downloads in the iPhone's container — except on the Mac,
/// where that is the user's ~/Documents/Downloads. There it is the app's
/// own folder in Application Support, set before the manager first loads.
enum DownloadsLocation {
    #if os(macOS)
    /// The downloads' folder is the app's own: downloads can be offered.
    private(set) static var isInstalled = false

    /// ~/Library/Application Support/<bundle id>/Downloads, created.
    static let macDirectory: String? = {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let path = DownloadsCatalog.appOwnedDownloadDirectory(applicationSupport: support.path,
                                                              bundleID: Bundle.main.bundleIdentifier)
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            print("[Downloads] cannot create the downloads folder: \(error.localizedDescription)")
            return nil
        }
        return path
    }()

    /// At launch, before anything asks the download manager: its class
    /// method answers the app's folder. PopcornTorrent offers no setting for
    /// it (`downloadDirectoryOverride` is per stream, and the manager starts
    /// its downloads itself), so the method's implementation is replaced —
    /// only PTTorrentDownload's own (streams keep their temporary folder),
    /// and only when the class defines it.
    static func install() {
        guard !isInstalled, let directory = macDirectory else { return }
        let selector = NSSelectorFromString("downloadDirectory")
        guard let metaclass = object_getClass(PTTorrentDownload.self),
              Self.defines(selector, in: metaclass),
              let method = class_getClassMethod(PTTorrentDownload.self, selector) else {
            print("[Downloads] PopcornTorrent changed: no download folder of the app's own, no downloads")
            return
        }
        let answer: @convention(block) (AnyObject) -> NSString? = { _ in directory as NSString }
        method_setImplementation(method, imp_implementationWithBlock(answer))
        isInstalled = PTTorrentDownload.downloadDirectory() == directory
            && PTTorrentStreamer.downloadDirectory() != directory
        print("[Downloads] folder: " + (isInstalled ? "the app's own (Application Support)" : "unchanged — no downloads"))
    }

    /// Whether `selector` is implemented by `metaclass` itself (not inherited).
    private static func defines(_ selector: Selector, in metaclass: AnyClass) -> Bool {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(metaclass, &count) else { return false }
        defer { free(methods) }
        return (0..<Int(count)).contains { method_getName(methods[$0]) == selector }
    }
    #endif

    /// Films are large and can be downloaded again: kept out of iCloud and
    /// Time Machine backups (the Apple TV backs nothing up).
    static func excludeFromBackup() {
        #if !os(tvOS)
        guard DownloadsStore.isAvailable, let path = PTTorrentDownload.downloadDirectory() else { return }
        var url = URL(fileURLWithPath: path, isDirectory: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }
}

#if DEBUG
/// `-PTDebugDownloadFixtures YES`: before the download manager loads, the
/// download directory gets made-up downloads (screenshots, UI tests): a
/// movie and an episode downloaded, a movie and an episode paused, a 4K
/// movie paused at its start, one « downloading » and one failed. Their
/// files are sparse (they take no space), their magnets fake: they are
/// never resumed. Pause, resume and try again only change their state
/// here; Delete deletes their folders for real.
enum DownloadsDebug {
    /// `YES`: the fixtures; `empty`: none (the earlier ones removed), for
    /// the empty page.
    static var isActive: Bool {
        guard let value = UserDefaults.standard.string(forKey: "PTDebugDownloadFixtures") else { return false }
        return value != "NO" && value != "0"
    }
    private static var writesFixtures: Bool { UserDefaults.standard.string(forKey: "PTDebugDownloadFixtures") != "empty" }

    struct Simulation {
        var phase: DownloadsEntry.Phase
        var progress: Double
        var bytesPerSecond: Int64
    }

    /// The fixtures' made-up states, by media id.
    private(set) static var simulated: [String: Simulation] = [:]
    private(set) static var fixtureIDs: Set<String> = []

    private struct Fixture {
        let id: String
        let title: String
        let poster: String
        let show: (id: String, title: String, poster: String)?
        let season: Int
        let episode: Int
        let size: Int64
        let progress: Double
        let finished: Bool
        let simulation: Simulation?
    }

    private static func poster(_ imdb: String) -> String { "https://images.metahub.space/poster/medium/\(imdb)/img" }
    private static func backdrop(_ imdb: String) -> String { "https://images.metahub.space/background/medium/\(imdb)/img" }

    private static var fixtures: [Fixture] {
        let gb: Int64 = 1_000_000_000
        return [
            Fixture(id: "tt7526136", title: "Heart of the Beast", poster: poster("tt7526136"), show: nil, season: 0, episode: 0,
                    size: 2_640_000_000, progress: 1, finished: true, simulation: nil),
            Fixture(id: "tt0077651", title: "Halloween", poster: poster("tt0077651"), show: nil, season: 0, episode: 0,
                    size: 2_410_000_000, progress: 0.42, finished: false,
                    simulation: Simulation(phase: .downloading, progress: 0.42, bytesPerSecond: 3_100_000)),
            Fixture(id: "tt35538033", title: "Resident Evil", poster: poster("tt35538033"), show: nil, season: 0, episode: 0,
                    size: 18_400_000_000, progress: 0.08, finished: false, simulation: nil),
            Fixture(id: "tt38515310", title: "A Dog's Perfect Christmas", poster: poster("tt38515310"), show: nil, season: 0, episode: 0,
                    size: 1_900_000_000, progress: 0.17, finished: false,
                    simulation: Simulation(phase: .failed(DownloadsText().failureReason(.notEnoughSpace(bytesToFree: 1_900_000_000))),
                                           progress: 0.17, bytesPerSecond: 0)),
            Fixture(id: "tt27995113-1-3", title: "Hunted", poster: "",
                    show: ("tt27995113", "Black Doves", poster("tt27995113")), season: 1, episode: 3,
                    size: 1 * gb + 210_000_000, progress: 1, finished: true, simulation: nil),
            Fixture(id: "tt31510819-1-5", title: "Out of the Frying Pan", poster: "",
                    show: ("tt31510819", "MobLand", poster("tt31510819")), season: 1, episode: 5,
                    size: 1 * gb + 640_000_000, progress: 0.73, finished: false, simulation: nil),
        ]
    }

    /// Writes the fixtures (AppDelegate, before anything uses the manager).
    static func prepareAtLaunch() {
        guard isActive, DownloadsStore.isAvailable, let directory = PTTorrentDownload.downloadDirectory() else { return }
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: directory)) ?? [] where name.hasPrefix("Fixture ") {
            try? fm.removeItem(atPath: (directory as NSString).appendingPathComponent(name))
        }
        guard writesFixtures else { return }
        for (index, fixture) in fixtures.enumerated() {
            let folder = (directory as NSString).appendingPathComponent("Fixture \(index) \(fixture.title)")
            try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let file = fixture.title.replacingOccurrences(of: " ", with: ".") + ".2026.1080p.WEB.mkv"
            let path = (folder as NSString).appendingPathComponent(file)
            fm.createFile(atPath: path, contents: nil)
            // Sparse: the size is the file's, the space taken nothing.
            if let handle = FileHandle(forWritingAtPath: path) {
                try? handle.truncate(atOffset: UInt64(fixture.size))
                try? handle.close()
            }
            var metadata: [String: Any]
            if let show = fixture.show {
                let showMetadata: [String: Any] = [
                    MPMediaItemPropertyTitle: show.title,
                    MPMediaItemPropertyMediaType: NSNumber(value: MPMediaType.tvShow.rawValue),
                    MPMediaItemPropertyPersistentID: show.id,
                    MPMediaItemPropertyArtwork: show.poster,
                    MPMediaItemPropertyBackgroundArtwork: backdrop(show.id),
                    MPMediaItemPropertySummary: "",
                ]
                metadata = [
                    MPMediaItemPropertyTitle: fixture.title,
                    MPMediaItemPropertyMediaType: NSNumber(value: DownloadsStore.episodeMediaType),
                    MPMediaItemPropertyPersistentID: fixture.id,
                    MPMediaItemPropertyArtwork: backdrop(show.id),
                    MPMediaItemPropertyBackgroundArtwork: backdrop(show.id),
                    MPMediaItemPropertySummary: "",
                    MPMediaItemPropertyShow: showMetadata,
                    MPMediaItemPropertyEpisode: fixture.episode,
                    MPMediaItemPropertySeason: fixture.season,
                ]
            } else {
                metadata = [
                    MPMediaItemPropertyTitle: fixture.title,
                    MPMediaItemPropertyMediaType: NSNumber(value: MPMediaType.movie.rawValue),
                    MPMediaItemPropertyPersistentID: fixture.id,
                    MPMediaItemPropertyArtwork: fixture.poster,
                    MPMediaItemPropertyBackgroundArtwork: backdrop(fixture.id),
                    MPMediaItemPropertySummary: "",
                ]
            }
            metadata["filePathOrLink"] = "magnet:?xt=urn:btih:" + String(repeating: "0", count: 39) + String(index) + "&dn=fixture"
            metadata["selectedFileIndex"] = NSNumber(value: 0)
            metadata["selectedFilePath"] = file
            metadata["downloadStatus"] = NSNumber(value: fixture.finished ? PTTorrentDownloadStatus.finished.rawValue : PTTorrentDownloadStatus.paused.rawValue)
            metadata["progress"] = NSNumber(value: Float(fixture.progress))
            metadata[DownloadsStore.fileSizeKey] = NSNumber(value: fixture.size)
            (metadata as NSDictionary).write(toFile: (folder as NSString).appendingPathComponent("Metadata-file-0.plist"), atomically: true)
            if let simulation = fixture.simulation { simulated[fixture.id] = simulation }
        }
        fixtureIDs = Set(fixtures.map(\.id))
        DownloadsStore.shared.noteFixturesUserPaused(Array(fixtureIDs))
        print("[Downloads] \(fixtures.count) fixtures written")
    }

    /// What the fixtures still listed would take on disk.
    static var simulatedUsedBytes: Int64 {
        let listed = Set(DownloadsStore.shared.entries.map(\.id))
        return fixtures.filter { listed.contains($0.id) }
            .reduce(Int64(0)) { $0 + Int64(Double($1.size) * (simulated[$1.id]?.progress ?? $1.progress)) }
    }

    static func apply(to entry: inout DownloadsEntry) {
        guard let simulation = simulated[entry.id] else { return }
        entry.phase = simulation.phase
        entry.progress = simulation.progress
        entry.bytesPerSecond = simulation.bytesPerSecond
    }

    /// A fixture paused: true (the engine is left alone).
    static func pause(_ id: String) -> Bool {
        guard fixtureIDs.contains(id) else { return false }
        if var simulation = simulated[id] {
            simulation.phase = .paused
            simulation.bytesPerSecond = 0
            simulated[id] = simulation
        }
        return true
    }

    /// A fixture resumed (or tried again): « downloading », made up.
    static func resume(_ id: String) -> Bool {
        guard fixtureIDs.contains(id) else { return false }
        let progress = simulated[id]?.progress ?? fixtures.first { $0.id == id }?.progress ?? 0
        simulated[id] = Simulation(phase: .downloading, progress: progress, bytesPerSecond: 2_400_000)
        return true
    }

    static func forget(_ id: String) {
        simulated[id] = nil
    }
}
#endif
