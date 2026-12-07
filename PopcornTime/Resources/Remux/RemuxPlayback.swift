

import Foundation
import GCDWebServer
import PopcornTorrent
import PopcornKit

/// Drives MKVToHLSRemuxSession against the still-downloading torrent file and
/// serves it to AVPlayer as a **complete VOD** HLS presentation:
///
///  - The media playlists span the movie's TOTAL duration (from the MKV
///    header) from the first request: segments already remuxed get their
///    real durations; the others get their PLANNED durations when the
///    file's keyframe index (Matroska Cues) is readable at that point — a
///    complete file, or a torrent whose last pieces came first
///    (PopcornTorrent fetches them before `readyToPlay`) — which makes the
///    list exact (`MKVToHLSRemuxSession.isPlaylistFromKeyframeIndex`);
///    otherwise one-grid-slot estimates adding up to that duration
///    (`targetDuration`, raised for long-GOP files so that no segment index
///    is lost), each starting within one keyframe interval of its segment's
///    media start — within half a slot once the target was raised. ENDLIST
///    is always present. AVPlayer therefore shows the full timeline and
///    scrubber from the first second — no "live" badge. That EXTINF list is
///    FROZEN the first time a media playlist is served
///    (`MKVToHLSRemuxSession.mediaPlaylist`; AVPlayer's seconds live on it:
///    `playerTimelineDurations()`): every rendition, every later request
///    and every later AVPlayerItem (a starvation rebuild, an audio switch)
///    gets byte-identical playlists (RFC 8216 §4.3.3.5: a VOD playlist
///    cannot change). AVPlayer re-times a segment it seeks into to its
///    listed start, so an estimated entry off its media start shifts the
///    picture against the clock until the next seek — by that much, or, on
///    a fresh item, which can place that segment at its listed start plus
///    the offset of a segment it had prebuffered, by the difference of the
///    two offsets: up to about one slot; and after
///    a subtitle rendition was turned on then off, AVPlayer can stall ~10 ms
///    before the end of a movie whose end it plays from such a segment (no
///    DidPlayToEnd) — the players' stuck-on-complete-data watch handles
///    that. A file whose header has no Duration (or an absurd one, beyond
///    `MKVToHLSRemuxSession.maxHeaderDurationSeconds`) gets EVENT playlists
///    instead (existing segments only, reloaded by AVPlayer, append-only;
///    ENDLIST once the remux has finished). The master playlist is
///    byte-stable once served too, except that OpenSubtitles renditions
///    assigned later (`subtitles`) are listed in the masters fetched after
///    that. An OpenSubtitles file whose download or conversion failed
///    DEFINITIVELY (`ExternalSubtitleFailure`: an HTTP 404 / 410…, a quota
///    page or a file that doesn't convert) before a served master listed it
///    is left out (`externalRenditions`; one that fails later stays listed,
///    and so does one whose failure was TRANSIENT — no answer, HTTP 429 /
///    5xx — which is tried again) — the preferred-language one is fetched as
///    soon as the list is known, `onReady` waiting for it
///    (`readyFetchHoldSeconds` at most): when it can't be shown, no
///    rendition carries that language, so AVFoundation (OS 27) can offer its
///    own translation into it instead.
///  - Requests for segments that aren't remuxed yet are HELD by the server
///    (long-poll) until the remuxer produces them, so seeking within the
///    downloaded range just works and seeking ahead waits like buffering.
///    Held requests sit in a waiter table resolved by one timer — no thread
///    is blocked, however many AVPlayer (and its retries) keeps open.
///  - Audio is demuxed: one rendition per playable audio track (the only way
///    to attach `CHANNELS="16/JOC"`, the token tvOS reads to light the
///    receiver's Dolby Atmos badge). Embedded text subtitles are segmented
///    WebVTT renditions; OpenSubtitles files are exposed as extra subtitle
///    renditions (converted to WebVTT on demand). All of them appear in
///    AVPlayer's own audio / subtitle pickers.
///  - Anything the remuxer can't play natively (DTS/TrueHD-only audio, VP9,
///    a non-Matroska payload…) is reported through `onFailure` within
///    seconds, so the caller can fall back to VLC.
///  - The owner reports where its player is about once a second
///    (`updatePlaybackPositions`): `played`, the last position playback
///    actually reached, and `wanted`, where the player needs data now (the
///    playhead, a pending seek target, a starvation recovery's resume time).
///    Those are AVPlayer seconds, on the timeline of the playlists it was
///    served (the frozen EXTINF list): every position, anchor and segment
///    span below is mapped through that list (`playerTimeline`), never
///    through the durations the remux really cut.
///  - The remux runs at most `lookaheadSeconds` (L, ≈ 3 min) past its
///    anchor: the furthest of the segments under `played` and `wanted` and
///    of the segments AVPlayer requested that are still wanted — received in
///    the last `requestAnchorLifetime` (30 s: AVPlayer re-requests a segment
///    it still waits for every few seconds), and either after the owner's
///    latest report or within one lookahead window of the reported `wanted`
///    segment. A seek or resume far ahead pulls the remux there at once (its
///    request comes first), while an abandoned one stops pulling it at the
///    next report (after 30 s without reports): the remux copy ahead of the
///    player stays at about L.
///  - On a torrent whose file has a usable keyframe index, the remux's one
///    pass can be MOVED instead of only running in file order (NATIVE JUMPS,
///    below): to the saved position of a film that is still downloading, to
///    a far seek target, back into what such a move skipped. A segment a
///    move skipped is a HOLE — listed, not on disk, written when playback
///    goes there: its request is held like one for a segment still to come,
///    and the disk budget neither counts nor evicts it.
///  - A disk budget bounds the remux copy (`allowedKeptBytes`): the free
///    space + the deletable segments the remux keeps − a 2 GiB reserve −
///    what the torrent still has to write − one lookahead at the output
///    rate. It is re-evaluated every 10 s, every 256 MiB written and after a
///    failed write; in between, the remux's and the torrent's own writes
///    and deletions cancel out in it. While the written segments fit,
///    nothing is deleted: the span a far seek skipped stays, and going back
///    there plays natively. Over the budget, the written segment furthest
///    from every position — `played` and `wanted` (0 while neither is
///    reported: an item not positioned yet loads segment 0 first), the
///    start of the lookahead anchor (a far request not reported yet) and,
///    while it lies ahead of `played` or `wanted`, the start of the sticky
///    budget anchor (the highest anchor the pump wrote toward: it does not
///    fall back when AVPlayer's requests age out during a pause nor when the
///    playhead moves back, only after a jump of more than L + 3 min away
///    from it — `stickyBudgetAnchor`) — goes first, in every rendition:
///    from the pump before its next write (a pump-ahead on a tight disk
///    deletes what it skips as it writes it) and after each report. Never deleted: init segments, segment 0 of every rendition (a
///    fresh AVPlayerItem loads it first) and, for each of those positions X,
///    every segment overlapping [X − 3 min, X + L]. Linear playback thus
///    deletes the oldest segments behind `played` first: a rewind window as
///    long as the budget allows (`keepBehindSeconds`) and never shorter
///    than 3 min, and a pause, or a rewind within that window, plays on
///    natively — what the remux already wrote ahead of it stays too. A
///    deleted segment is gone for good (`prunedIndexes`, `isAvailable`
///    false, 404 once playback needs it; the remux never writes it again).
///  - A segment that can't be written (disk full…) is never announced as
///    existing; the budget is re-evaluated (fresh free space) and enforced
///    before each retry, and after a few failed retries the remux stops:
///    `onFailure` before `onReady`, else `onHalted` (once) and
///    `failureReason` is set.
///
/// HTTP semantics, which the players rely on — 404 means "this will NEVER
/// exist", and is only ever given for media segments and unknown names:
///  - Playlists (`master.m3u8`, `video.m3u8`, `audio{i}.m3u8`,
///    `subs{j}.m3u8`): 200 with the text described above (404 only before
///    `onReady`, when no client knows the URL yet, and for a rendition the
///    session doesn't have).
///  - Media segments (init + vseg / a{i}seg / s{j}seg):
///    - 200 (or 206 for a byte range): the file.
///    - 404: a pruned segment once playback needs it (it then fires
///      `onUnavailableSegmentRequested`, whose doc has the exact rule), an
///      index past the end of a finished or halted remux, or a rendition
///      the session doesn't have. AVPlayer retries a 404 with a growing
///      backoff for about 30 s, then posts FailedToPlayToEnd
///      (NSURLErrorFileDoesNotExist -1100 ← CoreMedia -12938): the players
///      hand over to VLC on the signals above instead of waiting for that.
///    - A pruned segment more than about one segment AHEAD of the playhead
///      (AVPlayer prefetching into a deleted span) is held like a segment
///      still to come, until a report newer than the request puts the
///      playhead within about one segment of it (404 then), the hold
///      deadline (503) or `stop()` (410): the media AVPlayer has buffered
///      keeps playing natively meanwhile. One the playhead is in or about to
///      reach, or one behind the last played position (a rewind past the
///      kept media), answers 404 at once; one the playhead jumped past, or
///      that an item still loading at 0 asks for before its resume seek,
///      stays held (details: `onUnavailableSegmentRequested`).
///    - Anything that may still appear is held (long-poll,
///      `longPollTimeout`). When the hold deadline passes, the answer is 503
///      with `Retry-After: 1`, never 404. A third request for the same name
///      answers the oldest held one with 503 (AVPlayer re-requesting after
///      its own timeout).
///  - External subtitles (`sub_{key}.m3u8`, `sub_{key}.vtt`, OpenSubtitles):
///    a key of `subtitles`, or one a served master playlist listed, is
///    never answered 404. When its download or its conversion fails,
///    `sub_{key}.vtt` answers 200 with an empty WebVTT carrying the
///    session's X-TIMESTAMP-MAP (the failure is logged once) — at once, and
///    for `externalSubtitleRetryInterval` without a new download, after a
///    DEFINITIVE failure or after `externalSubtitleTransientAttempts`
///    TRANSIENT ones in a row; after a single transient failure the request
///    is held for another attempt `externalSubtitleTransientRetryDelay`
///    later instead (when its own bound, below, ends after that attempt's
///    start), and answered that way only when it fails too or takes more
///    than `externalSubtitleRetryHoldSeconds`. Whatever attempt it waits for
///    — the prefetch's, one it started, a retry — a request is held at most
///    `externalSubtitleRequestHoldSeconds` from its arrival: AVPlayer keeps
///    an item that selected the rendition unready until the file is
///    answered, so a slow or silent OpenSubtitles host must not push it past
///    the owners' readiness timeout. It then gets the empty WebVTT and the
///    download goes on: its file, if it comes, serves the next requests (an
///    item a recovery rebuilds). AVPlayer plays on without that subtitle — a
///    404 on a selected rendition would keep the item from becoming ready,
///    or fail it later (-1100), and the players take a 404 for "gone, hand
///    over to VLC". Any other key is an unknown name: 404.
///  - 410 once `stop()` ran (every held request — a media segment's or a
///    `sub_{key}.vtt` — gets it exactly once).
final class RemuxPlayback {

    // CONTRACT (A4 implements, B1 consumes) ---------------------------------

    /// Matroska-family payloads (.mkv / .mk3d / .webm) — the remuxer decides
    /// itself (fast) whether the tracks are playable natively.
    static func canAttemptRemux(fileName: String) -> Bool {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (trimmed as NSString).pathExtension.lowercased()
        return ["mkv", "mk3d", "webm"].contains(ext)
    }

    /// Preferred audio / subtitle languages (ISO 639-1, priority order) —
    /// set before `start()`; drive the DEFAULT renditions.
    var preferredAudioLanguages: [String] = []
    var preferredSubtitleLanguages: [String] = []
    /// Set before `start()`: the subtitle languages, decided from the
    /// language the DEFAULT audio plays once the file's tracks are read — in
    /// place of `preferredSubtitleLanguages` (`MKVToHLSRemuxSession.Options`).
    var subtitleLanguagesWhileHearing: ((_ heard: String) -> [String])?

    /// The profile's languages for the title playing, as the players set
    /// them before `start()`: the preferred audio language, else the title's
    /// original version (`PlaybackLanguagePreferences.preferredAudioLanguageCodes`);
    /// the subtitles for the audio heard — assumed the preferred language
    /// until the remux knows its DEFAULT.
    func followProfileLanguages() {
        preferredAudioLanguages = PlaybackLanguagePreferences.preferredAudioLanguageCodes
        // A learnt subtitle language only when the audio asked for is
        // another (the subtitle controller decides on the audio heard).
        preferredSubtitleLanguages = PlaybackLanguagePreferences.preferredSubtitleLanguageCode(
            whileHearing: PlaybackLanguagePreferences.preferredAudioLanguageCode).map { [$0] } ?? []
        // Decided again from the DEFAULT audio once the file's tracks are
        // read: the original version may play instead.
        let subtitleRule = PlaybackLanguagePreferences.subtitleRule
        subtitleLanguagesWhileHearing = { heard in subtitleRule.code(whileHearing: heard).map { [$0] } ?? [] }
    }
    /// Release name carried HDR / DV tags (last-resort VIDEO-RANGE hint).
    var releaseHintsHDR = false

    /// Human-readable renditions for stats overlays ("Vidéo HEVC Main 10 ·
    /// HDR10 · 3840×2160", "Audio 1: Français — E-AC-3 5.1 Atmos (défaut)"…).
    var renditionSummary: [String] {
        guard let session = session, let video = session.video else { return [] }
        var lines = ["Vidéo \(video.summary)"]
        for rendition in session.audioRenditions {
            lines.append("Audio \(rendition.index + 1): \(rendition.name)\(rendition.isDefault ? " (défaut)" : "")")
        }
        for rendition in session.subtitleRenditions {
            lines.append("Sous-titres \(rendition.index + 1): \(rendition.name)\(rendition.isDefault ? " (défaut)" : "")")
        }
        let external = externalRenditions(defaultAllowed: false)
        if !external.isEmpty {
            lines.append("OpenSubtitles: " + external.map(\.language).joined(separator: ", "))
        }
        return lines
    }

    // -----------------------------------------------------------------------

    /// Set to true BEFORE `start()` when the caller is still fetching
    /// OpenSubtitles results, false (or assign `subtitles`) when done:
    /// `onReady` is then held so the subtitles make it into the master
    /// playlist (AVPlayer fetches it only once) — until the caller assigns
    /// `subtitles` (the players do at `SubtitleSearch.startHold` after the
    /// search began at the latest, with an empty list; a list assigned
    /// later is in the master of the next item built — the players build
    /// one for it: `LateSubtitlesWatch`), 5 ticks at most —,
    /// then — while the preferred-language file is being fetched
    /// (`subtitles`) — up to `readyFetchHoldSeconds` more. Default false.
    var externalSubtitlesPending: Bool {
        get { stateLock.withLock { lockedSubtitlesPending } }
        set { stateLock.withLock { lockedSubtitlesPending = newValue } }
    }

    /// A master playlist was served: a player has read it (AVPlayer does
    /// once per item), with the `subtitles` known at that moment — a list
    /// assigned afterwards is not in that item's menu (`LateSubtitlesWatch`).
    var hasServedMaster: Bool { stateLock.withLock { lockedLoggedMaster } }

    /// The remux session (created on the pump queue at the first tick).
    var session: MKVToHLSRemuxSession? { stateLock.withLock { lockedSession } }

    /// Why the remux stopped for good, nil while it is healthy: the reason
    /// given to `onFailure` (before `onReady`), or — after `onReady` — the
    /// reason given to `onHalted` (a segment that couldn't be written: disk
    /// full…). Thread-safe. Lets the player tell "the remux itself failed →
    /// VLC" from "the download is slow at the playhead" (AVPlayer stalls and
    /// -12889 errors look the same in both cases).
    var failureReason: String? { stateLock.withLock { lockedFailureReason } }

    /// The torrent being downloaded into `localFile` (nil: a local file).
    /// Only a COMPLETE download lets the remux treat the file as final.
    weak var streamer: PTTorrentStreamer? {
        didSet { if streamer != nil { stateLock.withLock { lockedHadStreamer = true } } }
    }

    /// Subtitles offered as native tracks (OpenSubtitles model objects).
    /// Assigned from the main thread, read by the HTTP handlers (locked).
    /// The file the master playlist flags DEFAULT — the first preferred
    /// language, when the movie has no non-forced track of its own in it —
    /// is fetched as soon as the list is known and segment 0 exists, and
    /// `onReady` waits for it at most `readyFetchHoldSeconds` beyond the
    /// `externalSubtitlesPending` hold: one that definitively can't be shown
    /// is then left out of the master (`externalRenditions`).
    var subtitles: [Subtitle] {
        get { stateLock.withLock { lockedSubtitles } }
        set {
            #if DEBUG
            let newValue = Self.withDebugExternalSubtitle(newValue)
            #endif
            stateLock.withLock {
                lockedSubtitles = newValue
                lockedSubtitlesPending = false
            }
            workQueue.async { [weak self] in
                self?.prefetchPreferredExternalSubtitle()
                // The hold on `onReady` is over: at once, not at the next
                // tick (up to a second later).
                self?.fireReadyIfDue(countsHoldTick: false)
            }
        }
    }

    /// Called once on the main queue with the master playlist URL.
    var onReady: ((URL) -> Void)?
    /// Called once on the main queue when native playback is impossible
    /// (unsupported tracks, unreadable file…) — fall back to VLC.
    var onFailure: ((String) -> Void)?

    /// Called on the main queue when the automatic subtitle sync retimed the
    /// OpenSubtitles file of `key` (`sub_{key}`): it is served retimed from
    /// now on. AVPlayer reads a WebVTT once per item, so when that rendition
    /// is the one on screen the owner rebuilds its item
    /// (`SubtitleRetimeWatch`); otherwise the next item loads it.
    var onExternalSubtitleRetimed: ((_ key: String) -> Void)? {
        get { stateLock.withLock { lockedOnRetimed } }
        set { stateLock.withLock { lockedOnRetimed = newValue } }
    }

    /// The names of the release played (the file's, its torrent folder's:
    /// `SubtitleFileContext.releaseNames(ofFile:)`). With the film's length
    /// and frame rate once the header is read, they pick which OpenSubtitles
    /// row of each language `sub_{key}` serves (`SubtitleMatching`): with
    /// none, the best one by the plain score, as before. Set before `start()`.
    var subtitleReleaseNames: [String] {
        get { stateLock.withLock { lockedReleaseNames } }
        set { stateLock.withLock { lockedReleaseNames = newValue } }
    }

    /// The rows the moviehash search found for this very file and title
    /// (`SubtitleHashLookup`, usually after playback started): they win their
    /// language. A language whose file was already fetched is fetched again
    /// with the new pick and served instead under the same URI — the
    /// automatic sync starts over on it — and when a player had requested
    /// the old one, `onExternalSubtitleRetimed(key)` tells the owner, which
    /// rebuilds its item if that language is on screen
    /// (`SubtitleRetimeWatch`). A language not fetched yet simply fetches
    /// the new pick; a download in flight is redone with it when it ends.
    /// Any thread.
    func applyMovieHashMatches(_ rows: [Subtitle]) {
        stateLock.withLock { lockedHashMatches = rows }
        workQueue.async { [weak self] in self?.replaceExternalSubtitlesForHashMatches() }
    }

    /// The automatic sync of the OpenSubtitles files (`SubtitleAutoSync`);
    /// nil when « Automatic Subtitle Sync » is off (read when the object is
    /// made: a change applies from the next playback).
    let subtitleSync: SubtitleAutoSync?

    /// Test hook (and `-PTDebugExternalSubtitle`): a subtitle whose link is a
    /// file URL is read from disk instead of downloaded. Off in the app: an
    /// OpenSubtitles answer never points at a local file.
    static var readsLocalSubtitleFiles = false

    /// Test hook (and `-PTDebugSubtitleSyncQuick`): the schedule of the
    /// automatic sync instead of the standard one. Set before creating the object.
    static var subtitleSyncScheduleOverride: SubtitleAutoSyncSchedule?

    /// The remux key ("fr", "pt-br") of a subtitle language tag: what
    /// `sub_{key}` and `onExternalSubtitleRetimed` use.
    static func externalKey(languageTag: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        return String(languageTag.lowercased().unicodeScalars.filter { allowed.contains($0) }.map(Character.init))
    }

    /// Test hook: the WebVTT served for `sub_{key}.vtt` (downloaded and
    /// converted when needed), nil when it can't be had.
    func externalSubtitleData(forKey key: String, completion: @escaping (Data?) -> Void) {
        externalVTT(forKey: key, isRequest: false, completion: completion)
    }

    // SHARED API (fix round 4: A4 implements, B1 + harnesses consume) -------

    /// Called ONCE on the main queue when the session stops producing AFTER onReady
    /// (write failure / disk full). Never called after stop(), never before onReady (onFailure covers that).
    var onHalted: ((_ reason: String) -> Void)? {
        get { stateLock.withLock { lockedOnHalted } }
        set { stateLock.withLock { lockedOnHalted = newValue } }
    }
    /// Called on the main queue when AVPlayer requests a media segment that was pruned and will never be
    /// served again, once playback is about to need it (`prunedRequestDecision`), together with that
    /// request's 404:
    ///  - at once when the playhead is in the segment or within about one segment before it — the
    ///    playhead of the owner's latest report, or, once playback has run, a lower one when AVPlayer
    ///    requested kept segments far behind it since (a seek back that report doesn't know yet:
    ///    « recommencer » in the kept segment 0 while segment 1 is pruned) — and for a segment that starts
    ///    at or before the last played position when nothing hints at such a seek (a rewind past the kept
    ///    media);
    ///  - otherwise the request is HELD — AVPlayer plays what it has buffered natively meanwhile — until a
    ///    report NEWER than the request puts the playhead in the segment or within about one segment
    ///    before it. A request the playhead has jumped past, or one an item makes while still loading at 0
    ///    before its resume seek (nothing played yet), stays held: no 404, no callback; the hold deadline
    ///    (503) or `stop()` (410) answers it.
    /// Argument: that segment's start on the PLAYER timeline (seconds, 0-based) — which can lie a few
    /// seconds AHEAD of the playhead: hand over at min(playhead, argument). Coalesced: at most once per 2 s.
    /// Segment 0 is never pruned, but an AVPlayerItem that is NOT positioned before it loads (it starts
    /// at 0) may prefetch segments 1, 2… before its seek: requests of those can fire this too if they were
    /// pruned. Position a fresh item before attaching it (or ignore the callback until its seek is done).
    var onUnavailableSegmentRequested: ((_ playerSeconds: Double) -> Void)? {
        get { stateLock.withLock { lockedOnUnavailable } }
        set { stateLock.withLock { lockedOnUnavailable = newValue } }
    }
    /// Called on the main queue when AVPlayer asks for a HOLE behind the position last reported — a video
    /// segment a jump skipped, held until it is written — while playback has run and no start lock is
    /// set (`HoleRequestRule.isSeekBehind`): the player is seeking there although the position reported
    /// does not say so (on the Apple TV, `currentTime()` keeps the time from before a held seek). Nothing
    /// is decided here — a jump is still decided only on the positions reported: the owner reports that
    /// position (`updatePlaybackPositions`) when it is news to it. Arguments: the segment's span on the
    /// player timeline. Coalesced: at most once per 2 s for the same segment.
    var onHoleRequested: ((_ start: Double, _ end: Double) -> Void)? {
        get { stateLock.withLock { lockedOnHoleRequested } }
        set { stateLock.withLock { lockedOnHoleRequested = newValue } }
    }
    /// False when the segment covering `playerSeconds` (the player timeline: `playerTimeline`) was pruned
    /// (deleted for good, `prunedIndexes`).
    func isAvailable(playerSeconds: Double) -> Bool {
        guard playerSeconds.isFinite, let session = session else { return true }
        return !isPruned(Self.segmentIndex(coveringPlayerSeconds: max(0, playerSeconds),
                                           durations: Self.playerTimeline(session),
                                           targetDuration: session.targetDuration))
    }
    /// Test hook: overrides the free-space query of the output volume (nil = the real query).
    /// A provider returning nil for a URL falls back to the real query.
    static var freeSpaceProvider: ((URL) -> Int64?)?
    /// Test hook: long-poll deadline for held segment requests (default 120 s).
    static var longPollTimeout: TimeInterval = 120

    // SHARED API (fix round 6: A6 implements, B3 + harnesses consume) -------

    /// Positions of the owner's player, reported about once a second (main queue) — INCLUDING while a
    /// starvation recovery waits. Cheap and thread-safe.
    ///  - played: the last position playback actually reached (`PlayedPositionTracker.lastPlayedTime`);
    ///    nil before playback has run.
    ///  - wanted: where the player needs data now: while a starvation recovery waits, its `resumeTime`;
    ///    otherwise `player.currentTime()` (the playhead, or a pending seek target — AVPlayer reports the
    ///    target at once). nil when unknown (not finite, < 0).
    /// Drives the lookahead of the remux, the disk budget's deletions and the answers to requests for
    /// pruned segments (see the class doc and `onUnavailableSegmentRequested`).
    /// A report with neither position counts as no report: AVPlayer's recent requests alone anchor the
    /// lookahead, and the budget protects the anchor's region and segment 0's.
    func updatePlaybackPositions(played: Double?, wanted: Double?) {
        let played = played.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        var wanted = wanted.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let now = Self.uptime
        let targetDuration = session?.targetDuration ?? 0
        stateLock.withLock {
            // The start lock (`commitResume`): an item loaded at 0 reports 0 until its
            // resume seek is issued. Until playback has run, or the player reports a
            // position near the resume point, the position wanted is the resume point.
            if let pin = lockedStartPin {
                if played != nil || (wanted.map { $0 >= pin - 2 * targetDuration } ?? false) {
                    lockedStartPin = nil
                } else {
                    wanted = pin
                }
            }
            lockedPlayedSeconds = played
            lockedWantedSeconds = wanted
            lockedPositionsReportedAt = played != nil || wanted != nil ? now : nil
        }
        noteWantedPastRemux(wanted)
        enforceDiskBudget(.report)
        // Requests for pruned segments held until a report newer than them: decided now.
        resolveHeldRequestsSoon()
        noteReportForJumps(played: played, wanted: wanted)
    }

    /// True once the remux has finished: the end of the presentation is written and the conversion is
    /// at rest (some segments may have been pruned since; after a jump, some may still be holes —
    /// `holeIndexes` — and the conversion runs again, this false meanwhile, when playback goes back
    /// into one). Thread-safe.
    var isFinished: Bool {
        let (finished, session) = stateLock.withLock { (lockedFinished, lockedSession) }
        guard finished else { return false }
        guard let session = session, session.hasJumped else { return true }
        return session.isTailWritten && session.nextSegmentIndex == session.progress.segmentsWritten
    }

    /// The film's end is converted (its last segments and the playlists' end are written; holes a
    /// jump left may remain). Before that, an end of the AVPlayer item is no end of the file
    /// (`TrickPlayScanWatch.isFileEnd`). Thread-safe.
    var isEndConverted: Bool { session?.isTailWritten == true }

    /// Indexes of the segments deleted for good (never 0), in every rendition. Thread-safe copy.
    var prunedIndexes: IndexSet { stateLock.withLock { lockedPruned } }

    // -----------------------------------------------------------------------

    /// The rewind depth (s) the current disk budget gives linear playback
    /// (`rewindSeconds(allowedKeptBytes:outputBytesPerSecond:)` of the latest
    /// evaluation): what the allowance holds beyond one lookahead, at least
    /// `minimumKeepBehindSeconds` (kept behind every position whatever the
    /// budget). Diagnostics — no fixed window decides what goes: the budget
    /// deletes the segments furthest from the positions first. Thread-safe.
    var keepBehindSeconds: Double {
        let (allowed, rate) = stateLock.withLock { (lockedAllowedKeptBytes, lockedBudgetRate) }
        return Self.rewindSeconds(allowedKeptBytes: allowed, outputBytesPerSecond: rate)
    }

    /// Highest segment index deleted so far (-1: none). Diagnostics: the
    /// pruned indexes need not be contiguous (`prunedIndexes`). Thread-safe.
    var prunedThrough: Int { stateLock.withLock { lockedPruned.last ?? -1 } }

    // NATIVE JUMPS --------------------------------------------------------------
    // The conversion has one pass. On a torrent whose file has a usable keyframe
    // index it can be moved to any segment (`MKVToHLSRemuxSession.jump`): to the
    // saved position of a film that is still downloading, to a far seek target,
    // back into what such a move skipped. What it skipped is a HOLE: listed with
    // its planned duration, not on disk, and still writable — a request for it is
    // held, never answered 404, and the disk budget neither counts nor evicts it.
    // A PRUNED segment keeps its meaning: gone for good. A hole becomes pruned
    // only when it can't be written any more: the session lost its ability to
    // jump, or — bounded storage — the jump was committed (playback ran at its
    // destination, the torrent data behind it is released). Where the pass goes
    // is decided at each pump step by `RemuxRunPlanner.step`: on the position the
    // player REPORTS (stable for a quarter of a second, one jump a second at
    // most) or on an explicit decision (`commitResume`, `requestJump`), never on
    // an HTTP request alone. The torrent is told where the pass reads
    // (`RemuxSteering`). Without a jump none of this does anything.

    /// The hidden switch (no UI): the user default `PTNativeJumpsDisabled` set
    /// to YES turns native jumps off — the conversion then only ever runs in
    /// file order, and resuming a film that is still downloading goes through
    /// VLC, as before 5.3.0. Absent: native jumps are on.
    static var nativeJumpsEnabled: Bool { !UserDefaults.standard.bool(forKey: nativeJumpsDisabledKey) }
    static let nativeJumpsDisabledKey = "PTNativeJumpsDisabled"
    /// Why a resume is VLC's when the switch is on (the `[Resume]` log).
    static let nativeJumpsOffReason = "native jumps are off (\(nativeJumpsDisabledKey))"

    /// Whether this remux may move its pass. Set before `start()` (main
    /// queue); default: `nativeJumpsEnabled`.
    var allowsNativeJumps: Bool = RemuxPlayback.nativeJumpsEnabled

    /// Whether a prepared resume (`prepareResume`) can be played natively.
    /// `.pending` until it is known: `.native` once the keyframe index is
    /// read, the plan made and the first two segments written (the torrent
    /// is then turned to the resume point); `.vlcOnly` as soon as something
    /// rules a jump out, and when the index is still not read
    /// `resumeReadinessTimeout` after the first tick. (An index that is read
    /// while segment 1 is slow to come — a slow head — stays `.pending`
    /// until it is written, however long: `session.jumpCapability` is then
    /// already `.available`.) `.pending` too when no resume was prepared.
    /// Thread-safe.
    var resumeReadiness: NativeResumeReadiness { stateLock.withLock { lockedResumeReadiness } }

    /// The file's keyframe index is read and nothing rules a jump out yet: the session can jump
    /// (`.available`), or its plan only waits for segment 0 (`.pending` with the index read: the
    /// head is slow to come). A prepared resume is then waited for, however long — the players'
    /// `ResumePolicy.resumeEngine(indexIsRead:)` and `expireResumePreparation`. Thread-safe.
    var isKeyframeIndexRead: Bool {
        guard let session = session else { return false }
        return Self.isKeyframeIndexRead(capability: session.jumpCapability, indexedKeyframes: session.indexedKeyframeCount)
    }

    static func isKeyframeIndexRead(capability: MKVToHLSRemuxSession.JumpCapability, indexedKeyframes: Int) -> Bool {
        switch capability {
        case .available: return true
        case .pending: return indexedKeyframes > 0
        case .unavailable: return false
        }
    }

    /// Called on the main queue each time `resumeReadiness` changes.
    var onResumeReadinessChanged: ((NativeResumeReadiness) -> Void)? {
        get { stateLock.withLock { lockedOnResumeReadiness } }
        set { stateLock.withLock { lockedOnResumeReadiness = newValue } }
    }

    /// How long (s) after its first tick a prepared resume may stay `.pending`
    /// without the keyframe index being read (it is not on disk, the header
    /// does not come): it is then `.vlcOnly`.
    static let resumeReadinessTimeout: TimeInterval = 8

    /// The title has a saved position (0…1 of its length) and its file is
    /// still downloading: prepare to resume there natively. As soon as the
    /// first two segments are written and the session can jump, the torrent is
    /// turned to that position's data — in both storage modes, nothing being
    /// released for it — while the user is asked; the conversion goes on from
    /// the head with what is on disk, and nothing is written at the position
    /// before `commitResume()`. Main queue, before `start()`. `decided`: a
    /// start that resumes without asking (« Resume » from a show's page) — the
    /// logs say so instead of « question up ».
    func prepareResume(atFraction fraction: Float, decided: Bool = false) {
        guard fraction.isFinite, fraction > 0, fraction < 1 else { return }
        stateLock.withLock {
            guard lockedResumePhase == .none else { return }
            lockedResumePhase = .prepared
            lockedResumeFraction = fraction
            lockedResumeDecided = decided
        }
    }

    /// Where a prepared resume plays from, on the player's timeline (s): the
    /// saved fraction of the playlists' length. nil until the resume is
    /// `.native`. Thread-safe.
    var resumeTargetSeconds: Double? { stateLock.withLock { lockedResumeSeconds } }

    /// « Resume at … »: the pass jumps to the prepared position at once (the
    /// next tick, started now). From now on the position wanted is the resume
    /// point, whatever an item still loading at 0 reports (the start lock:
    /// `updatePlaybackPositions`). Called before the readiness is known, it is
    /// taken when the resume turns out `.native`; ignored when it is
    /// `.vlcOnly`. Main queue.
    func commitResume() {
        let now = Self.uptime
        // Bounded storage: nothing below the pass's reader is released for this
        // jump until playback has run at its destination (`ProvisionalJump`) —
        // from now, not from the tick that makes it.
        let floor = session.flatMap { releaseFloor(for: $0) }
        let ignored: String? = stateLock.withLock {
            switch lockedResumePhase {
            case .steering:
                lockedResumePhase = .committed
                lockedReleaseFloor = floor
                if let seconds = lockedResumeSeconds {
                    pinStartLocked(at: seconds, now: now)
                    if lockedResumePumps {
                        lockedPumpWatch = PumpWatch(target: seconds, startedAt: now, jumpSegment: lockedResumePumpJump)
                    }
                }
                return nil
            case .pumping:
                // No jump: the position wanted is the resume point, which the
                // pump writes toward.
                lockedResumePhase = .jumped
                if let seconds = lockedResumeSeconds {
                    pinStartLocked(at: seconds, now: now, explicit: false)
                    lockedPumpWatch = PumpWatch(target: seconds, startedAt: now)
                }
                return nil
            case .prepared:
                lockedCommitRequested = true
                return nil
            case .none: return "no resume was prepared"
            case .vlcOnly: return "this file resumes through VLC"
            case .cancelled: return "the resume was cancelled"
            case .committed, .jumped: return "already resuming"
            }
        }
        if let reason = ignored {
            logResume("no jump: \(reason)")
            return
        }
        tickNow()
    }

    /// « Start from the beginning »: the prepared resume is dropped, the start
    /// lock lifted, and the torrent turned back to where the pass reads (the
    /// head). Main queue.
    func cancelResume() {
        let wasSteering: Bool = stateLock.withLock {
            guard lockedResumePhase != .none, lockedResumePhase != .jumped else { return false }
            let steering = lockedSteeringOffset != nil
            if lockedStartPin != nil, lockedWantedSeconds == lockedStartPin, lockedPlayedSeconds == nil {
                // What the lock put there: no player has reported anything.
                lockedWantedSeconds = nil
                lockedPositionsReportedAt = nil
            }
            lockedResumePhase = .cancelled
            lockedSteeringOffset = nil
            lockedStartPin = nil
            lockedResumePumps = false
            lockedResumePumpJump = nil
            lockedPumpWatch = nil
            lockedExplicitJump = nil
            lockedCommitRequested = false
            lockedReleaseFloor = nil
            return steering
        }
        guard wasSteering else { return }
        workQueue.async { [weak self] in
            guard let self = self, !self.isStopped, let session = self.lockedSessionValue else { return }
            let reader = session.consumedInputOffset
            self.torrent?.setReadPosition(reader)
            self.logResume("resume cancelled — readPosition back to \(reader)")
        }
    }

    /// The user chose another position while the resume's start seek was in
    /// flight (AVKit's navigation, which supersedes it): the start lock is
    /// lifted — the positions reported from now on are the player's, not the
    /// resume point — and a resume jump not taken yet is dropped (the
    /// reported position decides). Main queue.
    func releaseStartPin() {
        let released: Bool = stateLock.withLock {
            guard lockedStartPin != nil else { return false }
            lockedStartPin = nil
            if lockedExplicitJump?.reason == .resume { lockedExplicitJump = nil }
            return true
        }
        if released { logResume("start lock lifted: the user chose another position during the start seek") }
    }

    /// Asks the pass to go where the player needs data now, `seconds` on its
    /// timeline — a far target the conversion is not reaching in file order
    /// (`FarTargetWatch`), a resume decided without a question (`.resume`,
    /// which also sets the start lock). True: taken at the next tick, started
    /// now — the pass jumps to the first segment still to write for that
    /// position, or simply pumps when that is where it already is, or
    /// everything there exists. False: no jump can serve that position — jumps
    /// are off or impossible on this file, or its segment was pruned — and the
    /// caller does what it did before (VLC there). Main queue.
    @discardableResult
    func requestJump(toPlayerSeconds seconds: Double, reason: RemuxRunPlanner.Reason) -> Bool {
        guard seconds.isFinite, seconds >= 0, let session = session, canJump(session) else { return false }
        if session.playerTimelineDurations() != nil {
            let durations = Self.playerTimeline(session)
            let target = session.targetDuration
            let exact = Self.segmentIndex(coveringPlayerSeconds: seconds, durations: durations, targetDuration: target)
            let segment = Self.jumpableSegment(exact, session)
            guard !isPruned(segment) else { return false }
            // Past a partial index's last keyframe: the jump goes to its last
            // segment and the pass converts the rest in file order — refused
            // (VLC there) when that is too far.
            // The pass already at or past that segment: a « jump » would do
            // nothing — it pumps toward the target as it is, at the pace that
            // made the caller ask (VLC there).
            if session.isJumpPlanPartial, exact > segment,
               session.nextSegmentIndex >= segment || !pumpReach(session, targetSeconds: seconds, fromSegment: segment).isNear {
                return false
            }
            let pruned = prunedIndexes
            let limit = Self.lookaheadLimit(anchor: segment, durations: durations, targetDuration: target)
            let highWater = session.progress.segmentsWritten
            // A hole no jump can go to (none below the high-water mark should
            // be): refused. What lies at or past the mark and is no segment of
            // the plan — the film's last unit — is reached by pumping.
            if let need = RemuxRunPlanner.firstWritable(in: segment..<limit, highWater: highWater,
                                                        holes: session.missingSegments().subtracting(pruned), pruned: pruned),
               need < highWater, need != session.nextSegmentIndex, session.jumpTarget(forSegment: need) == nil {
                return false
            }
        }
        let now = Self.uptime
        let floor = reason == .resume ? releaseFloor(for: session) : nil
        stateLock.withLock {
            lockedExplicitJump = ExplicitJump(playerSeconds: seconds, reason: reason == .resume ? .resume : .requested)
            if reason == .resume {
                pinStartLocked(at: seconds, now: now)
                lockedReleaseFloor = floor
            }
        }
        tickNow()
        return true
    }

    /// Media to play from `seconds` (the player's timeline) is on disk: every
    /// segment from that position's through `cushion` seconds further exists —
    /// neither a hole nor pruned — or, once the film's end is written, every
    /// one from there to the end. What `StarvationPolicy.remuxDataReady` says
    /// from the frontier alone, which a hole below the frontier fools. An
    /// EVENT session (no duration) needs its own, longer cushion. Thread-safe.
    func hasMedia(fromPlayerSeconds seconds: Double, cushion: Double = StarvationPolicy.remuxCushionSeconds) -> Bool {
        guard seconds.isFinite, let session = session else { return false }
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        let written = session.progress.segmentsWritten
        let absent = absentIndexes(session)
        let span = session.totalDurationSeconds > 0 ? cushion : max(cushion, StarvationPolicy.eventPlaylistCushionSeconds)
        let end = max(0, seconds) + max(0, span)
        var index = Self.segmentIndex(coveringPlayerSeconds: max(0, seconds), durations: durations, targetDuration: target)
        var start = Self.segmentStart(index: index, durations: durations, targetDuration: target)
        // The position's own segment is always judged, even with no cushion at
        // its exact start (where `start == end`).
        repeat {
            // Past the last segment written: only the film's end has nothing after it.
            if index >= written { return session.isTailWritten }
            if index > 0, absent.contains(index) { return false }
            start += index < durations.count ? max(0, durations[index]) : max(0.5, target)
            index += 1
        } while start < end
        return true
    }

    /// Media to START playing at `seconds` — a position the conversion jumped
    /// to (a native resume, a far seek, a rewind into what a jump skipped) —
    /// is on disk: the segment of that position and the one after it — two
    /// segments, as for a start at 0:00 (`fireReadyIfDue`) — or, at the
    /// film's end, what is left of it. A player makes (or re-makes) its item
    /// there only then: AVPlayer gives up on a segment request held for
    /// about one target duration, and on tvOS never asks for that video
    /// segment again (`ResumePolicy.resumeAttach`, `jumpNeedsNewItem`).
    /// Thread-safe.
    func hasMediaToStart(fromPlayerSeconds seconds: Double) -> Bool {
        guard seconds.isFinite, let session = session else { return false }
        let position = max(0, seconds)
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        let index = Self.segmentIndex(coveringPlayerSeconds: position, durations: durations, targetDuration: target)
        let start = Self.segmentStart(index: index, durations: durations, targetDuration: target)
        let length = index < durations.count ? max(0, durations[index]) : max(0.5, target)
        // Through the first instant of the next segment.
        return hasMedia(fromPlayerSeconds: position, cushion: max(0, start + length - position) + 0.001)
    }

    // MARK: Wait progress (« Resuming at 22:35 — 45% · 9.6 MB/s »)

    /// How far the media of the wait under way is (a jump somebody waits on, a resume on its way
    /// to its jump), refreshed on the 1 s timer tick: the player's « Resuming at … » shows it.
    /// nil when nothing waits. Read-only, thread-safe, nothing computed on the caller's queue.
    var waitProgress: JumpWaitProgress? { waitProgressBox.value }
    private let waitProgressBox = RemuxWaitProgressBox()

    /// The end of the bytes the player needs at a jump's target: the Cluster
    /// that holds the keyframe two segments on is read whole before the
    /// segment before it is cut — its end is not in the index: a quarter of
    /// the segment before it stands for it (measured on the loopback rig:
    /// the media came 0.8 MB past that keyframe's offset). nil when the
    /// keyframe is not known. `isFilmEnd`: the target is in the plan's last
    /// two segments — there is no keyframe two segments on, the player needs
    /// what is left of the file (`hasMediaToStart` asks `isTailWritten`): the
    /// file's end.
    static func waitProgressEnd(keyframeAfterNext: Int64?, keyframeOfNext: Int64?, fileSize: Int64,
                                isFilmEnd: Bool = false) -> Int64? {
        guard let end = keyframeAfterNext, end > 0 else { return isFilmEnd && fileSize > 0 ? fileSize : nil }
        let quarter = keyframeOfNext.map { max(0, end - $0) / 4 } ?? 0
        return fileSize > 0 ? min(fileSize, end + quarter) : end + quarter
    }

    /// `waitProgressEnd` for a jump to `segment` of this session: where the bytes the player
    /// waits for there end. One rule for the share on screen (`refreshWaitProgress`) and for
    /// the requests to the engine (`updateWaitNudge`): the screen never counts bytes the
    /// requests leave out. Where a jump two segments on would read (its lead-in, or its
    /// keyframe's Cluster) is not the end: that keyframe's Cluster is read whole before the
    /// second segment is cut, and a pass blocked in it waits like any other.
    static func jumpNeedEnd(_ session: MKVToHLSRemuxSession, segment: Int, fileSize: Int64) -> Int64? {
        waitProgressEnd(keyframeAfterNext: session.jumpTarget(forSegment: segment + 2)?.keyframeOffset,
                        keyframeOfNext: session.jumpTarget(forSegment: segment + 1)?.keyframeOffset,
                        fileSize: fileSize,
                        isFilmEnd: !session.isJumpPlanPartial && (session.lastJumpableSegment.map { segment + 2 > $0 } ?? false))
    }

    /// Pump queue, timer ticks: `waitProgress` afresh, and the `[Resume] jump wait +N s` lines
    /// (+2, +5, +10 s, then every 10 s of a jump's wait). The bytes the player needs at the
    /// target are counted piece by piece (`JumpWaitProgressRule`) from the jump's read offset to
    /// the keyframe two segments on.
    private func refreshWaitProgress(_ session: MKVToHLSRemuxSession) {
        let box = waitProgressBox
        let now = Self.uptime
        let (wait, phase, steeringOffset, resumeSeconds, committed) = stateLock.withLock {
            (lockedJumpWait, lockedResumePhase, lockedSteeringOffset, lockedResumeSeconds,
             lockedCommitRequested || lockedResumeDecided)
        }
        // What is waited on: a jump's segment and read offset; a resume's before its jump.
        var segment: Int?
        var readOffset: Int64?
        var target: Double?
        var since: TimeInterval?
        var labelSince: TimeInterval?
        if let wait = wait {
            (segment, readOffset, target, since) = (wait.segment, wait.readOffset, wait.playerSeconds, wait.startedAt)
            // A resume's jump: « Resuming at … » was up since its preparation, its share stays.
            labelSince = JumpWaitProgressRule.labelClockStart(jumpStartedAt: wait.startedAt, isResumeJump: wait.reason == .resume,
                                                              resumeStartedAt: steeringSince ?? firstTickAt)
        } else if phase == .committed || phase == .steering || (phase == .prepared && committed) {
            (segment, readOffset, target) = (steeringSegment, steeringOffset, resumeSeconds)
            since = steeringSince ?? firstTickAt
        } else {
            box.value = nil
            box.tracker.reset()
            return
        }
        if box.pieceLength <= 0, let statistics = streamer?.storageStatistics,
           let piece = statistics["pieceLength"]?.int64Value, piece > 0 {
            box.pieceLength = piece
            box.pieceBoundary = max(0, statistics["tailPinStart"]?.int64Value ?? 0)
        }
        let status = streamer?.torrentStatus
        var progress = JumpWaitProgress(targetSeconds: target, segment: segment, waitedSeconds: max(0, now - (since ?? now)),
                                        isJump: wait != nil, bytesPerSecond: Int(status?.downloadSpeed ?? 0),
                                        peers: Int(status?.peers ?? 0),
                                        window: status.map { Double($0.bufferingProgress) },
                                        labelSeconds: labelSince.map { max(0, now - $0) })
        if let target = target { progress.isMediaReady = hasMediaToStart(fromPlayerSeconds: target) }
        if let torrent = torrent {
            if wait != nil {
                let reader = session.consumedInputOffset
                let missing = torrent.firstMissingOffset(reader)
                progress.reader = reader
                progress.firstMissing = missing
                progress.firstMissingPiece = missing < torrent.fileSize()
                    ? JumpWaitProgressRule.filePiece(of: missing, pieceLength: box.pieceLength, pieceBoundary: box.pieceBoundary)
                    : nil
            }
            if let segment = segment, let start = readOffset,
               let end = Self.jumpNeedEnd(session, segment: segment, fileSize: torrent.fileSize()), end > start {
                progress.neededBytes = end - start
                progress.onDiskBytes = JumpWaitProgressRule.bytesOnDisk(from: start, to: end, pieceLength: box.pieceLength,
                                                                        pieceBoundary: box.pieceBoundary,
                                                                        firstMissing: torrent.firstMissingOffset)
            }
        }
        let fraction = JumpWaitProgressRule.fraction(onDisk: progress.onDiskBytes, needed: progress.neededBytes,
                                                     isMediaReady: progress.isMediaReady)
        progress.shownFraction = box.tracker.shown(fraction, for: .init(segment: segment, startOffset: readOffset))
        box.value = progress
        guard let wait = wait else { return }
        if box.loggedWaitStart != wait.startedAt {
            box.loggedWaitStart = wait.startedAt
            box.lastLoggedStep = nil
        }
        if let step = JumpWaitProgressRule.logStep(waited: progress.waitedSeconds, lastLogged: box.lastLoggedStep) {
            box.lastLoggedStep = step
            print(JumpWaitProgressRule.logLine(step: step, progress))
        }
    }

    /// What the player is told about a jump somebody waits on.
    enum JumpState: Equatable {
        /// The pass was moved to serve `playerSeconds`; its media is not
        /// playing yet (the torrent turns there, the first segments are
        /// written, AVPlayer loads them).
        case waiting(playerSeconds: Double)
        /// The wait is over: playback runs at `playerSeconds` — the jump's
        /// destination, or media that exists where the player went instead.
        case landed(playerSeconds: Double)
        /// The jump could not be followed through (`onJumpFailed` has the
        /// position).
        case failed(String)
    }

    /// A jump somebody waits on is under way (from `.waiting` to `.landed` or
    /// `.failed`): the player shows « Resuming at … » instead of a bare
    /// spinner, and does not take the wait for a stall. Thread-safe.
    var isJumpWaiting: Bool { stateLock.withLock { lockedJumpWait != nil } }

    /// Called on the main queue at each change of that state.
    var onJumpStateChanged: ((JumpState) -> Void)? {
        get { stateLock.withLock { lockedOnJumpState } }
        set { stateLock.withLock { lockedOnJumpState = newValue } }
    }

    /// Called on the main queue when a jump can't be followed through: the
    /// index does not say true there, or nothing comes although the data is on
    /// disk. `playerSeconds`: the position the jump was for — the caller plays
    /// it another way (VLC there). The remux has stopped producing: `onHalted`
    /// follows (before `onReady`, `onFailure` alone is called).
    var onJumpFailed: ((_ reason: String, _ playerSeconds: Double) -> Void)? {
        get { stateLock.withLock { lockedOnJumpFailed } }
        set { stateLock.withLock { lockedOnJumpFailed = newValue } }
    }

    /// The holes: segments below the high-water mark that a jump skipped and
    /// that may still be written (never 0 nor 1). A request for one is held
    /// until a pass writes it. Thread-safe copy.
    var holeIndexes: IndexSet { session.map { currentHoles($0) } ?? IndexSet() }

    /// The earliest position a native rewind from `playerSeconds` reaches
    /// (`earliestNativeRewindSeconds`) is the edge of something that was NEVER
    /// written — the span a jump skipped (a hole, or one given up) — rather
    /// than of segments the disk budget deleted: bounded storage then says
    /// « not downloaded » instead of « no longer on disk ». Thread-safe.
    func rewindFloorIsNeverWritten(fromPlayerSeconds playerSeconds: Double) -> Bool {
        guard playerSeconds.isFinite, let session = session else { return false }
        let durations = Self.playerTimeline(session)
        let segment = Self.segmentIndex(coveringPlayerSeconds: max(0, playerSeconds), durations: durations,
                                        targetDuration: session.targetDuration)
        let missing = session.missingSegments()
        let (pruned, neverWritten) = stateLock.withLock { (lockedPruned, lockedNeverWritten) }
        guard let first = BoundedStorage.earliestContiguousKeptSegment(playheadSegment: segment,
                                                                       written: session.progress.segmentsWritten,
                                                                       pruned: pruned.union(missing)),
              first > 0 else { return false }
        return neverWritten.contains(first - 1) || missing.contains(first - 1)
    }

    /// Stands in for the streamer (tests: a fake torrent over a holed file).
    /// Set before the first tick; counts as a streamer having been handed in.
    var torrentOverride: RemuxTorrentView? {
        didSet { if torrentOverride != nil { stateLock.withLock { lockedHadStreamer = true } } }
    }

    /// The torrent, as the remux sees it; nil for a local file (or once the
    /// streamer is gone).
    private var torrent: RemuxTorrentView? { torrentOverride ?? streamer.map { RemuxTorrentView.live($0) } }

    // BOUNDED STORAGE ---------------------------------------------------------
    // The torrent runs in PopcornTorrent's bounded mode (`PTStorageModeBounded`:
    // the film doesn't fit, only a window of it is on disk). Then, and only
    // then: the input is final once every byte of it is on disk
    // (`isFileComplete`, not `totalProgress`), the pump reports the remux's
    // read position to the torrent (`readPosition`), the stream's
    // `BoundedStorageSession` releases what the remux has read
    // (`consumedBefore`), and the disk budget comes from its split
    // (`StorageBudget`: 512 MiB reserve, the torrent's budget, the HLS copy)
    // instead of the 2 GiB reserve and the torrent's remaining bytes. Full mode
    // is untouched.

    /// True once the stream runs in bounded mode (latched: a stream never
    /// leaves it). Thread-safe.
    var isStorageBounded: Bool {
        if stateLock.withLock({ lockedBounded }) { return true }
        guard torrent?.isBounded() == true else { return false }
        stateLock.withLock { lockedBounded = true }
        return true
    }

    /// What the stream's bounded-storage session reads (`BoundedStorageSession`),
    /// in one consistent snapshot. nil before the session exists. Thread-safe.
    struct BoundedSnapshot {
        /// `MKVToHLSRemuxSession.consumedInputOffset`: the demuxer never reads
        /// below it again — or, while a jump is provisional (`ProvisionalJump`),
        /// the lower offset the pass would read from again if the jump were
        /// undone: nothing more is released until it is committed.
        var readerOffset: Int64
        /// Source offset of each written segment (its first cluster).
        var segmentSourceOffsets: [Int64]
        /// Segment spans on the player timeline (`playerTimeline`).
        var playerDurations: [Double]
        /// Segment spans as cut (media time from segment 0's start).
        var mediaDurations: [Double]
        var targetDuration: Double
        /// Segment 0's earliest presentation time (s): media time of the
        /// player timeline's 0.
        var timelineStartSeconds: Double
        var written: Int
        /// Every index below `written` that is not on disk: pruned, or a hole
        /// a jump skipped.
        var pruned: IndexSet
        /// The part of `pruned` that was never written: holes a jump skipped,
        /// current or given up (`lockedNeverWritten`) — never downloaded,
        /// unlike segments the disk budget deleted.
        var neverWritten: IndexSet
        var played: Double?
        var wanted: Double?
        /// Deletable segments on disk (written, not pruned, index ≥ 1).
        var deletableKeptBytes: Int64
        var outputBytesPerSecond: Double?
        var allowedKeptBytes: Int64
        var finished: Bool
        var isStopped: Bool
    }

    func boundedSnapshot() -> BoundedSnapshot? {
        guard let session = session else { return nil }
        let mediaDurations = session.segmentDurations()
        let bytes = session.segmentBytes()
        let offsets = session.segmentSourceOffsets()
        let progress = session.progress
        let holes = session.missingSegments()
        let reader = session.consumedInputOffset
        let (played, wanted, pruned, neverWritten, allowed, rate, stopped, floor) = stateLock.withLock {
            (lockedPlayedSeconds, lockedWantedSeconds, lockedPruned.union(holes), lockedNeverWritten.union(holes),
             lockedAllowedKeptBytes, lockedBudgetRate,
             lockedStopped, [lockedProvisional?.floorOffset, lockedReleaseFloor].compactMap { $0 }.min())
        }
        let count = min(mediaDurations.count, bytes.count)
        var kept: Int64 = 0
        if count > 1 { for index in 1..<count where !pruned.contains(index) { kept += bytes[index] } }
        return BoundedSnapshot(readerOffset: floor.map { min($0, reader) } ?? reader,
                               segmentSourceOffsets: offsets,
                               playerDurations: Self.playerTimeline(session),
                               mediaDurations: mediaDurations,
                               targetDuration: session.targetDuration,
                               timelineStartSeconds: Double(session.timelineStart90k) / 90_000,
                               written: progress.segmentsWritten,
                               pruned: pruned,
                               neverWritten: neverWritten,
                               played: played,
                               wanted: wanted,
                               deletableKeptBytes: kept,
                               outputBytesPerSecond: rate ?? Self.outputBytesPerSecond(segmentBytes: bytes, durations: mediaDurations,
                                                                                       excluding: holes),
                               allowedKeptBytes: allowed,
                               finished: progress.finished,
                               isStopped: stopped)
    }

    /// The earliest position (player timeline, s) a NATIVE rewind from
    /// `playerSeconds` reaches without a hole: the start of the first segment
    /// of the run of kept segments (written, not pruned) that holds
    /// `playerSeconds`. nil when that position's own segment is not
    /// available (not written yet, a hole a jump skipped, or pruned). Any
    /// mode; thread-safe.
    func earliestNativeRewindSeconds(fromPlayerSeconds playerSeconds: Double) -> Double? {
        guard playerSeconds.isFinite, let session = session else { return nil }
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        let segment = Self.segmentIndex(coveringPlayerSeconds: max(0, playerSeconds), durations: durations,
                                        targetDuration: target)
        guard let first = BoundedStorage.earliestContiguousKeptSegment(playheadSegment: segment,
                                                                       written: session.progress.segmentsWritten,
                                                                       pruned: absentIndexes(session)) else { return nil }
        return Self.segmentStart(index: first, durations: durations, targetDuration: target)
    }

    private let server = GCDWebServer()
    /// Serial pump queue; each tick drains its own autorelease pool (the
    /// session also drains one per cluster).
    private let workQueue = DispatchQueue(label: "remux.pump", qos: .userInitiated, autoreleaseFrequency: .workItem)
    /// Resolves held (long-poll) requests: one timer, no thread per request.
    private let holdQueue = DispatchQueue(label: "remux.longpoll", qos: .userInitiated)
    /// Disk-budget evaluations a report asks for (the pump evaluates on its
    /// own queue), each followed by an eviction pass.
    private let budgetQueue = DispatchQueue(label: "remux.budget", qos: .utility)
    private let inputFile: URL
    private let outputDir: URL
    /// Release name carried the Atmos tag: passed to the session as a
    /// fallback hint for the FIRST E-AC-3 track when the JOC extension can't
    /// be read from the bitstream itself.
    private let isAtmos: Bool

    // Guarded by `stateLock` (touched from main, the pump queue and the
    // HTTP threads).
    private let stateLock = NSLock()
    private var lockedSession: MKVToHLSRemuxSession?
    private var lockedSubtitles: [Subtitle] = []
    private var lockedSubtitlesPending = false
    /// `subtitleReleaseNames`, and the moviehash rows of the title
    /// (`applyMovieHashMatches`): which row of each language is fetched.
    private var lockedReleaseNames: [String] = []
    private var lockedHashMatches: [Subtitle] = []
    private var lockedStopped = false
    private var lockedFinished = false
    /// Segment indexes deleted for good (never 0).
    private var lockedPruned = IndexSet()
    /// Positions of the owner's latest report (`updatePlaybackPositions`),
    /// and when it was received (uptime; nil: no report, or one that knew
    /// neither position).
    private var lockedPlayedSeconds: Double?
    private var lockedWantedSeconds: Double?
    private var lockedPositionsReportedAt: TimeInterval?
    /// Media segments requested in the last `requestAnchorLifetime` (pruned
    /// ones excepted): index → uptime of the latest request (stale entries are
    /// dropped whenever the anchor is computed). They anchor the lookahead,
    /// and tell `prunedRequestDecision` where AVPlayer plays when the owner's
    /// latest report predates a seek.
    private var lockedRecentRequests: [Int: TimeInterval] = [:]
    /// The sticky budget anchor (segment index; nil until the pump first
    /// wrote toward an anchor): raised by the pump (`raiseStickyAnchor`),
    /// set to the lookahead anchor by an eviction pass once it no longer
    /// reaches the positions (`stickyBudgetAnchor`).
    private var lockedStickyAnchor: Int?
    private var lockedFailureReason: String?
    /// A streamer was handed in at some point: once it is gone, the input is
    /// no longer treated as a complete local file.
    private var lockedHadStreamer = false
    private var lockedLoggedMaster = false
    /// Keys of the external renditions listed by the master playlists served
    /// so far: their `sub_{key}` resources are never answered 404.
    private var lockedAdvertisedExternalKeys = Set<String>()
    /// BANDWIDTH of the first master playlist served: later ones repeat it
    /// (the estimate follows the size of a growing file).
    private var lockedMasterBandwidth: Int?
    /// The I-frame stream of the first master playlist served (nil inside:
    /// none announced — EVENT session, `PTTrickPlayDisabled`): later masters
    /// repeat it.
    private var lockedMasterIFrames: HLSPlaylists.IFrameStream??
    /// The video track's timescale (video_init.mp4), read once.
    private var lockedVideoTimescale: UInt32?
    /// I-frame segments served so far.
    private var lockedIFramesServed = 0
    /// The last reported `wanted` position lay past the remuxed range
    /// (logged once per such episode).
    private var lockedWantedPastRemux = false
    private var lockedOnHalted: ((String) -> Void)?
    private var lockedOnRetimed: ((String) -> Void)?
    private var lockedOnUnavailable: ((Double) -> Void)?
    /// Uptime of the last `onUnavailableSegmentRequested` (coalescing).
    private var lockedLastUnavailable: TimeInterval?
    private var lockedOnHoleRequested: ((Double, Double) -> Void)?
    /// The last `onHoleRequested`: its segment and uptime (coalescing).
    private var lockedLastHoleRequest: (index: Int, at: TimeInterval)?
    /// Disk budget of the latest evaluation (`allowedKeptBytes`; 0 until one
    /// succeeded), the output rate it measured (nil: none yet), when it ran
    /// (uptime; nil: never, with a known output rate) and the session's
    /// `bytesWritten` at that moment.
    private var lockedAllowedKeptBytes: Int64 = 0
    private var lockedBudgetRate: Double?
    private var lockedBudgetEvaluatedAt: TimeInterval?
    private var lockedBudgetEvaluatedBytes: Int64 = 0
    private var lockedBudgetInFlight = false
    private var lockedLoggedAllowance: Int64?
    /// `isStorageBounded`, latched.
    private var lockedBounded = false

    // Native jumps (guarded by `stateLock` too).

    /// A prepared resume, from `prepareResume` to the jump.
    private enum ResumePhase {
        case none
        /// Prepared; whether it can be native is not known yet.
        case prepared
        /// Native: the torrent is turned to the resume point (the question is up).
        case steering
        /// Native without a jump (the question is up): no keyframe index to
        /// jump by, and the pass reaches the resume point soon in file order
        /// (`RemuxRunPlanner.resumeRoute`). The answer pins the start there.
        case pumping
        /// « Resume at … »: the jump is due at the next tick.
        case committed
        /// The pass was sent there (`lockedJumpWait` has the rest).
        case jumped
        /// « Start from the beginning ».
        case cancelled
        /// This file resumes through VLC.
        case vlcOnly
    }
    private var lockedResumePhase: ResumePhase = .none
    private var lockedResumeFraction: Float = 0
    /// `prepareResume(atFraction:decided:)`'s `decided` (logs only).
    private var lockedResumeDecided = false
    private var lockedResumeReadiness: NativeResumeReadiness = .pending
    /// `resumeTargetSeconds`.
    private var lockedResumeSeconds: Double?
    /// `commitResume()` came before the readiness was known.
    private var lockedCommitRequested = false
    /// Where the torrent is turned to while a prepared resume waits for its
    /// answer or its jump (`RemuxSteering`); nil otherwise.
    private var lockedSteeringOffset: Int64?
    /// The start lock: the resume point (player timeline, s) the stored
    /// `wanted` is held at until the player reports it or playback has run
    /// (`updatePlaybackPositions`).
    private var lockedStartPin: Double?
    /// The prepared resume is reached, all or in part, by pumping in file
    /// order: no jump at all (`.pumping`), or past a partial keyframe
    /// index's last keyframe, from the jump to its last segment on.
    private var lockedResumePumps = false
    /// With `lockedResumePumps`: the segment the resume's jump goes to first
    /// (a partial index's last real segment); nil when nothing is jumped.
    private var lockedResumePumpJump: Int?
    /// A pumped resume the user accepted, watched until its media is on disk
    /// (`checkPumpedResume`).
    private struct PumpWatch {
        var target: Double
        /// When the measure starts: the answer, or, after a jump, the tick the
        /// pass got to the jump's destination.
        var startedAt: TimeInterval
        /// The jump the pass makes first (its destination segment), nil once
        /// it is made or without one: until then nothing is measured — the
        /// jump itself is no progress toward the target.
        var jumpSegment: Int?
        /// Film (s) from the conversion's frontier to the target at the first look.
        var remainingAtStart: Double?
    }
    private var lockedPumpWatch: PumpWatch?
    /// An explicit decision the next tick takes (`commitResume`, `requestJump`).
    private struct ExplicitJump {
        var playerSeconds: Double
        var reason: RemuxRunPlanner.Reason
        /// Timer ticks at which the session refused the jump.
        var refusals = 0
    }
    private var lockedExplicitJump: ExplicitJump?
    /// A jump somebody waits on (`isJumpWaiting`).
    private struct JumpWait {
        var segment: Int
        var playerSeconds: Double
        var reason: RemuxRunPlanner.Reason
        /// Uptime of the jump, and where the pass started reading.
        var startedAt: TimeInterval
        var readOffset: Int64
        /// The last position PLAYED when the jump was made. A player keeps
        /// reporting it until playback runs again: it is no landing
        /// (`noteReportForJumps`).
        var playedAtJump: Double?
        var firstSegmentWritten = false
        /// A Cluster was seen where the pass started reading.
        var probed = false
        /// Timer ticks in a row that produced nothing although the data the
        /// pass reads next is on disk.
        var stalledTicks = 0
    }
    private var lockedJumpWait: JumpWait?
    /// The requests that make a late jump's wait known to the torrent engine
    /// (`RemuxWaitNudge`), made at the first one; closed by `stop()`.
    private var lockedNudgeWaiter: RemuxEngineWaiter?
    private var lockedNudgeClosed = false
    /// While requests are in flight: the blocking offset they start at (the torrent is
    /// told to read there, not at the reader just before it — `reportReadPosition`).
    private var lockedNudgeOffset: Int64?
    private var lockedEngineServerURL: URL?
    /// Pump queue: the reader of the jump being waited for, since when it has
    /// not moved, and whether that wait was found late (it stays so).
    private struct NudgeTrack {
        var waitStartedAt: TimeInterval
        var reader: Int64
        var since: TimeInterval
        var late = false
    }
    private var nudgeTrack: NudgeTrack?
    private var loggedNoEngineURL = false
    /// Bounded storage: a jump is PROVISIONAL until playback has run at its
    /// destination. Meanwhile nothing more is released (`boundedSnapshot`
    /// reports `floorOffset` as the reader), what it skipped stays writable,
    /// and going back before the old frontier undoes it (`resolveProvisionalJump`).
    private struct ProvisionalJump {
        /// The lowest offset a pass sent back to `oldFrontier` reads from.
        var floorOffset: Int64
        /// The pass's reader when it left.
        var readerBefore: Int64
        /// The segment the pass was about to write.
        var oldFrontier: Int
        /// The segment the latest jump went to.
        var target: Int
    }
    private var lockedProvisional: ProvisionalJump?
    /// Bounded storage: the same floor from `commitResume()` to the tick that
    /// makes the jump (which may come a moment later).
    private var lockedReleaseFloor: Int64?
    /// Pruned indexes that were never written: holes given up
    /// (`rewindFloorIsNeverWritten`).
    private var lockedNeverWritten = IndexSet()
    /// A tick is scheduled ahead of the timer's (`scheduleTick`).
    private var lockedSoonTickScheduled = false
    private var lockedOnResumeReadiness: ((NativeResumeReadiness) -> Void)?
    private var lockedOnJumpState: ((JumpState) -> Void)?
    private var lockedOnJumpFailed: ((String, Double) -> Void)?
    /// What the eviction never deletes behind each position (s):
    /// `minimumKeepBehindSeconds`, lowered in bounded mode when the split
    /// gives a shorter HLS rewind (`StorageBudget.protectBehindSeconds`).
    private var lockedProtectBehind: Double = RemuxPlayback.minimumKeepBehindSeconds
    /// Uptime of the last eviction log, and the segments evicted since it
    /// (the log is coalesced).
    private var lockedEvictionLoggedAt: TimeInterval?
    private var lockedEvictedSinceLog = 0
    private var pumpTimer: DispatchSourceTimer?
    /// Serializes eviction passes (pump, reports, budget queue): each
    /// computes its victims and adds them to `lockedPruned` as one step.
    /// Taken before `stateLock`, never while holding it.
    private let pruneLock = NSLock()
    /// Serializes serving a media file with deleting one (evictions,
    /// `stop()`'s cleanup): see `answer`. Taken before `stateLock` /
    /// `holdLock` / the session's lock, never while holding them.
    private let fileLock = NSLock()

    // Held requests, guarded by `holdLock` (never taken with `stateLock` held).
    private let holdLock = NSLock()
    private var heldRequests: [HeldRequest] = []
    private var holdTimer: DispatchSourceTimer?
    private var holdClosed = false

    // Pump-queue-only state.
    private var prepared = false
    private var readyFired = false
    private var failed = false
    private var waitingTicks = 0
    private var stalledCompleteTicks = 0
    private var readyHoldTicks = 0
    /// When `onReady` stops waiting for the preferred OpenSubtitles file
    /// (`fireReadyIfDue`; nil until it waits for one).
    private var readyFetchDeadline: DispatchTime?
    /// OpenSubtitles keys fetched ahead of the master playlist, once each
    /// (`prefetchPreferredExternalSubtitle`).
    private var prefetchedExternalKeys = Set<String>()
    private var idleTicks = 0
    /// Native jumps: the gate of the jumps the player's position asks for;
    /// uptime of the first tick (the `[Resume]` log's clock and the readiness
    /// timeout) and of the moment the torrent was turned to a prepared resume;
    /// what was logged once.
    private var jumpGate = RemuxRunPlanner.JumpGate()
    /// The same gate for the undoing of a provisional jump (bounded storage).
    private var revertGate = RemuxRunPlanner.JumpGate()
    private var firstTickAt: TimeInterval?
    private var steeringSince: TimeInterval?
    private var steeringSegment: Int?
    private var loggedProbe: MatroskaDemuxer.ClusterProbe?
    private var loggedCapability = false
    private var loggedNotNative: String?
    private var loggedPumpThrough = false
    private var loggedRefusedJump: Int?
    private var loggedInputCompleteForRun = false

    /// How far (s) the remux may run past its anchor (see `lookaheadAnchor`).
    /// AVPlayer always finds that much ready beyond what it asked for (the
    /// pump produces ≥ 36 s of media per tick when the input is there), while
    /// a complete file or a fast swarm no longer gets remuxed to the end.
    static let lookaheadSeconds: Double = 180
    /// A media request keeps anchoring the lookahead this long (s) after it
    /// was received: AVPlayer re-requests a segment it still waits for every
    /// few seconds (its -12889 retries, the third-request eviction), so a far
    /// seek that is still pending stays fresh while an abandoned one ages out.
    /// What the pump already wrote for such a request stays protected by the
    /// disk budget after it aged out (a pause: AVPlayer, its buffer full,
    /// asks for nothing), as long as it lies near the positions
    /// (`stickyBudgetAnchor`).
    static let requestAnchorLifetime: TimeInterval = 30

    /// Behind each position (`played`, `wanted`, the starts of the lookahead
    /// anchor and of the sticky budget anchor) the disk budget never deletes
    /// the segments of this many seconds, whatever the free space: a rewind
    /// of up to this much always lands on cached files, and plays on
    /// natively — what the remux wrote ahead of the playhead before the
    /// rewind stays (`stickyBudgetAnchor`).
    static let minimumKeepBehindSeconds: Double = 180
    /// Free space the disk budget never uses (2 GiB): the system, the
    /// torrent's own bookkeeping and the bitrate of the future content.
    static let rewindReserveBytes: Int64 = 2 << 30
    /// The disk budget is re-evaluated every this many seconds (at most)…
    static let budgetRefreshInterval: TimeInterval = 10
    /// …once the remux wrote this many bytes since its last evaluation
    /// (256 MiB), so a fast pump-ahead can't outrun it, and after every
    /// failed segment write.
    static let budgetRefreshBytes: Int64 = 256 << 20
    /// Period of the held-request resolver (s).
    static let holdResolveInterval: TimeInterval = 0.25
    /// Held requests for one name beyond which the oldest is answered 503.
    static let maxHeldRequestsPerName = 2
    /// `onUnavailableSegmentRequested` fires at most once per this many seconds.
    static let unavailableCoalesceInterval: TimeInterval = 2

    init(localFile: URL, streamer: PTTorrentStreamer?, isAtmos: Bool = false) {
        self.inputFile = localFile
        self.streamer = streamer
        self.lockedHadStreamer = streamer != nil
        self.isAtmos = isAtmos
        // The "remux-" prefix is what purgeOrphanTorrentDownloads() sweeps, in
        // the app's streams folder (the Mac's is not the shared $TMPDIR).
        self.outputDir = (Self.outputParentOverride ?? StreamStorageLocation.current)
            .appendingPathComponent("remux-\(UUID().uuidString.prefix(8))")
        self.boundedSession = BoundedStorageSession.session(for: streamer)
        var schedule = Self.subtitleSyncScheduleOverride ?? .standard
        #if DEBUG
        if Self.subtitleSyncScheduleOverride == nil, let quick = Self.debugSubtitleSyncSchedule {
            schedule = quick
            print("[SubSync] DEBUG: the 30 s test clip schedule (-PTDebugSubtitleSyncQuick)")
        }
        #endif
        self.subtitleSync = SubtitleAutoSyncPreference.isEnabled() ? SubtitleAutoSync(schedule: schedule) : nil
        subtitleSync?.onApply = { [weak self] key, generation, cues in
            self?.applySubtitleSync(key: key, generation: generation, cues: cues)
        }
        if subtitleSync == nil { print("[SubSync] off (Settings)") }
        #if DEBUG
        if let injected = Self.debugExternalSubtitle {
            print("[SubSync] DEBUG: \(injected.link) served as the OpenSubtitles file in \(injected.ISO639)")
            Self.readsLocalSubtitleFiles = true
            lockedSubtitles = [injected]
        }
        #endif
    }

    /// The stream's bounded-storage session (set up where the stream
    /// started: `BoundedStorageSession.prepare`); nil for a local file or a
    /// stream started without it.
    private let boundedSession: BoundedStorageSession?

    /// Where the output directories go instead of the temporary directory
    /// (DEBUG end-to-end runs keep the HLS copy on the torrent's volume).
    /// Set before creating the object.
    static var outputParentOverride: URL?

    /// The output directory is left on disk by `stop()` (DEBUG end-to-end
    /// runs compare the segments two builds wrote). Default: deleted.
    static var keepsOutputAfterStop = false

    deinit {
        stop()
    }

    // MARK: - Lifecycle

    func start() {
        boundedSession?.attachRemux(self)
        installHandlers()
        var options: [String: Any] = [GCDWebServerOption_Port: 50710,
                                      GCDWebServerOption_BindToLocalhost: true]
        #if !os(macOS)
        // iOS/tvOS-only option (ties into UIApplication background suspension).
        options[GCDWebServerOption_AutomaticallySuspendInBackground] = false
        #endif
        do {
            try server.start(options: options)
        } catch {
            // Port still held by a previous player (or anything else): any
            // free port will do — the playlist URL carries it.
            options[GCDWebServerOption_Port] = 0
            do {
                try server.start(options: options)
            } catch {
                workQueue.async { self.fail("Serveur HLS local indisponible") }
                return
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        // First tick immediately: an unsupported file is reported at once.
        timer.schedule(deadline: .now(), repeating: 1.0, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.tick() }
        stateLock.withLock { pumpTimer = timer }
        timer.resume()
    }

    /// Idempotent; callable from any thread. Every held request — media
    /// segment or `sub_{key}.vtt` — is answered (410) exactly once; later
    /// requests get 410 too.
    func stop() {
        let (alreadyStopped, timer) = stateLock.withLock { () -> (Bool, DispatchSourceTimer?) in
            if lockedStopped { return (true, nil) }
            lockedStopped = true
            let current = pumpTimer
            pumpTimer = nil
            return (false, current)
        }
        guard !alreadyStopped else { return }
        timer?.cancel()
        closeWaitNudge()
        boundedSession?.detachRemux(self)
        let held: [HeldRequest] = holdLock.withLock {
            holdClosed = true
            let all = heldRequests
            heldRequests.removeAll()
            holdTimer?.cancel()
            holdTimer = nil
            return all
        }
        for request in held { request.completion(GCDWebServerResponse(statusCode: 410)) }
        // The held `sub_{key}.vtt` requests too (their handler answers 410
        // once stopped); none is held, and no download starts, from now on.
        // The prefetch keeps waiting for its attempt, whose end does nothing
        // more after stop().
        let heldSubtitleRequests: [ExternalVTTWaiter] = vttLock.withLock {
            vttClosed = true
            let requests = vttWaiters.values.flatMap { $0.filter(\.isRequest) }
            vttWaiters = vttWaiters.mapValues { $0.filter { !$0.isRequest } }
            return requests
        }
        heldSubtitleRequests.forEach { $0.completion(nil) }
        if server.isRunning { server.stop() }
        // Delete the output after any in-flight tick (same serial queue),
        // and release the session (closes the input file) there too. Under
        // `fileLock`: a file being handed to GCDWebServer is opened first.
        let directory = outputDir
        let fileLock = self.fileLock
        let keepsOutput = Self.keepsOutputAfterStop
        workQueue.async { [weak self] in
            if let self = self { self.stateLock.withLock { self.lockedSession = nil } }
            guard !keepsOutput else { return }
            fileLock.withLock { _ = try? FileManager.default.removeItem(at: directory) }
        }
    }

    private var isStopped: Bool { stateLock.withLock { lockedStopped } }

    /// `stop()` ran (bounded storage stops reading this remux). Thread-safe.
    var isStoppedForBounded: Bool { isStopped }

    // MARK: - HTTP handlers

    private static let playlistType = "application/vnd.apple.mpegurl"

    private func installHandlers() {
        // Master playlist.
        server.addHandler(forMethod: "GET", path: "/master.m3u8", request: GCDWebServerRequest.self) { [weak self] _ in
            guard let self = self, let text = self.masterPlaylist() else { return GCDWebServerResponse(statusCode: 404) }
            return GCDWebServerDataResponse(data: Data(text.utf8), contentType: Self.playlistType)
        }
        // Media playlists: video.m3u8, audio{i}.m3u8, subs{j}.m3u8.
        server.addHandler(forMethod: "GET", pathRegex: "^/(video|audio[0-9]+|subs[0-9]+)\\.m3u8$", request: GCDWebServerRequest.self) { [weak self] request in
            guard let self = self else { return GCDWebServerResponse(statusCode: 410) }
            let name = String(request.path.dropFirst())
            guard let text = self.mediaPlaylist(named: name) else { return GCDWebServerResponse(statusCode: 404) }
            return GCDWebServerDataResponse(data: Data(text.utf8), contentType: Self.playlistType)
        }
        // Trick play (`RemuxIFrames`): the I-frame playlist, and I-frame
        // segments answered at once from the segments on disk — their own
        // handler: never held, never 404, never a lookahead anchor.
        server.addHandler(forMethod: "GET", path: "/" + RemuxIFrames.playlistName, request: GCDWebServerRequest.self) { [weak self] _ in
            guard let self = self else { return GCDWebServerResponse(statusCode: 410) }
            guard let text = self.session?.iFramePlaylist() else { return GCDWebServerResponse(statusCode: 404) }
            return GCDWebServerDataResponse(data: Data(text.utf8), contentType: Self.playlistType)
        }
        server.addHandler(forMethod: "GET", pathRegex: "^/iframe[0-9]+\\.m4s$", request: GCDWebServerRequest.self) { [weak self] request in
            guard let self = self, !self.isStopped else { return GCDWebServerResponse(statusCode: 410) }
            guard let index = RemuxIFrames.segmentIndex(String(request.path.dropFirst())),
                  let data = self.iFrameSegment(index: index) else {
                // Nothing on disk to make it from yet (the session isn't
                // ready): 503, never 404 (« gone for good » for the players).
                let response = GCDWebServerResponse(statusCode: 503)
                response.setValue("1", forAdditionalHeader: "Retry-After")
                return response
            }
            return GCDWebServerDataResponse(data: data, contentType: "video/mp4")
        }
        // External (OpenSubtitles) subtitle playlists + payloads: never 404
        // for a key a served master listed (see the class comment).
        server.addHandler(forMethod: "GET", pathRegex: "^/sub_[A-Za-z0-9-]+\\.m3u8$", request: GCDWebServerRequest.self) { [weak self] request in
            guard let self = self else { return GCDWebServerResponse(statusCode: 410) }
            let key = Self.externalKey(fromPath: request.path, suffix: ".m3u8")
            guard self.servesExternalSubtitle(key: key) else { return GCDWebServerResponse(statusCode: 404) }
            let duration = self.movieDurationSeconds
            let text = HLSPlaylists.singleFileSubtitle(uri: "sub_\(key).vtt", durationSeconds: duration)
            return GCDWebServerDataResponse(data: Data(text.utf8), contentType: Self.playlistType)
        }
        server.addHandler(forMethod: "GET", pathRegex: "^/sub_[A-Za-z0-9-]+\\.vtt$", request: GCDWebServerRequest.self, asyncProcessBlock: { [weak self] request, completion in
            guard let self = self else { completion(GCDWebServerResponse(statusCode: 410)); return }
            let key = Self.externalKey(fromPath: request.path, suffix: ".vtt")
            guard self.servesExternalSubtitle(key: key) else { completion(GCDWebServerResponse(statusCode: 404)); return }
            self.externalVTT(forKey: key, isRequest: true) { [weak self] data in
                // stop() ran: 410, like every held request.
                guard let self = self, !self.isStopped else { completion(GCDWebServerResponse(statusCode: 410)); return }
                // Download / conversion failed, the request's hold ran out (or
                // the subtitle was withdrawn): a WebVTT without cues, on the
                // same timeline as a real one.
                let body = data ?? Data(Self.emptyExternalVTT(mpegts: self.session?.timelineStart90k ?? 0).utf8)
                // A player holds this language's file now (`applyMovieHashMatches`).
                self.vttLock.withLock { _ = self.vttServedKeys.insert(key) }
                completion(GCDWebServerDataResponse(data: body, contentType: "text/vtt"))
            }
        })
        // Init segments + media segments of every rendition: served at once
        // when on disk, else held (long-poll, `longPollTimeout`) until the
        // remuxer produces them — covers seeks just past the download
        // frontier. See the class comment for the status codes.
        let mediaRegex = "^/(video_init\\.mp4|audio[0-9]+_init\\.mp4|vseg[0-9]+\\.m4s|a[0-9]+seg[0-9]+\\.m4s|s[0-9]+seg[0-9]+\\.vtt)$"
        server.addHandler(forMethod: "GET", pathRegex: mediaRegex, request: GCDWebServerRequest.self, asyncProcessBlock: { [weak self] request, completion in
            guard let self = self else { completion(GCDWebServerResponse(statusCode: 410)); return }
            let name = String(request.path.dropFirst())
            let byteRange: NSRange? = request.hasByteRange() ? request.byteRange : nil
            self.handleMediaRequest(name: name, byteRange: byteRange, completion: completion)
        })
    }

    private static func contentType(for name: String) -> String {
        if name.hasSuffix(".vtt") { return "text/vtt" }
        if name.hasPrefix("a") { return "audio/mp4" }
        return "video/mp4"
    }

    /// True when `name` will never exist: an index past the end of a
    /// finished remux — or of one halted by a write failure — or a
    /// rendition number the session doesn't have.
    private func isBeyondEnd(name: String, index: Int?) -> Bool {
        let (ended, session) = stateLock.withLock { (lockedFinished || lockedFailureReason != nil, lockedSession) }
        guard let session = session else { return false }
        if let rendition = Self.renditionNumber(name), session.video != nil {
            if name.hasPrefix("audio") || (name.hasPrefix("a") && name.contains("seg")) {
                if rendition >= session.audioRenditions.count { return true }
            } else if name.hasPrefix("s") && rendition >= session.subtitleRenditions.count {
                return true
            }
        }
        guard ended else { return false }
        // WebVTT segment K is written with video segment K: one count for all.
        if let index = index { return index >= session.progress.segmentsWritten }
        return true // init segment still missing after the remux ended
    }

    // MARK: - Held requests (long-poll)

    /// A media request waiting for its file (or, for a pruned segment, for
    /// playback to need it: `prunedRequestDecision`).
    private final class HeldRequest {
        let name: String
        let index: Int?
        let byteRange: NSRange?
        /// Uptime when the request came in: a pruned segment's request is
        /// decided by a report newer than it (or by the playhead estimate).
        let receivedAt: TimeInterval
        /// Uptime after which the answer is 503 + Retry-After.
        let deadline: TimeInterval
        let completion: GCDWebServerCompletionBlock

        init(name: String, index: Int?, byteRange: NSRange?, receivedAt: TimeInterval, deadline: TimeInterval,
             completion: @escaping GCDWebServerCompletionBlock) {
            self.name = name
            self.index = index
            self.byteRange = byteRange
            self.receivedAt = receivedAt
            self.deadline = deadline
            self.completion = completion
        }
    }

    private enum Resolution {
        case hold
        case serve
        /// Will never exist (past the end, halted, no such rendition).
        case notFound
        /// A pruned segment playback needs now: 404, and
        /// `onUnavailableSegmentRequested`.
        case pruned
        /// Hold deadline passed: 503 + Retry-After: 1.
        case retryLater
        /// `stop()` ran.
        case gone
    }

    private static var uptime: TimeInterval { uptimeProvider?() ?? ProcessInfo.processInfo.systemUptime }
    /// Test hook: the clock of every rule above (nil = the system uptime).
    static var uptimeProvider: (() -> TimeInterval)?

    /// GCDWebServer handler thread: answers at once when possible, else holds.
    /// (Internal: the tests ask without a server.)
    func handleMediaRequest(name: String, byteRange: NSRange?, completion: @escaping GCDWebServerCompletionBlock) {
        let index = Self.segmentIndex(name)
        let now = Self.uptime
        // A request for a segment that exists or may still be produced
        // anchors the lookahead; one for a pruned segment doesn't (it never
        // comes back).
        if let index = index, !isPruned(index) { noteRequested(index) }
        let request = HeldRequest(name: name, index: index, byteRange: byteRange, receivedAt: now,
                                  deadline: now + max(0, Self.longPollTimeout), completion: completion)
        let resolution = self.resolution(for: request, now: now)
        if case .hold = resolution {
            hold(request)
            if let index = index, name.hasPrefix("vseg") { noteHoleRequest(index: index) }
        } else {
            answer(request, resolution)
        }
    }

    private func resolution(for request: HeldRequest, now: TimeInterval) -> Resolution {
        if isStopped { return .gone }
        if let index = request.index, isPruned(index) {
            // Deleted for good: 404 once playback needs it, held until then
            // (a prefetch ahead of the playhead).
            switch prunedRequestDecision(index: index, receivedAt: request.receivedAt) {
            case .notFound: return .pruned
            case .hold: return now >= request.deadline ? .retryLater : .hold
            }
        }
        if FileManager.default.fileExists(atPath: outputDir.appendingPathComponent(request.name).path) { return .serve }
        if isBeyondEnd(name: request.name, index: request.index) { return .notFound }
        if now >= request.deadline { return .retryLater }
        return .hold
    }

    /// Answers `request` (any thread); a pruned segment's 404 tells the player
    /// too (`onUnavailableSegmentRequested`, coalesced). A file is served under
    /// `fileLock`, which every deletion takes: the resolution is redone there,
    /// so `GCDWebServerFileResponse` — whose init lstat's the file, a DEBUG
    /// `GWS_DNOT_REACHED` abort when it vanished — and the completion, where
    /// GCDWebServer opens it, see the file the check saw; once it is open, a
    /// deletion no longer matters. A segment evicted since the first
    /// resolution gets what a pruned one gets (404, or held).
    private func answer(_ request: HeldRequest, _ resolution: Resolution) {
        var resolution = resolution
        if case .serve = resolution {
            let served: Bool = fileLock.withLock {
                resolution = self.resolution(for: request, now: Self.uptime)
                guard case .serve = resolution else { return false }
                request.completion(response(for: request, .serve))
                return true
            }
            if served { return }
            if case .hold = resolution { hold(request); return }
        }
        request.completion(response(for: request, resolution))
        if case .pruned = resolution, let index = request.index { noteUnavailableRequest(index: index) }
    }

    private func response(for request: HeldRequest, _ resolution: Resolution) -> GCDWebServerResponse {
        switch resolution {
        case .serve:
            let path = outputDir.appendingPathComponent(request.name).path
            let file = request.byteRange.flatMap { GCDWebServerFileResponse(file: path, byteRange: $0) }
                ?? GCDWebServerFileResponse(file: path)
            guard let response = file else {
                // Not a readable regular file (no deletion can run meanwhile:
                // `answer` serves under `fileLock`).
                return GCDWebServerResponse(statusCode: 500)
            }
            response.contentType = Self.contentType(for: request.name)
            return response
        case .notFound, .pruned:
            return GCDWebServerResponse(statusCode: 404)
        case .retryLater, .hold:
            let response = GCDWebServerResponse(statusCode: 503)
            response.setValue("1", forAdditionalHeader: "Retry-After")
            return response
        case .gone:
            return GCDWebServerResponse(statusCode: 410)
        }
    }

    /// Adds `request` to the table (the third one for a name evicts the
    /// oldest with 503) and makes sure the resolver timer runs.
    private func hold(_ request: HeldRequest) {
        var evicted: HeldRequest?
        let accepted: Bool = holdLock.withLock {
            guard !holdClosed else { return false }
            let same = heldRequests.filter { $0.name == request.name }
            if same.count >= Self.maxHeldRequestsPerName, let oldest = same.first {
                heldRequests.removeAll { $0 === oldest }
                evicted = oldest
            }
            heldRequests.append(request)
            if holdTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: holdQueue)
                timer.schedule(deadline: .now() + Self.holdResolveInterval, repeating: Self.holdResolveInterval,
                               leeway: .milliseconds(50))
                timer.setEventHandler { [weak self] in self?.resolveHeldRequests() }
                holdTimer = timer
                timer.resume()
            }
            return true
        }
        guard accepted else {
            request.completion(GCDWebServerResponse(statusCode: 410))
            return
        }
        if let oldest = evicted { oldest.completion(response(for: oldest, .retryLater)) }
    }

    /// Resolver pass (hold queue): serves what appeared, 404s what will never
    /// exist (a pruned segment: once playback needs it), 503s what passed its
    /// deadline. A request is answered only by whoever removes it from the
    /// table (here, an eviction or `stop()`), so exactly once.
    private func resolveHeldRequests() {
        let snapshot = holdLock.withLock { heldRequests }
        let now = Self.uptime
        var resolved: [(HeldRequest, Resolution)] = []
        for request in snapshot {
            let resolution = self.resolution(for: request, now: now)
            if case .hold = resolution { continue }
            resolved.append((request, resolution))
        }
        let answers: [(HeldRequest, Resolution)] = holdLock.withLock {
            var taken: [(HeldRequest, Resolution)] = []
            for (request, resolution) in resolved {
                guard let position = heldRequests.firstIndex(where: { $0 === request }) else { continue }
                heldRequests.remove(at: position)
                taken.append((request, resolution))
            }
            if heldRequests.isEmpty {
                holdTimer?.cancel()
                holdTimer = nil
            }
            return taken
        }
        for (request, resolution) in answers { answer(request, resolution) }
    }

    /// Resolve held requests right away (a segment was just committed, the
    /// remux finished or halted, the owner reported positions) instead of at
    /// the next timer tick.
    private func resolveHeldRequestsSoon() {
        let any = holdLock.withLock { !heldRequests.isEmpty }
        guard any else { return }
        holdQueue.async { [weak self] in self?.resolveHeldRequests() }
    }

    /// Requests currently held (diagnostics / tests). Thread-safe.
    var heldRequestCount: Int { holdLock.withLock { heldRequests.count } }

    /// The requests held now, for a log line: « vseg803.m4s 12.0 s,
    /// s0seg803.vtt 3.1 s » (name and how long it waits), oldest first, at
    /// most `limit`; « none ». Thread-safe.
    func heldRequestSummary(limit: Int = 12) -> String {
        let now = Self.uptime
        let held = holdLock.withLock { heldRequests.map { ($0.name, now - $0.receivedAt) } }
        guard !held.isEmpty else { return "none" }
        let shown = held.prefix(limit).map { "\($0.0) \(String(format: "%.1f", $0.1)) s" }
        return shown.joined(separator: ", ") + (held.count > limit ? " (+\(held.count - limit) more)" : "")
    }

    /// A pruned segment playback needs was requested (`prunedRequestDecision`):
    /// tell the player (main queue, coalesced) where that segment starts on
    /// the player timeline (`playerTimeline`).
    private func noteUnavailableRequest(index: Int) {
        guard let session = session else { return }
        let start = Self.segmentStart(index: index, durations: Self.playerTimeline(session),
                                      targetDuration: session.targetDuration)
        let now = Self.uptime
        let fire: Bool = stateLock.withLock {
            guard !lockedStopped, lockedOnUnavailable != nil else { return false }
            if let last = lockedLastUnavailable, now - last < Self.unavailableCoalesceInterval { return false }
            lockedLastUnavailable = now
            return true
        }
        guard fire else { return }
        print("[Remux] pruned segment \(index) requested (starts at \(String(format: "%.1f", start)) s) — not available any more")
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.onUnavailableSegmentRequested?(start)
        }
    }

    /// A held request for video segment `index` (any thread): when it is a hole behind the position
    /// last reported (`HoleRequestRule.isSeekBehind`), tell the player (`onHoleRequested`, main queue,
    /// coalesced).
    private func noteHoleRequest(index: Int) {
        guard let session = session, index > 0, index < session.progress.segmentsWritten,
              session.missingSegments().contains(index), !isPruned(index) else { return }
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        let (played, wanted, pinned) = stateLock.withLock { (lockedPlayedSeconds, lockedWantedSeconds, lockedStartPin != nil) }
        let reported = HoleRequestRule.referencePosition(played: played, wanted: wanted).map {
            RemuxRunPlanner.lowSegment(playerSeconds: $0, durations: durations, targetDuration: target)
        }
        guard HoleRequestRule.isSeekBehind(index: index, reportedSegment: reported, hasPlayed: played != nil,
                                           isStartLocked: pinned) else { return }
        let now = Self.uptime
        let fire: Bool = stateLock.withLock {
            guard !lockedStopped, lockedOnHoleRequested != nil else { return false }
            if let last = lockedLastHoleRequest, last.index == index, now - last.at < Self.unavailableCoalesceInterval {
                return false
            }
            lockedLastHoleRequest = (index, now)
            return true
        }
        guard fire else { return }
        let start = Self.segmentStart(index: index, durations: durations, targetDuration: target)
        let end = Self.segmentStart(index: index + 1, durations: durations, targetDuration: target)
        print("[Remux] hole segment \(index) requested (\(String(format: "%.1f", start))–\(String(format: "%.1f", end)) s), "
              + "behind the position reported (segment \(reported ?? -1)) — a seek there")
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.onHoleRequested?(start, end)
        }
    }

    // MARK: - Requests for pruned segments

    /// What a request for a pruned segment gets (`prunedRequestDecision`).
    enum PrunedRequestDecision: Equatable {
        /// Held (long-poll): playback doesn't need it now (a prefetch ahead of
        /// the playhead, a request the player moved past), or no report says
        /// where playback is.
        case hold
        /// 404 now, and `onUnavailableSegmentRequested`.
        case notFound
    }

    /// When a request for the pruned segment `index`, received at
    /// `receivedAt` (uptime), is answered (pure). The playhead is the latest
    /// report's `wanted ?? played` (`reportedAt`: when it came; none → hold).
    /// Segment spans are on the player timeline: `durations` is what the
    /// media playlists list (`playerTimeline`; past its end, the target
    /// grid), `written` the segments written so far (default: every entry of
    /// `durations`). Playback NEEDS the segment when the playhead lies from
    /// its start − margin to its end + margin; the margin is about one
    /// segment: the target duration, or the previous segment's duration when
    /// longer (+ 1 ms: summed durations).
    ///  - A report newer than the request decides: needed → 404 + callback;
    ///    else hold — a prefetch ahead (AVPlayer keeps playing what it has
    ///    buffered), or a request the playhead jumped past (the player gave it
    ///    up: its deadline answers it, unless the playhead comes back).
    ///  - Otherwise the latest report may predate a seek; 404 + callback at
    ///    once only when one of these holds, else hold until a newer report:
    ///    - needed by the playhead estimate. That is the reported playhead,
    ///      lowered — once playback has run (`played` known) — to the start of
    ///      every kept segment (`requests`: index → uptime of its latest
    ///      request; written, not in `pruned`) requested after that report and
    ///      ending more than `protectBehind` before the reported playhead:
    ///      AVPlayer plays where the owner hasn't reported yet (a seek back;
    ///      « recommencer » in the kept segment 0 while segment 1 is pruned).
    ///      While nothing has played, AVPlayer's requests near 0 are the
    ///      item's own loading before its resume seek, not a seek;
    ///    - a rewind past the kept media the report doesn't know yet: the
    ///      segment starts at or before `played`, and no such request lowered
    ///      the estimate.
    static func prunedRequestDecision(index: Int, durations: [Double], written: Int? = nil, targetDuration: Double,
                                      receivedAt: TimeInterval, played: Double?, wanted: Double?,
                                      reportedAt: TimeInterval?, requests: [Int: TimeInterval], pruned: IndexSet,
                                      protectBehind: Double = RemuxPlayback.minimumKeepBehindSeconds) -> PrunedRequestDecision {
        guard let playhead = wanted ?? played, let reportedAt = reportedAt else { return .hold }
        let written = min(max(0, written ?? durations.count), durations.count)
        let target = max(0.5, targetDuration)
        var starts = [Double](repeating: 0, count: durations.count + 1)
        for (k, duration) in durations.enumerated() { starts[k + 1] = starts[k] + duration }
        func start(_ k: Int) -> Double {
            k <= durations.count ? starts[max(0, k)] : starts[durations.count] + Double(k - durations.count) * target
        }
        let duration = index >= 0 && index < durations.count ? durations[index] : target
        let previous = index >= 1 && index - 1 < durations.count ? durations[index - 1] : 0
        let margin = max(target, previous) + 0.001
        func needs(_ position: Double) -> Bool {
            position >= start(index) - margin && position <= start(index) + duration + margin
        }
        if reportedAt > receivedAt { return needs(playhead) ? .notFound : .hold }
        // Nothing has played yet: AVPlayer's requests near 0 are the item's
        // own loading before its resume seek — no sign of a seek, no rewind.
        guard let played = played else { return needs(playhead) ? .notFound : .hold }
        var estimate = playhead
        for (other, at) in requests where at > reportedAt && other >= 0 && other < written && !pruned.contains(other) {
            if start(other + 1) < playhead - protectBehind { estimate = min(estimate, start(other)) }
        }
        if needs(estimate) { return .notFound }
        // A rewind past the kept media the owner hasn't reported yet: the
        // segment lies at or behind where playback has been, and AVPlayer
        // asked for nothing kept far behind the reported playhead since.
        return estimate == playhead && start(index) <= played ? .notFound : .hold
    }

    /// `prunedRequestDecision` on the current state. Any thread.
    private func prunedRequestDecision(index: Int, receivedAt: TimeInterval) -> PrunedRequestDecision {
        guard let session = session else { return .hold }
        let durations = Self.playerTimeline(session)
        let written = session.progress.segmentsWritten
        // Kept segments are the evidence of where AVPlayer plays: neither the
        // pruned ones nor the holes a jump skipped.
        let holes = session.missingSegments()
        let (played, wanted, reportedAt, requests, pruned, protectBehind) = stateLock.withLock {
            (lockedPlayedSeconds, lockedWantedSeconds, lockedPositionsReportedAt, lockedRecentRequests,
             lockedPruned.union(holes), lockedProtectBehind)
        }
        return Self.prunedRequestDecision(index: index, durations: durations, written: written,
                                          targetDuration: session.targetDuration,
                                          receivedAt: receivedAt, played: played, wanted: wanted, reportedAt: reportedAt,
                                          requests: requests, pruned: pruned, protectBehind: protectBehind)
    }

    // MARK: - Playlists

    private var expectedSegments: Int { session?.expectedSegmentCount ?? 0 }

    /// Movie length on the playlist timeline (what the VOD media playlists
    /// add up to; the header Duration corrected for an end-time Duration),
    /// for the single-segment OpenSubtitles playlists.
    private var movieDurationSeconds: Double {
        guard let session = session else { return 7200 }
        let length = session.playlistDurationSeconds
        if length > 0 { return length }
        let progress = session.progress
        return progress.finished && progress.mediaSeconds > 0 ? progress.mediaSeconds : 7200
    }

    /// The master playlist. Byte-stable once served: the renditions and the
    /// video attributes are fixed once the session is ready (the frame rate
    /// is measured on segment 0, before `onReady`), and BANDWIDTH — estimated
    /// from the input's size, which grows with a sparse download — is the
    /// first one served. Only `subtitles` assigned after a master was served
    /// change it, for the items created after that: their renditions are
    /// added (`externalRenditions` leaves out those whose file failed
    /// definitively first).
    private func masterPlaylist() -> String? {
        guard let session = session, let video = session.video else { return nil }
        let audio = session.audioRenditions
        let embedded = session.subtitleRenditions
        let external = externalRenditions(defaultAllowed: !embedded.contains { $0.isDefault })
        let estimate = session.bandwidthEstimate
        let bandwidth: Int = stateLock.withLock {
            let first = lockedMasterBandwidth ?? estimate
            lockedMasterBandwidth = first
            return first
        }
        let iFrames: HLSPlaylists.IFrameStream? = {
            if let first = stateLock.withLock({ lockedMasterIFrames }) { return first }
            let made = masterIFrameStream(session: session, videoBandwidth: bandwidth)
            return stateLock.withLock {
                let first = lockedMasterIFrames ?? made
                lockedMasterIFrames = first
                return first
            }
        }()
        let text = HLSPlaylists.master(video: video, audio: audio, subtitles: embedded, external: external,
                                       bandwidth: bandwidth, averageBandwidth: bandwidth * 2 / 3, iFrames: iFrames)
        let advertised = external.map { Self.externalKey(fromPath: "/" + $0.uri, suffix: ".m3u8") }
        let firstServe: Bool = stateLock.withLock {
            lockedAdvertisedExternalKeys.formUnion(advertised)
            defer { lockedLoggedMaster = true }
            return !lockedLoggedMaster
        }
        if firstServe {
            let channels = audio.map { "\($0.codecs)/\($0.channels)" }.joined(separator: ", ")
            print("[Remux] master.m3u8 served — \(video.codecs)\(video.supplementalCodecs.map { " + " + $0 } ?? "") \(video.videoRange) · audio [\(channels)] · \(embedded.count) sous-titres intégrés + \(external.count) OpenSubtitles"
                  + (iFrames.map { " · I-frames \($0.bandwidth / 1000) kb/s" } ?? " · no I-frame stream"))
        }
        return text
    }

    // MARK: - Trick play (I-frames, see RemuxIFrames)

    /// The I-frame stream a master announces: VOD sessions only (an EVENT
    /// list grows, an I-frame playlist fetched once could not follow), not
    /// with `PTTrickPlayDisabled`. Its BANDWIDTH comes from the keyframe that
    /// opens segment 0 (written before any master is served), else a tenth
    /// of the video's.
    private func masterIFrameStream(session: MKVToHLSRemuxSession, videoBandwidth: Int) -> HLSPlaylists.IFrameStream? {
        guard !RemuxIFrames.isDisabled, session.totalDurationSeconds > 0 else { return nil }
        var bandwidth: Int?
        if let first = session.segmentDurations().first,
           let read = RemuxIFrames.readKeyframe(segmentAt: outputDir.appendingPathComponent("vseg0.m4s")) {
            bandwidth = RemuxIFrames.bandwidth(keyframeBytes: read.sample.count, secondsPerKeyframe: first)
        }
        return HLSPlaylists.IFrameStream(bandwidth: bandwidth ?? max(1, videoBandwidth / 10), uri: RemuxIFrames.playlistName)
    }

    /// `iframe{index}.m4s`: the keyframe opening `vseg{index}.m4s`, alone in
    /// one fragment — or, when that segment is not on disk (not remuxed yet,
    /// a hole, pruned), the nearest one that is, moved to `index`'s start
    /// (`RemuxIFrames.sourceOrder`). Reads only the output directory: no
    /// torrent read, no hold, no lookahead anchor. nil when nothing can be
    /// made (no session, an index past the frozen list's end is served from
    /// its last segment). Any thread. (Internal: the tests ask without a server.)
    func iFrameSegment(index: Int) -> Data? {
        guard let session = session, let list = session.playerTimelineDurations(), !list.isEmpty, index >= 0 else {
            return nil
        }
        guard let timescale = videoTimescale() else { return nil }
        let written = session.progress.segmentsWritten
        let missing = session.missingSegments()
        let requested = min(index, list.count - 1)
        func start(_ k: Int) -> Double { list.prefix(k).reduce(0, +) }
        for k in RemuxIFrames.sourceOrder(requested: requested, count: min(list.count, max(written, 1))) {
            guard k < written, !missing.contains(k), !isPruned(k) else { continue }
            // Opened under `fileLock` (deletions take it), read outside it:
            // once open, a deletion no longer matters, and a large keyframe
            // read during a fast scan never delays the media segments or a
            // pruning waiting for that lock.
            let url = outputDir.appendingPathComponent("vseg\(k).m4s")
            guard let handle = fileLock.withLock({ try? FileHandle(forReadingFrom: url) }) else { continue }
            let keyframe = RemuxIFrames.readKeyframe(from: handle)
            try? handle.close()
            guard let read = keyframe else { continue }
            let decodeTime = k == requested ? read.keyframe.baseDecodeTime
                : RemuxIFrames.movedDecodeTime(read.keyframe.baseDecodeTime, sourceStart: start(k),
                                                targetStart: start(requested), timescale: timescale)
            let data = RemuxIFrames.fragment(keyframe: read.keyframe, sample: read.sample,
                                             sequence: UInt32(clamping: index + 1), baseDecodeTime: decodeTime)
            let first: Bool = stateLock.withLock {
                lockedIFramesServed += 1
                return lockedIFramesServed == 1
            }
            if first {
                print("[Remux] trick play: first I-frame served — iframe\(index) from vseg\(k) (\(read.sample.count / 1024) KB)")
            }
            return data
        }
        return nil
    }

    /// I-frame segments served so far (stats, tests). Thread-safe.
    var iFramesServed: Int { stateLock.withLock { lockedIFramesServed } }

    private func videoTimescale() -> UInt32? {
        if let known = stateLock.withLock({ lockedVideoTimescale }) { return known }
        guard let data = try? Data(contentsOf: outputDir.appendingPathComponent("video_init.mp4")),
              let timescale = RemuxIFrames.timescale(ofInitSegment: data) else { return nil }
        stateLock.withLock { lockedVideoTimescale = timescale }
        return timescale
    }

    /// VOD spanning the whole movie (EXTINF adding up to the header's
    /// Duration, frozen the first time one is served: byte-identical for
    /// every rendition and every later request), or EVENT + ENDLIST once
    /// finished when the header has no Duration — built by the session
    /// itself (one implementation for the app and the test harnesses).
    private func mediaPlaylist(named name: String) -> String? {
        session?.mediaPlaylist(named: name)
    }

    // MARK: - External subtitles (OpenSubtitles → WebVTT on demand)

    /// One rendition per language (first subtitle of each language wins —
    /// SubtitlesManager already keeps the best one per language); the first
    /// one in the first preferred language is DEFAULT when `defaultAllowed`
    /// (the movie has no DEFAULT subtitle track of its own). A language
    /// whose file failed DEFINITIVELY (`externalVTT`: its latest attempt,
    /// `ExternalSubtitleFailure.definitive`) is left out, unless a served
    /// master listed it already: those stay listed — no master loses a
    /// rendition to a failure — so an item a recovery rebuilds finds the
    /// options of the one it replaces. A transient failure (no answer, 429,
    /// 5xx) keeps it listed: AVPlayer's request of it tries again.
    /// With no rendition in that language, AVFoundation (OS 27) offers its
    /// own translation into it, which `PlaybackLanguagePreferences` ranks
    /// after OpenSubtitles; the next file in the preferred language, if
    /// any, becomes the DEFAULT one.
    private func externalRenditions(defaultAllowed: Bool) -> [HLSPlaylists.ExternalSubtitle] {
        var seen = Set<String>()
        var result: [HLSPlaylists.ExternalSubtitle] = []
        #if DEBUG
        // `-PTDebugExternalSubtitle`: its file is the DEFAULT one.
        let injected = Self.debugExternalSubtitleLanguage
        #else
        let injected: String? = nil
        #endif
        let languages = session?.preferredSubtitleLanguages ?? preferredSubtitleLanguages
        let preferred = (injected ?? languages.first).flatMap { MKVToHLSRemuxSession.normalizedLanguage($0) }
        var defaultTaken = !defaultAllowed && injected == nil
        let failed = vttLock.withLock { Set(vttFailures.filter { $0.value.kind == .definitive }.keys) }
        let advertised = stateLock.withLock { lockedAdvertisedExternalKeys }
        for subtitle in subtitles {
            let key = Self.externalKey(for: subtitle)
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            if failed.contains(key) && !advertised.contains(key) { continue }
            let language = Self.bcp47(for: subtitle)
            let display = MKVToHLSRemuxSession.languageDisplayName(language) ?? subtitle.language
            var rendition = HLSPlaylists.ExternalSubtitle(name: "\(display) (OpenSubtitles)",
                                                          language: language,
                                                          uri: "sub_\(key).m3u8")
            if !defaultTaken, let preferred = preferred,
               MKVToHLSRemuxSession.normalizedLanguage(language) == preferred {
                rendition.isDefault = true
                defaultTaken = true
            }
            result.append(rendition)
        }
        return result
    }

    /// The row `sub_{key}` serves: among its language's rows (the entry of
    /// `subtitles` and its alternates, plus the moviehash rows), the one
    /// `SubtitleMatching` picks for this file — with nothing known of it,
    /// the entry itself.
    private func externalSubtitle(forKey key: String) -> Subtitle? {
        guard let entry = subtitles.first(where: { Self.externalKey(for: $0) == key }) else { return nil }
        let (names, hashRows) = stateLock.withLock { (lockedReleaseNames, lockedHashMatches) }
        return SubtitleMatching.choose([entry], file: subtitleFileContext(releaseNames: names), hashRows: hashRows).first
    }

    /// The row each OpenSubtitles rendition (`sub_{key}`) serves now, by key: a hand-over to
    /// VLC loads the very file the native player showed (`NativeTrackChoice`).
    var servedExternalSubtitles: [String: Subtitle] {
        var rows: [String: Subtitle] = [:]
        for subtitle in subtitles {
            let key = Self.externalKey(for: subtitle)
            guard !key.isEmpty, rows[key] == nil, let row = externalSubtitle(forKey: key) else { continue }
            rows[key] = row
        }
        return rows
    }

    /// What the remux knows of the file for `SubtitleMatching`: the release
    /// names, the header's length and the video's frame rate once read.
    private func subtitleFileContext(releaseNames: [String]) -> SubtitleFileContext {
        let session = self.session
        let length = session?.playlistDurationSeconds ?? 0
        return SubtitleFileContext(releaseNames: releaseNames, durationSeconds: length > 0 ? length : nil,
                                   frameRate: session?.video?.frameRate)
    }

    /// `sub_{key}` is served (never 404): a current subtitle, or one a served
    /// master playlist listed (AVPlayer may still request it).
    private func servesExternalSubtitle(key: String) -> Bool {
        externalSubtitle(forKey: key) != nil || stateLock.withLock { lockedAdvertisedExternalKeys.contains(key) }
    }

    /// A WebVTT without any cue, with the X-TIMESTAMP-MAP a converted file
    /// gets (`withTimestampMap`): the answer for an external subtitle whose
    /// download or conversion failed.
    static func emptyExternalVTT(mpegts: Int64) -> String {
        "WEBVTT\n" + HLSPlaylists.timestampMapLine(mpegts: mpegts) + "\n\n"
    }

    /// BCP 47 tag of an OpenSubtitles language (their own codes mapped by
    /// `Subtitle.bcp47Language`: pb → pt-BR, zt → zh-Hant, sp → es-ES…).
    private static func bcp47(for subtitle: Subtitle) -> String {
        subtitle.ISO639.lowercased() == "pob" ? "pt-BR" : subtitle.bcp47Language
    }

    /// URL-safe key ("fr", "pt-br"): the language code, else the name.
    static func externalKey(for subtitle: Subtitle) -> String {
        externalKey(languageTag: subtitle.ISO639.isEmpty ? subtitle.language : bcp47(for: subtitle))
    }

    private static func externalKey(fromPath path: String, suffix: String) -> String {
        String(path.dropFirst("/sub_".count).dropLast(suffix.count)).lowercased()
    }

    /// A DEFINITIVE failure of an OpenSubtitles download or conversion
    /// (`ExternalSubtitleFailure`), or the `externalSubtitleTransientAttempts`-th
    /// transient one in a row, is not retried for this long (s): AVPlayer's
    /// retries and the items a recovery rebuilds get the empty WebVTT at once
    /// instead of hitting OpenSubtitles again. Test hook (set before
    /// `start()`): default 60 s.
    static var externalSubtitleRetryInterval: TimeInterval = 60
    /// Transient failures in a row (the prefetch's, then a held request's
    /// retry) after which a key waits `externalSubtitleRetryInterval` like a
    /// definitive failure.
    static let externalSubtitleTransientAttempts = 2
    /// Pause (s) between a transient failure and the next attempt: a server
    /// that answered 429 / 503 (Retry-After), or a network blip, gets a
    /// moment. Test hook (set before `start()`): default 1 s.
    static var externalSubtitleTransientRetryDelay: TimeInterval = 1
    /// How long (s) an attempt that follows a transient failure holds the
    /// requests waiting for it, its pause excluded — or less, a request's
    /// own bound (`externalSubtitleRequestHoldSeconds`) ending first: a slow
    /// retry answers them with the empty WebVTT then, and goes on — its
    /// file, if it comes, serves the next requests. Test hook (set before
    /// `start()`): default 5 s.
    static var externalSubtitleRetryHoldSeconds: TimeInterval = 5
    /// How long (s), at most, a `sub_{key}.vtt` request is held from its
    /// arrival, whatever attempt it waits for (the prefetch's, one it
    /// started, a transient failure's retry): it then gets the empty
    /// WebVTT, and the attempt goes on — its file, if it comes, is cached
    /// for the next requests and the items a recovery rebuilds. AVPlayer
    /// keeps an item that selected the rendition unready until the file is
    /// answered, and the owners give a new item 30 s to become ready (not
    /// extended once the payload is complete), the recovery's rebuild 30 s
    /// too: 15 s leaves a slow but successful download its subtitles on the
    /// first item when it ends within ~15 s of that item's request (~17 s
    /// from the prefetch's start: `onReady` waits up to
    /// `readyFetchHoldSeconds` for it), and that item ~15 s of margin; a
    /// slower file shows only on an item created once it is cached (a
    /// recovery's rebuild). Test hook (set before `start()`): default 15 s.
    static var externalSubtitleRequestHoldSeconds: TimeInterval = 15

    /// How an OpenSubtitles download or conversion failed (`externalVTT`).
    enum ExternalSubtitleFailure: Equatable {
        /// The file can't be had: the server rejected the link (an HTTP 4xx
        /// other than 408 / 425 / 429: 404, 410, 403…), the link can't be
        /// fetched at all (malformed, a redirect loop…), or the file it
        /// served doesn't convert (a quota HTML page, an unparsable file).
        case definitive
        /// It may work in a moment: no answer (timeout, offline, DNS, a
        /// connection lost…), a server error (5xx), a rate limit or a request
        /// timeout (429, 408, 425), a file saved but unreadable, or any error
        /// not recognized as definitive.
        case transient
    }

    /// The latest failed attempt of a key (`externalVTT`).
    struct ExternalSubtitleFailureRecord: Equatable {
        /// Uptime of that failure.
        var at: TimeInterval
        var kind: ExternalSubtitleFailure
        /// Transient failures in a row up to it (0 when it is definitive).
        var transientInARow: Int
    }

    /// The kind of a failed download (pure), from the error
    /// `PopcornKit.downloadSubtitleFile` returned: Alamofire's `AFError`
    /// bridged to NSError (this file does not import Alamofire) — its
    /// description states a rejected status ("Response status code was
    /// unacceptable: 503."), its payload keeps a failed task's URLError
    /// (`sessionTaskFailed`) — or any NSError, its underlying errors
    /// included. nil (neither file nor error): transient.
    static func externalDownloadFailure(_ error: Error?) -> ExternalSubtitleFailure {
        guard let error = error else { return .transient }
        if let status = rejectedHTTPStatus(error) {
            return (400..<500).contains(status) && ![408, 425, 429].contains(status) ? .definitive : .transient
        }
        if let code = urlErrorCode(in: error) {
            return definitiveURLErrorCodes.contains(code) ? .definitive : .transient
        }
        return .transient
    }

    /// URLError codes no retry can fix: a malformed or unsupported link, a
    /// redirect loop or a redirect to nowhere, a missing local file, a link
    /// App Transport Security refuses.
    static let definitiveURLErrorCodes: Set<Int> = [
        NSURLErrorBadURL, NSURLErrorUnsupportedURL, NSURLErrorHTTPTooManyRedirects,
        NSURLErrorRedirectToNonExistentLocation, NSURLErrorFileDoesNotExist, NSURLErrorFileIsDirectory,
        NSURLErrorNoPermissionsToReadFile, NSURLErrorAppTransportSecurityRequiresSecureConnection,
    ]

    /// The HTTP status a response validation rejected (Alamofire's
    /// `unacceptableStatusCode`, from its description), nil for any other
    /// error.
    static func rejectedHTTPStatus(_ error: Error) -> Int? {
        let marker = "Response status code was unacceptable: "
        let text = (error as NSError).localizedDescription
        guard let range = text.range(of: marker) else { return nil }
        return Int(text[range.upperBound...].prefix { $0.isNumber })
    }

    /// The code of the first URLError in `error`: itself, its
    /// NSUnderlyingErrorKey chain, or an Error stored in its payload (a
    /// Swift error's associated values: AFError's `sessionTaskFailed`) —
    /// a few levels deep at most.
    static func urlErrorCode(in error: Error) -> Int? {
        func search(_ value: Any, depth: Int) -> Int? {
            if let error = value as? Error {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain { return nsError.code }
                if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error, depth < 4,
                   let code = search(underlying, depth: depth + 1) { return code }
            }
            guard depth < 4 else { return nil }
            for child in Mirror(reflecting: value).children {
                if let code = search(child.value, depth: depth + 1) { return code }
            }
            return nil
        }
        return search(error, depth: 0)
    }

    /// When the next attempt for a key may start (pure): nil — not before
    /// `retryInterval` has passed since a definitive failure, or since the
    /// `transientAttempts`-th transient one in a row (the caller gets no
    /// file); otherwise the delay (s) from `now`: 0 after no failure, the
    /// rest of `transientDelay` after a transient one.
    static func externalAttemptDelay(after failure: ExternalSubtitleFailureRecord?, now: TimeInterval,
                                     retryInterval: TimeInterval, transientAttempts: Int,
                                     transientDelay: TimeInterval) -> TimeInterval? {
        guard let failure = failure else { return 0 }
        if failure.kind == .definitive || failure.transientInARow >= transientAttempts {
            return now - failure.at < retryInterval ? nil : 0
        }
        return max(0, failure.at + transientDelay - now)
    }

    /// When a held `sub_{key}.vtt` request gets the empty WebVTT if no file
    /// came by then (pure, uptime): its own deadline (`deadline`: its
    /// arrival + `externalSubtitleRequestHoldSeconds`), or the end of the
    /// hold of the retry it waits for (`retryHoldEnd`, nil for an attempt
    /// that follows no transient failure) when that comes first.
    static func externalRequestRelease(deadline: TimeInterval, retryHoldEnd: TimeInterval?) -> TimeInterval {
        min(deadline, retryHoldEnd ?? deadline)
    }

    /// Whether a request held for an attempt that just failed transiently
    /// (at `failedAt`) waits for the retry `retryDelay` later (pure): only
    /// when its own deadline ends after that retry's start — otherwise the
    /// retry can't serve it, and it gets the empty WebVTT at once.
    static func externalRequestWaitsForRetry(deadline: TimeInterval, failedAt: TimeInterval,
                                             retryDelay: TimeInterval) -> Bool {
        deadline > failedAt + max(0, retryDelay)
    }

    /// Someone waiting for a key's attempt (`externalVTT`).
    private struct ExternalVTTWaiter {
        /// An HTTP request (`sub_{key}.vtt`): its arrival +
        /// `externalSubtitleRequestHoldSeconds`, the latest it is answered,
        /// whatever attempt it waits for (`externalRequestRelease`: a retry's
        /// hold may end it sooner). nil: the prefetch, answered at the end of
        /// every attempt.
        let deadline: TimeInterval?
        let completion: (Data?) -> Void
        var isRequest: Bool { deadline != nil }
    }

    private var vttCache: [String: Data] = [:]
    /// The link of the row whose file `vttCache` holds, by key.
    private var vttFetchedLinks: [String: String] = [:]
    /// Keys a player requested (`sub_{key}.vtt` answered, with a file or the
    /// empty one): it may hold that file until its item is rebuilt.
    private var vttServedKeys = Set<String>()
    /// Keys whose next file replaces the empty one a failure served
    /// (`applyMovieHashMatches` after a failed fetch).
    private var vttReplacements = Set<String>()
    /// Each key's file version: raised when another row's file replaces it,
    /// so the automatic sync of the previous one can't overwrite it
    /// (`applySubtitleSync`).
    private var vttGenerations: [String: Int] = [:]
    /// Rows whose pick was logged (`noteSubtitleChoice`).
    private var vttNotedChoices = Set<String>()
    /// The latest failed attempt of a key (removed by a successful one).
    private var vttFailures: [String: ExternalSubtitleFailureRecord] = [:]
    /// Keys whose failure was logged (once per key).
    private var vttLoggedFailures = Set<String>()
    /// Keys with an attempt in flight — or about to start, a transient
    /// failure's retry — and who waits for it. A waiter leaves it when it is
    /// answered (the attempt's end, its release, `stop()`), under `vttLock`:
    /// nothing is answered twice.
    private var vttWaiters: [String: [ExternalVTTWaiter]] = [:]
    /// Keys whose attempt in flight follows a transient failure: when the
    /// requests it holds stop waiting (uptime, `externalSubtitleRetryHoldSeconds`).
    private var vttRetryHoldEnds: [String: TimeInterval] = [:]
    /// `stop()` ran: no request is held, no attempt starts.
    private var vttClosed = false
    private let vttLock = NSLock()

    /// The converted WebVTT of `key`; nil when it can't be had: the download
    /// or the conversion failed — definitively, or transiently
    /// `externalSubtitleTransientAttempts` times in a row (negative-cached
    /// for `externalSubtitleRetryInterval` either way) — or the key is no
    /// longer in `subtitles`; nil too when it comes too late for a request:
    /// its hold ran out (the attempt goes on), or `stop()` ran. Fetched when
    /// AVPlayer asks for `sub_{key}.vtt` (`isRequest`), or ahead of the
    /// master playlist for the preferred language
    /// (`prefetchPreferredExternalSubtitle`); one attempt per key at a time.
    /// After a transient failure, the next attempt starts
    /// `externalSubtitleTransientRetryDelay` later: at the next request, or
    /// at once for the requests that waited for the failed one and still
    /// may — held at most `externalSubtitleRetryHoldSeconds` beyond that
    /// pause. Whatever it waits for, a request is held at most
    /// `externalSubtitleRequestHoldSeconds` from now (`releaseExternalRequests`).
    private func externalVTT(forKey key: String, isRequest: Bool, completion: @escaping (Data?) -> Void) {
        vttLock.lock()
        if let cached = vttCache[key] { vttLock.unlock(); completion(cached); return }
        // stop() ran: nothing waits (a request's handler answers 410).
        if vttClosed { vttLock.unlock(); completion(nil); return }
        let now = Self.uptime
        let waiter = ExternalVTTWaiter(deadline: isRequest ? now + Self.externalSubtitleRequestHoldSeconds : nil,
                                       completion: completion)
        if vttWaiters[key] != nil {
            // An attempt for this language is in flight (or due) — a retry
            // past its hold no longer keeps a request waiting.
            if let deadline = waiter.deadline,
               Self.externalRequestRelease(deadline: deadline, retryHoldEnd: vttRetryHoldEnds[key]) <= now {
                vttLock.unlock()
                completion(nil)
                return
            }
            vttWaiters[key]?.append(waiter)
            if let deadline = waiter.deadline { releaseExternalRequests(key: key, at: deadline, retryHold: false) }
            vttLock.unlock()
            return
        }
        guard let delay = Self.externalAttemptDelay(after: vttFailures[key], now: now,
                                                    retryInterval: Self.externalSubtitleRetryInterval,
                                                    transientAttempts: Self.externalSubtitleTransientAttempts,
                                                    transientDelay: Self.externalSubtitleTransientRetryDelay),
              externalSubtitle(forKey: key) != nil else {
            vttLock.unlock()
            completion(nil)
            return
        }
        vttWaiters[key] = [waiter]
        let holdEnd = vttFailures[key]?.kind == .transient ? now + delay + Self.externalSubtitleRetryHoldSeconds : nil
        vttRetryHoldEnds[key] = holdEnd
        if let deadline = waiter.deadline { releaseExternalRequests(key: key, at: deadline, retryHold: false) }
        if let end = holdEnd { releaseExternalRequests(key: key, at: end, retryHold: true) }
        vttLock.unlock()
        startExternalAttempt(key: key, after: delay)
    }

    /// At `time` (uptime) — a request's deadline, or the end of a retry's
    /// hold (`retryHold`) — answers with nil, the empty WebVTT, every
    /// request held for `key`'s attempt whose release
    /// (`externalRequestRelease`) is due by then. The attempt goes on: its
    /// file, if it comes, is cached. A request answered meanwhile (its
    /// attempt ended, `stop()` ran) no longer waits: nothing is answered
    /// twice, and nothing after `stop()`. One-shot timer, 50 ms leeway.
    private func releaseExternalRequests(key: String, at time: TimeInterval, retryHold: Bool) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        timer.schedule(deadline: .now() + max(0, time - Self.uptime), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            // One shot (and the handler lets go of the timer it retains).
            timer.cancel()
            guard let self = self else { return }
            self.vttLock.lock()
            let holdEnd = self.vttRetryHoldEnds[key]
            let due = { (waiter: ExternalVTTWaiter) -> Bool in
                waiter.deadline.map { Self.externalRequestRelease(deadline: $0, retryHoldEnd: holdEnd) <= time } ?? false
            }
            let waiting = self.vttWaiters[key] ?? []
            let released = waiting.filter(due)
            if !released.isEmpty { self.vttWaiters[key] = waiting.filter { !due($0) } }
            self.vttLock.unlock()
            guard !released.isEmpty else { return }
            print("[Remux] sub_\(key).vtt: " + (retryHold
                ? "the OpenSubtitles retry takes longer than " + String(format: "%g s", Self.externalSubtitleRetryHoldSeconds)
                : "no OpenSubtitles file " + String(format: "%g s", Self.externalSubtitleRequestHoldSeconds) + " after the request")
                + ": an empty WebVTT for the \(released.count) request(s) waiting, the download goes on")
            released.forEach { $0.completion(nil) }
        }
        timer.resume()
    }

    /// Downloads and converts `key`'s file `delay` s from now for its
    /// waiters (`vttWaiters`), then `finishExternalAttempt`.
    private func startExternalAttempt(key: String, after delay: TimeInterval) {
        guard delay <= 0 else {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.startExternalAttempt(key: key, after: 0)
            }
            return
        }
        guard !isStopped, let subtitle = externalSubtitle(forKey: key) else {
            finishExternalAttempt(key: key, data: nil, failure: nil)
            return
        }
        noteSubtitleChoice(subtitle, key: key)
        // MicroDVD files are timed in frames: the remuxed video's own frame
        // rate beats OpenSubtitles' MovieFPS (which describes the release the
        // subtitle was made for).
        let videoFrameRate = session?.video?.frameRate
        // One file per language: two languages whose downloads suggest the
        // same file name must not overwrite each other.
        let directory = outputDir
        let download: (@escaping (URL?, NSError?) -> Void) -> Void = { done in
            // A local file (`readsLocalSubtitleFiles`): read as if downloaded.
            if Self.readsLocalSubtitleFiles, let url = URL(string: subtitle.link), url.isFileURL {
                done(FileManager.default.fileExists(atPath: url.path) ? url : nil, nil)
                return
            }
            PopcornKit.downloadSubtitleFile(subtitle.link, fileName: "sub_\(key)", downloadDirectory: directory, completion: done)
        }
        download { [weak self] fileURL, error in
            DispatchQueue.global(qos: .userInitiated).async {
                // Stopped meanwhile (the player closed during the download):
                // the download recreated the output directory `stop()`
                // deletes — delete it again.
                guard let self = self, !self.isStopped else {
                    try? FileManager.default.removeItem(at: directory)
                    self?.finishExternalAttempt(key: key, data: nil, failure: nil)
                    return
                }
                // Another row became the pick meanwhile (the moviehash
                // answer): this one is not served — the attempt starts over
                // with the new pick, for the same waiters.
                if let current = self.externalSubtitle(forKey: key), current.link != subtitle.link {
                    print("[Subtitles] sub_\(key): '\(Self.releaseLabel(subtitle))' fetched, but "
                          + "'\(Self.releaseLabel(current))' is the pick now: fetched instead")
                    self.startExternalAttempt(key: key, after: 0)
                    return
                }
                guard let fileURL = fileURL else {
                    let reason = error.flatMap { error in
                        Self.rejectedHTTPStatus(error).map { "HTTP \($0)" } ?? Self.urlErrorCode(in: error).map { "URL error \($0)" }
                    }
                    self.finishExternalAttempt(key: key, data: nil, failure: (Self.externalDownloadFailure(error),
                        "OpenSubtitles download failed (\(subtitle.ISO639)\(reason.map { ", " + $0 } ?? ""))"))
                    return
                }
                guard let raw = try? Data(contentsOf: fileURL) else {
                    self.finishExternalAttempt(key: key, data: nil,
                                               failure: (.transient, "OpenSubtitles file unreadable (\(subtitle.ISO639))"))
                    return
                }
                // Encoding (SubEncoding / BOM / language code page), format
                // (SRT, MicroDVD, SubViewer, ASS…) → cues → WebVTT, without the
                // converter's MPEGTS:0 map: the right one is added below. The
                // cues are kept for the automatic sync, which retimes them.
                let cues = SubtitleConversion.decodeText(raw, encodingHint: subtitle.encoding, languageHint: subtitle.ISO639)
                    .map { SubtitleConversion.parse($0, format: SubtitleConversion.format(fromHint: subtitle.format),
                                                    frameRate: videoFrameRate ?? subtitle.frameRate ?? 23.976) } ?? []
                guard !cues.isEmpty else {
                    self.finishExternalAttempt(key: key, data: nil,
                                               failure: (.definitive, "OpenSubtitles file not convertible (\(subtitle.ISO639), \(subtitle.format ?? "?"))"))
                    return
                }
                // Read now: segment 0 — the timeline's start — exists (AVPlayer
                // asks for a .vtt after the master playlist, and the preferred
                // file is fetched ahead of it only once segment 0 exists).
                let start90k = self.session?.timelineStart90k ?? 0
                let vtt = SubtitleConversion.makeWebVTT(cues)
                let generation = self.finishExternalAttempt(key: key, data: Data(Self.withTimestampMap(vtt, mpegts: start90k).utf8),
                                                            failure: nil, link: subtitle.link)
                // After the file is cached: a retimed version replaces it. A
                // new row's file (`applyMovieHashMatches`) starts it over.
                // A speed ratio the row supports (its release's frame rate
                // against the video's, a last cue past the film's end) is
                // tried from the first estimate; any other only once ten
                // minutes of reference are known. Frame-based files (MicroDVD,
                // most ".sub") were timed with the video's own rate above.
                let length = self.session?.playlistDurationSeconds ?? 0
                let frameBased = SubtitleConversion.format(fromHint: subtitle.format) == .microDVD
                    || subtitle.format?.lowercased() == "sub"
                let prior = SubtitleSyncAligner.priorRatios(subtitleFrameRate: frameBased ? nil : subtitle.frameRate,
                                                            videoFrameRate: videoFrameRate,
                                                            lastCue: cues.last?.start, duration: length > 0 ? length : nil)
                self.subtitleSync?.register(key: key, language: Self.bcp47(for: subtitle), cues: cues, generation: generation,
                                            ratioPrior: prior,
                                            source: "'\(Self.releaseLabel(subtitle))'" + (subtitle.fileId.map { " (OpenSubtitles file \($0))" } ?? ""))
            }
        }
    }

    /// The end of an attempt for `key`: caches the file, or records the
    /// failure (`failure`: its kind and log text; nil when the remux was
    /// stopped or the key withdrawn: nothing recorded) — then answers the
    /// waiters, except that after a transient failure below
    /// `externalSubtitleTransientAttempts` in a row the HTTP requests whose
    /// own deadline ends after the next attempt's start
    /// (`externalRequestWaitsForRetry`) stay held for it,
    /// `externalSubtitleTransientRetryDelay` later
    /// (`externalSubtitleRetryHoldSeconds` at most beyond that pause, never
    /// past their deadline).
    ///
    /// `link`: the row whose file `data` is. A file of another row than the
    /// one cached (`applyMovieHashMatches`) raises the key's generation and,
    /// when a player requested the previous one, tells the owner
    /// (`onExternalSubtitleRetimed`). A failure while a file is cached (a
    /// replacement that could not be fetched) keeps that file and records
    /// nothing. Returns the key's generation.
    @discardableResult
    private func finishExternalAttempt(key: String, data: Data?,
                                       failure: (kind: ExternalSubtitleFailure, text: String)?,
                                       link: String? = nil) -> Int {
        vttLock.lock()
        let now = Self.uptime
        var record: ExternalSubtitleFailureRecord?
        var replacedServedFile = false
        if let data = data {
            let previous = vttFetchedLinks[key]
            if (previous != nil && previous != link) || vttReplacements.contains(key) {
                vttGenerations[key, default: 0] += 1
                replacedServedFile = vttServedKeys.contains(key)
            }
            vttReplacements.remove(key)
            vttCache[key] = data
            vttFetchedLinks[key] = link
            vttFailures[key] = nil
        } else if let failure = failure, vttCache[key] != nil {
            vttReplacements.remove(key)
            print("[Subtitles] sub_\(key): the new pick could not be had (\(failure.text)) — the file served so far stays")
        } else if let failure = failure {
            let previous = vttFailures[key].flatMap { $0.kind == .transient ? $0.transientInARow : nil } ?? 0
            record = ExternalSubtitleFailureRecord(at: now, kind: failure.kind,
                                                   transientInARow: failure.kind == .transient ? previous + 1 : 0)
            vttFailures[key] = record
        }
        vttRetryHoldEnds[key] = nil
        let mayRetry = !vttClosed && record.map {
            $0.kind == .transient && $0.transientInARow < Self.externalSubtitleTransientAttempts
        } == true
        var answered: [ExternalVTTWaiter] = []
        var held: [ExternalVTTWaiter] = []
        for waiter in vttWaiters.removeValue(forKey: key) ?? [] {
            if mayRetry, let deadline = waiter.deadline,
               Self.externalRequestWaitsForRetry(deadline: deadline, failedAt: now,
                                                 retryDelay: Self.externalSubtitleTransientRetryDelay) {
                held.append(waiter)
            } else {
                answered.append(waiter)
            }
        }
        let retry = !held.isEmpty
        if retry {
            let holdEnd = now + Self.externalSubtitleTransientRetryDelay + Self.externalSubtitleRetryHoldSeconds
            vttWaiters[key] = held
            vttRetryHoldEnds[key] = holdEnd
            releaseExternalRequests(key: key, at: holdEnd, retryHold: true)
        }
        let answeredRequests = answered.filter(\.isRequest).count
        let firstFailure = record != nil && vttLoggedFailures.insert(key).inserted
        let generation = vttGenerations[key, default: 0]
        // A replacement that failed answers with the file kept.
        let answer = data ?? vttCache[key]
        vttLock.unlock()
        if replacedServedFile {
            print("[Subtitles] sub_\(key).vtt: the new pick is served from now on — the player's item is rebuilt if it shows it")
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isStopped else { return }
                self.onExternalSubtitleRetimed?(key)
            }
        }
        if let record = record, let failure = failure {
            let pause = String(format: "%g s", Self.externalSubtitleTransientRetryDelay)
            let empty = "an empty WebVTT (no subtitles), the download is retried after "
                + "\(Int(Self.externalSubtitleRetryInterval)) s at the earliest"
            if firstFailure {
                // The line naming the language, once per key. Listed by a
                // served master: AVPlayer may ask for it; else the masters
                // leave a definitive failure out (`externalRenditions`).
                let listed = stateLock.withLock { lockedAdvertisedExternalKeys.contains(key) }
                print("[Remux] \(failure.text): " + (record.kind == .transient
                    ? "temporary — sub_\(key) stays listed and is tried again \(pause) later for a request of it "
                        + "(\(Self.externalSubtitleTransientAttempts) attempts in a row at most, then like a definitive failure)"
                    : listed
                        ? "sub_\(key).vtt is served as " + empty
                        : "sub_\(key) is left out of the master playlists served from now on (no OpenSubtitles rendition in that language)"))
            } else if !mayRetry && answeredRequests > 0 {
                print("[Remux] sub_\(key).vtt: OpenSubtitles failed again"
                      + (record.kind == .transient ? " (\(record.transientInARow) attempts in a row)" : ", definitively")
                      + " — " + empty)
            }
            if mayRetry && answeredRequests > 0 {
                print("[Remux] sub_\(key).vtt: an empty WebVTT for the \(answeredRequests) request(s) waiting whose "
                      + String(format: "%g s", Self.externalSubtitleRequestHoldSeconds)
                      + " hold ends before another attempt could start")
            }
            if retry {
                print("[Remux] sub_\(key).vtt: another OpenSubtitles attempt in \(pause) for the \(held.count) request(s) waiting")
            }
        }
        if retry { startExternalAttempt(key: key, after: Self.externalSubtitleTransientRetryDelay) }
        answered.forEach { $0.completion(answer) }
        return generation
    }

    /// External files are timed from the movie's start, while AVPlayer's
    /// clock starts at 0 on the first frame, i.e. at the media time
    /// `mpegts` (90 kHz: the session's `timelineStart90k` — 600 s for a file
    /// cut with ffmpeg -copyts, ~0 normally). Maps the file's local 0 there;
    /// any map already present is replaced (see `HLSPlaylists.withTimestampMap`).
    static func withTimestampMap(_ vtt: String, mpegts: Int64 = 0) -> String {
        HLSPlaylists.withTimestampMap(vtt, mpegts: mpegts)
    }

    // MARK: - The subtitles made for this file (SubtitleMatching)

    /// `applyMovieHashMatches`: each language whose pick changed is handled
    /// as `SubtitleMatching.lateReplacement` decides. Work queue.
    private func replaceExternalSubtitlesForHashMatches() {
        guard !isStopped else { return }
        for entry in subtitles {
            let key = Self.externalKey(for: entry)
            guard let chosen = externalSubtitle(forKey: key) else { continue }
            var starts = false
            let (decision, fetchedLink): (SubtitleMatching.LateReplacement, String?) = vttLock.withLock {
                guard !vttClosed else { return (.keep, nil) }
                let fetched = vttCache[key] != nil ? vttFetchedLinks[key] : nil
                let decision = SubtitleMatching.lateReplacement(fetchedLink: fetched, chosenLink: chosen.link,
                                                                servedToPlayer: vttServedKeys.contains(key),
                                                                failed: fetched == nil && vttFailures[key] != nil)
                // One attempt per key at a time: one in flight is redone
                // with the new pick when it ends (`startExternalAttempt`).
                if case .replace = decision, vttWaiters[key] == nil {
                    if vttCache[key] == nil {
                        vttFailures[key] = nil
                        vttLoggedFailures.remove(key)
                        vttReplacements.insert(key)
                    }
                    vttWaiters[key] = []
                    starts = true
                }
                return (decision, fetched)
            }
            let label = "'\(Self.releaseLabel(chosen))' (\(choiceReason(chosen)))"
            switch decision {
            case .keep:
                continue
            case .takeOnNextFetch:
                print("[Subtitles] sub_\(key): \(label) is the pick now — fetched when needed")
            case .replace(let notify):
                let previous = fetchedLink.flatMap { link in entry.allRows.first { $0.link == link } }.map(Self.releaseLabel)
                print("[Subtitles] sub_\(key): \(label) replaces " + (previous.map { "'\($0)'" } ?? (fetchedLink != nil ? "the file served so far" : "the file that failed"))
                      + (notify ? " — the player requested the old one" : "") + (starts ? ", fetched now" : ", after the fetch in flight"))
            }
            if starts { startExternalAttempt(key: key, after: 0) }
        }
    }

    /// Logs, once per key and row, a pick that is not the plain score's.
    private func noteSubtitleChoice(_ subtitle: Subtitle, key: String) {
        guard let entry = subtitles.first(where: { Self.externalKey(for: $0) == key }), entry.link != subtitle.link,
              vttLock.withLock({ vttNotedChoices.insert(subtitle.link).inserted }) else { return }
        print("[Subtitles] sub_\(key): '\(Self.releaseLabel(subtitle))' (\(choiceReason(subtitle))) "
              + "rather than the most popular '\(Self.releaseLabel(entry))'")
    }

    private func choiceReason(_ subtitle: Subtitle) -> String {
        let (names, hashRows) = stateLock.withLock { (lockedReleaseNames, lockedHashMatches) }
        return SubtitleMatching.reason(for: subtitle, file: subtitleFileContext(releaseNames: names), hashRows: hashRows)
    }

    static func releaseLabel(_ subtitle: Subtitle) -> String {
        subtitle.releaseName ?? subtitle.fileName ?? subtitle.link
    }

    // MARK: - Automatic subtitle sync

    /// The automatic sync retimed `key`'s file (`SubtitleAutoSync.onApply`,
    /// its queue): from now on `sub_{key}.vtt` serves `cues` — same URI, so
    /// an item rebuilt on it keeps the user's selection. The cues moved
    /// themselves (a negative offset can't go through X-TIMESTAMP-MAP, which
    /// is clamped at 0); the map stays the session's.
    /// `generation`: the file version the cues were registered with — the
    /// retimed cues of a file another row's replaced are dropped.
    private func applySubtitleSync(key: String, generation: Int, cues: [SubtitleCue]) {
        let start90k = session?.timelineStart90k ?? 0
        let data = Data(Self.withTimestampMap(SubtitleConversion.makeWebVTT(cues), mpegts: start90k).utf8)
        let replaced: Bool = vttLock.withLock {
            guard !vttClosed, vttCache[key] != nil, vttGenerations[key, default: 0] == generation else { return false }
            vttCache[key] = data
            return true
        }
        guard replaced else { return }
        print("[SubSync] sub_\(key).vtt: the retimed file is served from now on (\(cues.count) cues)")
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.onExternalSubtitleRetimed?(key)
        }
    }

    /// Pump queue, before pumping: what the session copies for the sync.
    private func prepareSubtitleSyncMaterial(_ session: MKVToHLSRemuxSession) {
        guard let sync = subtitleSync else { return }
        session.collectsSyncMaterial = sync.wantsMaterial
        session.collectsSyncAudio = sync.wantsAudio
    }

    /// Pump queue, after pumping: hands what the session copied to the sync's queue.
    private func feedSubtitleSync(_ session: MKVToHLSRemuxSession) {
        guard let sync = subtitleSync else { return }
        let material = session.takeSyncMaterial()
        guard !material.isEmpty else { return }
        sync.ingest(material, timelineStart: Double(session.timelineStart90k) / 90_000)
    }

    #if DEBUG
    /// `-PTDebugExternalSubtitle "<path of a subtitle file>@<language code>"`:
    /// the remux serves that file as the OpenSubtitles subtitle of that
    /// language (as if the search had returned it, whatever it returned for
    /// that language), flagged DEFAULT; the players select it once
    /// (`PlaybackLanguagePreferences.debugSelectExternalSubtitle`). With `-PTDebugSubtitleSyncQuick YES`
    /// the automatic sync runs on the 30 s test clip schedule
    /// (`SubtitleAutoSyncSchedule.quick`). End-to-end checks of the sync.
    static var debugExternalSubtitle: Subtitle? {
        guard let spec = UserDefaults.standard.string(forKey: "PTDebugExternalSubtitle"),
              let at = spec.lastIndex(of: "@") else { return nil }
        let path = String(spec[..<at]), language = String(spec[spec.index(after: at)...])
        guard !path.isEmpty, !language.isEmpty else { return nil }
        let name = Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
        return Subtitle(language: name, link: URL(fileURLWithPath: path).absoluteString, ISO639: language, rating: 0,
                        format: (path as NSString).pathExtension)
    }

    /// The language of `debugExternalSubtitle`.
    static var debugExternalSubtitleLanguage: String? { debugExternalSubtitle?.ISO639 }

    /// `list` with `debugExternalSubtitle` in place of its language's entry.
    private static func withDebugExternalSubtitle(_ list: [Subtitle]) -> [Subtitle] {
        guard let injected = debugExternalSubtitle else { return list }
        return [injected] + list.filter { externalKey(for: $0) != externalKey(for: injected) }
    }

    /// The schedule `-PTDebugSubtitleSyncQuick YES` asks for, nil without it.
    private static var debugSubtitleSyncSchedule: SubtitleAutoSyncSchedule? {
        UserDefaults.standard.bool(forKey: "PTDebugSubtitleSyncQuick") ? .quick : nil
    }
    #endif

    // MARK: - Pump

    /// The session's options (internal for the tests).
    func makeOptions() -> MKVToHLSRemuxSession.Options {
        var options = MKVToHLSRemuxSession.Options()
        options.releaseTaggedAtmos = isAtmos
        options.releaseHintsHDR = releaseHintsHDR
        let storedMode = DolbyVisionPlaybackMode.stored()
        let displayDV = DolbyVisionPlaybackMode.automaticKeepsDolbyVision(
            displayTakesDolbyVision: PlaybackCapabilities.current.dolbyVision,
            decodesDolbyVision: PlaybackCapabilities.decodesDolbyVision,
            rendersOnDevice: DolbyVisionPlaybackMode.rendersOnDevice)
        options.dolbyVisionMode = storedMode.resolved(displaySupportsDolbyVision: displayDV)
        #if os(tvOS) || os(macOS)
        // HDR10+ made from the Dolby Vision 8.1 RPUs: the Apple TV 4K (3rd
        // generation and later) sends it to an HDR10+ TV; on the Mac it is
        // the same stream a file carrying its own HDR10+ gives (cdm4), which
        // the Mac's own tone mapping can use. iOS keeps a file's own HDR10+
        // only.
        options.hdr10PlusFromDolbyVision = true
        #endif
        if storedMode == .automatic {
            print("[Remux] Dolby Vision 8.1: automatic → \(options.dolbyVisionMode.title) "
                  + "(display: \(PlaybackCapabilities.displayHDRFormats.joined(separator: ", ")))")
        }
        options.preferredAudioLanguages = preferredAudioLanguages
        options.preferredSubtitleLanguages = preferredSubtitleLanguages
        options.subtitleLanguagesWhileHearing = subtitleLanguagesWhileHearing
        // An untagged audio track named "VFF" is French (`defaultAudio`).
        options.trackNameLanguage = { PlaybackLanguagePreferences.languageCode(inTrackName: $0) }
        return options
    }

    /// The input file is final. No streamer from the start = a local / already
    /// downloaded file. Otherwise only a COMPLETE download counts:
    /// `totalProgress` is libtorrent's progress_ppm / 1e6 and reaches exactly
    /// 1.0 once every wanted piece is verified (PopcornTorrent's finished
    /// alert also sets 1); at 0.999 up to 0.1 % of the file — tens of MB on a
    /// 4K remux — can still be zero-filled, and `markInputComplete()` would
    /// make the demuxer take those holes for data (corrupt frames, early
    /// finish that truncates the movie). A streamer that was handed in and
    /// has since been released does not count as complete either.
    ///
    /// After a jump, in both storage modes, the rule is the pass's own:
    /// everything from where it reads to the end of the file is on disk. In
    /// full mode `totalProgress` would make the end of a resumed film wait
    /// for the whole head the resume skipped. It is asked again at every tick
    /// (`tick`), and a jump takes it back (`MKVToHLSRemuxSession.jump`): zeros
    /// are « not downloaded yet » again as soon as the pass reads elsewhere.
    private var isInputComplete: Bool {
        guard let torrent = torrent else { return !stateLock.withLock { lockedHadStreamer } }
        if let session = lockedSessionValue, session.hasJumped {
            if torrent.isFileComplete() { return true }
            let size = torrent.fileSize()
            let reader = session.consumedInputOffset
            return size > 0 && reader > 0 && torrent.firstMissingOffset(reader) >= size
        }
        // Bounded mode: every byte the demuxer will still read is on disk —
        // from its position (`consumedInputOffset`, strictly forward: it never
        // reads below it again) to the end of the file. Pieces below were
        // deleted, so `isFileComplete` alone never gets there, and the last
        // segment is only cut by `finish()` (report_4 B5 "once [reader, EOF)
        // is all present"). PopcornTorrent never drops a piece of that range
        // once it is all on disk (`piecesToDrop`): zeros read from then on are
        // real data. Its read position is the remux's (`reportReadPosition`,
        // after every tick). `totalProgress` there is the share downloaded
        // once, which says nothing about what is still on disk.
        if isStorageBounded {
            if torrent.isFileComplete() { return true }
            guard let session = lockedSessionValue, session.isHeaderParsed else { return false }
            let size = torrent.fileSize()
            let reader = session.consumedInputOffset
            return size > 0 && reader > 0 && torrent.firstMissingOffset(reader) >= size
        }
        return torrent.totalProgress() >= 1.0
    }

    /// Segments in one lookahead window (`lookaheadSeconds` on the target
    /// grid): the window within which `lookaheadAnchor` keeps a request
    /// older than the owner's latest report.
    static func lookaheadSegments(targetDuration: Double) -> Int {
        max(1, Int((lookaheadSeconds / max(0.5, targetDuration)).rounded(.up)))
    }

    /// One past the last segment the pump may write for `anchor` (pure):
    /// every segment that starts less than `lookahead` after the anchor's
    /// start on the player timeline `durations` (`playerTimeline`; past its
    /// end, the target grid), at least the anchor itself. All of them lie in
    /// the region the disk budget protects around the anchor, [start −
    /// 3 min, start + L] (`evictionVictims`) — also when segments are longer
    /// than the target (a long GOP is one segment): a pump step never writes
    /// what the next eviction pass deletes. anchor + `lookaheadSegments` on
    /// a regular target grid.
    static func lookaheadLimit(anchor: Int, durations: [Double], targetDuration: Double,
                               lookahead: Double = RemuxPlayback.lookaheadSeconds) -> Int {
        let first = max(0, anchor)
        let target = max(0.5, targetDuration)
        var start = segmentStart(index: first, durations: durations, targetDuration: target)
        let end = start + max(0, lookahead)
        var limit = first
        while start < end {
            start += limit < durations.count ? max(0, durations[limit]) : target
            limit += 1
        }
        return max(first + 1, limit)
    }

    /// The segment the lookahead is anchored on (the pump may write up to
    /// `lookaheadLimit`, and keeps bursting until anchor + 3):
    /// the furthest of the segments covering `played` and `wanted` (on the
    /// player timeline `durations`, `playerTimeline`) and of the requested
    /// segments that are still wanted. A request is still wanted
    /// while it is recent (`requestAnchorLifetime`, at `now`) and, once the
    /// owner reports positions (`reportedAt`), either newer than its latest
    /// report or within one lookahead window of the segment of `wanted`
    /// (`played` when `wanted` is nil): a report of a position far below a
    /// stale far request supersedes it at once. Without reports, recency
    /// alone decides. `requests`: segment index → uptime of its latest
    /// request. 0 when nothing is known.
    static func lookaheadAnchor(played: Double?, wanted: Double?, reportedAt: TimeInterval?,
                                requests: [Int: TimeInterval], now: TimeInterval,
                                durations: [Double], targetDuration: Double) -> Int {
        func segment(_ seconds: Double) -> Int {
            segmentIndex(coveringPlayerSeconds: seconds, durations: durations, targetDuration: targetDuration)
        }
        var anchor = 0
        if let played = played { anchor = max(anchor, segment(played)) }
        if let wanted = wanted { anchor = max(anchor, segment(wanted)) }
        let reference = (wanted ?? played).map(segment)
        let window = lookaheadSegments(targetDuration: targetDuration)
        for (index, at) in requests where index > anchor && now - at <= requestAnchorLifetime {
            if let reportedAt = reportedAt, at <= reportedAt, let reference = reference, index > reference + window {
                continue // superseded by the owner's latest report
            }
            anchor = index
        }
        return anchor
    }

    /// `lookaheadAnchor` on the current state, on the player timeline
    /// (`playerTimeline`; drops the requests that aged out).
    private func currentLookaheadAnchor(_ session: MKVToHLSRemuxSession) -> Int {
        currentLookaheadAnchor(durations: Self.playerTimeline(session), targetDuration: session.targetDuration)
    }

    /// `lookaheadAnchor` on the current state with these player-timeline
    /// `durations` (drops the requests that aged out).
    private func currentLookaheadAnchor(durations: [Double], targetDuration: Double) -> Int {
        let now = Self.uptime
        let (played, wanted, reportedAt, requests) = stateLock.withLock {
            () -> (Double?, Double?, TimeInterval?, [Int: TimeInterval]) in
            lockedRecentRequests = lockedRecentRequests.filter { now - $0.value <= Self.requestAnchorLifetime }
            return (lockedPlayedSeconds, lockedWantedSeconds, lockedPositionsReportedAt, lockedRecentRequests)
        }
        return Self.lookaheadAnchor(played: played, wanted: wanted, reportedAt: reportedAt, requests: requests,
                                    now: now, durations: durations, targetDuration: targetDuration)
    }

    /// One pump tick (pump queue). `timer`: the pump timer's own tick, once a
    /// second; false for a tick started ahead of it (an explicit jump, a
    /// position reported in a hole: `scheduleTick`), which does not count
    /// toward the rules written in ticks (the idle ticks before `finish()`,
    /// the waits of `prepare`, the subtitles hold of `onReady`).
    private func tick(timer: Bool = true) {
        guard !isStopped, !failed, failureReason == nil else { return }
        if firstTickAt == nil { firstTickAt = Self.uptime }
        expireResumePreparation()
        if lockedSessionValue == nil {
            do {
                let created = try MKVToHLSRemuxSession(inputFile: inputFile, outputDirectory: outputDir, options: makeOptions())
                stateLock.withLock { lockedSession = created }
            } catch {
                if timer { waitingTicks += 1 }
                if waitingTicks > 90 { fail("Remux : fichier vidéo introuvable") }
                return
            }
        }
        guard let session = lockedSessionValue else { return }
        var inputComplete = isInputComplete
        if inputComplete {
            session.markInputComplete()
        } else if session.hasJumped {
            // The pass may have been moved since this was last true.
            session.setInputComplete(false)
        }
        noteInputComplete(session, inputComplete)
        prepareSubtitleSyncMaterial(session)

        if !prepared {
            switch session.prepare() {
            case .ready:
                prepared = true
                subtitleSync?.configure(
                    tracks: session.subtitleRenditions.map {
                        .init(index: $0.index, name: $0.name, isForced: $0.isForced, isCommentary: $0.isCommentary)
                    },
                    audio: session.syncAudioSource)
            case .unsupported(let reason):
                // P0: never leave AVPlayer spinning on something it can't
                // play — the caller switches to VLC right away.
                fail(reason)
                return
            case .needMoreData:
                if timer {
                    waitingTicks += 1
                    if inputComplete { stalledCompleteTicks += 1 }
                }
                if !session.isHeaderParsed && waitingTicks > 90 {
                    fail("Remux : en-têtes MKV illisibles")
                } else if waitingTicks > 240 || stalledCompleteTicks > 3 {
                    fail("Remux : aucune image vidéo exploitable")
                }
                return
            }
        }

        // Native jumps: what the session can do, the prepared resume, a jump
        // that failed, a provisional one to commit or undo. Nothing of it does
        // anything in a session that neither jumped nor has a resume prepared.
        retireHolesIfJumpsAreOver(session)
        logJumpCapability(session)
        applyResumePreparation(session)
        checkPumpedResume(session)
        if haltIfJumpFailed(session) { return }
        resolveProvisionalJump(session)
        if stateLock.withLock({ lockedExplicitJump != nil }), session.playerTimelineDurations() == nil, canJump(session) {
            // An explicit jump before any playlist was served: its target is a
            // segment of the planned list, which is the list from now on.
            session.freezePlaylistFromPlan()
        }

        // Pump. Normal budget: 6 segments per tick (a mostly-downloaded file
        // must not remux in one giant I/O burst that starves AVPlayer's own
        // reads); while the anchor (a seek or resume target, a request past
        // the frontier) is ahead of what exists, keep going for up to ~0.8 s
        // per tick. Never past the lookahead limit (disk use). Held requests
        // are resolved as soon as their segment is committed. The disk budget
        // is enforced before the first write and after every step, so a
        // pump-ahead on a tight disk deletes what it skips as it writes it. A
        // write that failed (disk full: another writer, the torrent) gets a
        // fresh budget evaluation and an eviction pass at once, and again
        // before its retry at the next tick (`maxWriteAttempts` ticks in all).
        // The anchor is re-evaluated after every step: a report that
        // supersedes a far request stops a burst toward it at once. An anchor
        // the pump writes toward, or whose whole lookahead is written already,
        // raises the sticky budget anchor (`stickyBudgetAnchor`).
        // The target is read afresh at every step: the session may settle it
        // when it cuts segment 0.
        // What each step does is `RemuxRunPlanner.step`'s answer: hold at the
        // lookahead limit, pump at the cursor, or move the pass (`performJump`)
        // — in a session that can't jump and never did, the first two, exactly
        // as before the session could jump.
        let tickStart = Date()
        var anchor = currentLookaheadAnchor(session)
        enforceDiskBudget(.pump, forceEvaluation: session.isWaitingToWrite, anchor: anchor)
        var produced = 0
        var heldAtLimit = false
        // The last `pump` stopped at its input budget, with more input to
        // read (`MKVToHLSRemuxSession.stoppedAtInputBudget`): not the end of
        // what is there — the loop goes on within the tick's 0.8 s, and such
        // a tick is not idle.
        var moreInput = false
        var jumps = 0
        while true {
            let before = session.nextSegmentIndex
            let durations = Self.playerTimeline(session)
            let limit = Self.lookaheadLimit(anchor: anchor, durations: durations, targetDuration: session.targetDuration)
            var step = plannedStep(session, next: before, durations: durations, anchor: anchor, limitAnchor: limit,
                                   allowsJump: jumps < Self.maxJumpsPerTick)
            if case .jump(let segment, let reason) = step.step {
                if makeJump(session, toSegment: segment, reason: reason, plan: step, timer: timer) {
                    jumps += 1
                    // The rule of the pass that left: the new one's is asked at the next tick.
                    inputComplete = false
                    anchor = currentLookaheadAnchor(session)
                    continue
                }
                // Not now (the gate, a refusal): what the pump does without a
                // jump — on in file order, or wait.
                step = plannedStep(session, next: before, durations: durations, anchor: anchor, limitAnchor: limit,
                                   allowsJump: false)
            } else {
                jumpGate.reset()
            }
            guard case .pump(let most) = step.step else {
                heldAtLimit = true
                raiseStickyAnchor(to: anchor)
                break
            }
            let count = session.pump(maxNewSegments: most)
            produced += count
            moreInput = session.stoppedAtInputBudget
            if count > 0 {
                raiseStickyAnchor(to: anchor)
                resolveHeldRequestsSoon()
            }
            if session.isWaitingToWrite {
                enforceDiskBudget(.pump, forceEvaluation: true, anchor: anchor)
                break
            }
            if count == 0 && !moreInput { break }
            anchor = currentLookaheadAnchor(session)
            enforceDiskBudget(.pump, anchor: anchor)
            let written = session.nextSegmentIndex
            if produced >= 6 && written >= anchor + 3 { break }
            if Date().timeIntervalSince(tickStart) > 0.8 { break }
        }
        feedSubtitleSync(session)
        // The first two segments may just have been written: the torrent is
        // turned to a prepared resume in this tick's report.
        logJumpCapability(session)
        applyResumePreparation(session)
        reportReadPosition(session)
        if timer { refreshWaitProgress(session) }
        if let reason = session.writeFailure {
            retireHolesIfJumpsAreOver(session)
            haltAfterWriteFailure(reason)
            return
        }
        if haltIfJumpFailed(session) { return }
        if trackJumpWait(session, produced: produced, moreInput: moreInput, timer: timer) { return }
        updateWaitNudge(session)

        var progress = session.progress
        if !progress.finished {
            // Ticks held at the lookahead limit or retrying a failed write
            // say nothing about the input being exhausted: not idle (else a
            // complete file would be finished long before its end). Nor does a
            // tick that moved the pass, or one that was not the timer's.
            if heldAtLimit || session.isWaitingToWrite || moreInput || jumps > 0 {
                idleTicks = 0
            } else if timer {
                idleTicks = produced == 0 ? idleTicks + 1 : 0
            } else if produced > 0 {
                idleTicks = 0
            }
            // The film's end is written by the pass that reaches the end of the
            // input AT the high-water mark: one filling a hole below it stops at
            // the first segment that exists (`finish()` there would end the
            // session without its end).
            if inputComplete && idleTicks >= 3 && session.nextSegmentIndex == progress.segmentsWritten {
                session.finish()
                feedSubtitleSync(session)
                subtitleSync?.inputFinished(duration: session.playlistDurationSeconds)
                // A jump whose keyframe the input never had (an index that lies
                // about the last one): failed, not a film that ends there.
                if haltIfJumpFailed(session) { return }
                progress = session.progress
                stateLock.withLock { lockedFinished = true }
                if session.hasJumped { logResume("tail written (\(progress.segmentsWritten) segments)") }
                retireHolesIfJumpsAreOver(session)
                // With holes left, the pump goes on: a pass fills one when
                // playback goes back into it.
                if currentHoles(session).isEmpty || !canJump(session) {
                    stateLock.withLock { pumpTimer?.cancel(); pumpTimer = nil }
                }
                if let reason = session.writeFailure {
                    haltAfterWriteFailure(reason)
                    return
                }
                // Any tail filler the list needs exists now, and anything past
                // the list's end never will.
                resolveHeldRequestsSoon()
                if progress.segmentsWritten == 0 {
                    fail("Remux : aucun segment produit")
                    return
                }
            }
        } else if timer, session.hasJumped, currentHoles(session).isEmpty,
                  session.nextSegmentIndex == progress.segmentsWritten {
            // The end is written and the last hole filled (or given up): done.
            stateLock.withLock { pumpTimer?.cancel(); pumpTimer = nil }
        }

        fireReadyIfDue(countsHoldTick: timer)
    }

    /// Jumps one tick makes at most (a move, then the move over what exists
    /// it leads to; the rest waits for the next tick).
    static let maxJumpsPerTick = 4

    /// How long (s) `onReady` may wait for the preferred-language
    /// OpenSubtitles file beyond the `externalSubtitlesPending` hold — only
    /// while that file is being fetched (`fireReadyIfDue`).
    static let readyFetchHoldSeconds: TimeInterval = 2

    /// Fires `onReady` once (pump queue) as soon as playback can start: two
    /// segments are written (one once the remux finished); a pending
    /// OpenSubtitles search had up to 5 ticks to land in the master playlist
    /// (`externalSubtitlesPending`, unless the remux finished: AVPlayer
    /// fetches it only once — only the pump's ticks, `countsHoldTick`,
    /// count); and the preferred-language OpenSubtitles file, while it is
    /// being fetched (`prefetchPreferredExternalSubtitle`), had up to
    /// `readyFetchHoldSeconds` more, so that a file which definitively can't
    /// be shown is left out of the master (`externalRenditions`). Called by
    /// every tick, when that fetch ends and when its time is up.
    private func fireReadyIfDue(countsHoldTick: Bool) {
        guard !readyFired, !failed, !isStopped, failureReason == nil, let session = lockedSessionValue else { return }
        let progress = session.progress
        let preferredKey = prefetchPreferredExternalSubtitle()
        let enough = progress.segmentsWritten >= 2 || (progress.finished && progress.segmentsWritten >= 1)
        guard enough else { return }
        // Give a pending OpenSubtitles search a few seconds to land in
        // the master playlist (fetched only once by AVPlayer).
        if externalSubtitlesPending && readyHoldTicks < 5 && !progress.finished {
            if countsHoldTick { readyHoldTicks += 1 }
            return
        }
        // Then the preferred-language file, while it downloads (a definitive
        // failure leaves it out of the master: AVFoundation may translate
        // instead).
        if let key = preferredKey, vttLock.withLock({ vttWaiters[key] != nil }) {
            if readyFetchDeadline == nil {
                let deadline = DispatchTime.now() + Self.readyFetchHoldSeconds
                readyFetchDeadline = deadline
                workQueue.asyncAfter(deadline: deadline) { [weak self] in self?.fireReadyIfDue(countsHoldTick: false) }
                print("[Remux] playback ready once the preferred OpenSubtitles file sub_\(key) is fetched "
                      + "(\(Int(Self.readyFetchHoldSeconds)) s at most)")
            }
            if let deadline = readyFetchDeadline, DispatchTime.now() < deadline { return }
            print("[Remux] the preferred OpenSubtitles file sub_\(key) is still downloading after "
                  + "\(Int(Self.readyFetchHoldSeconds)) s: the master playlist lists it anyway")
        }
        readyFired = true
        let url = URL(string: "http://127.0.0.1:\(server.port)/master.m3u8")!
        print("[Remux] playback ready: \(progress.segmentsWritten)/\(expectedSegments) segments — \(url)")
        // The `[Start]` trace: from the stream being ready to the remux
        // being playable (header, first segments, the subtitles hold).
        streamer?.startTrace?.reach(.remuxPrepare, detail: "\(progress.segmentsWritten) segment(s)")
        // `[Measure]`: how much of the file the remux read for them (its
        // header, index and first segments: the head a resume needs).
        streamer?.noteStartMeasure(.remuxReady, detail: "remux read \(session.consumedInputOffset) B of the file for "
                                   + "\(progress.segmentsWritten) segment(s)")
        for line in renditionSummary { print("[Remux]   \(line)") }
        let callback = onReady
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            callback?(url)
        }
    }

    /// Starts fetching, once, the OpenSubtitles file the master playlist
    /// flags DEFAULT (`externalRenditions`: the first preferred language,
    /// when the movie has no non-forced subtitle track of its own in it) —
    /// as soon as the list is known (`subtitles`), the session is prepared
    /// (its own tracks decide) and segment 0 exists (the conversion maps the
    /// file to the timeline's start). A definitive failure learned before a
    /// master is served leaves that file out of it; the next file in the
    /// preferred language, if any, then becomes the DEFAULT one and is
    /// fetched in turn. A transient one keeps it listed (and DEFAULT):
    /// AVPlayer's request of it tries again (`externalVTT`). The end of each
    /// fetch re-checks the ready hold (`fireReadyIfDue`).
    /// Returns the key of that DEFAULT file (nil: none). Pump queue.
    @discardableResult
    private func prefetchPreferredExternalSubtitle() -> String? {
        guard prepared, !isStopped, let session = lockedSessionValue, session.progress.segmentsWritten >= 1 else { return nil }
        let defaultAllowed = !session.subtitleRenditions.contains { $0.isDefault }
        guard let rendition = externalRenditions(defaultAllowed: defaultAllowed).first(where: { $0.isDefault }) else { return nil }
        let key = Self.externalKey(fromPath: "/" + rendition.uri, suffix: ".m3u8")
        if prefetchedExternalKeys.insert(key).inserted {
            externalVTT(forKey: key, isRequest: false) { [weak self] _ in
                guard let self = self else { return }
                self.workQueue.async { [weak self] in self?.fireReadyIfDue(countsHoldTick: false) }
            }
        }
        return key
    }

    private var lockedSessionValue: MKVToHLSRemuxSession? { stateLock.withLock { lockedSession } }

    /// A segment's files couldn't be written `maxWriteAttempts` times in a
    /// row (disk full…), or the video can't be cut into segments any more
    /// (`MKVToHLSRemuxSession.stopIfVideoCannotBeCut`: no keyframe for too
    /// long), or a jump could not be followed through (`failJump`).
    /// Before `onReady`: `onFailure` (VLC reads the torrent
    /// file itself and needs no extra disk). After it: the pump stops for
    /// good, `failureReason` is set and `onHalted(reason)` is called once on
    /// main (never after `stop()`), so the player hands over to VLC at the
    /// current position at once. What exists keeps being served; every
    /// request for a segment that will never exist gets 404 at once
    /// (`isBeyondEnd`) — held ones included — instead of being held:
    /// AVPlayer would retry those 404s for about 30 s before posting
    /// FailedToPlayToEnd (-1100). The output directory is left to `stop()`
    /// (the player stops this object when it hands off). Pump queue only.
    private func haltAfterWriteFailure(_ reason: String) {
        cancelWaitNudge("the remux halted")
        guard readyFired else {
            fail(reason)
            return
        }
        let first: Bool = stateLock.withLock {
            defer { if lockedFailureReason == nil { lockedFailureReason = reason } }
            return lockedFailureReason == nil
        }
        stateLock.withLock { pumpTimer?.cancel(); pumpTimer = nil }
        guard first else { return }
        let written = lockedSessionValue?.progress.segmentsWritten ?? 0
        print("[Remux] remux halted after playback started, at \(written) segments: \(reason)")
        resolveHeldRequestsSoon()
        // After the onReady dispatch (same main queue, FIFO).
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            self.onHalted?(reason)
        }
    }

    /// Pump queue only. Reports at most once, never after `onReady`.
    private func fail(_ message: String) {
        guard !failed, !readyFired else { return }
        failed = true
        cancelWaitNudge("the remux failed")
        stateLock.withLock { if lockedFailureReason == nil { lockedFailureReason = message } }
        print("[Remux] FAIL: \(message)")
        stop()
        // Capture the callback itself: the VLC fallback must be triggered
        // even if the owner lets go of this object meanwhile.
        let callback = onFailure
        DispatchQueue.main.async { callback?(message) }
    }

    // MARK: - Native jumps (pump queue unless noted)

    private func logResume(_ message: String) {
        print("[Resume] " + message)
    }

    private static func tenths(_ seconds: Double) -> String { String(format: "%.1f", seconds) }

    /// Seconds since the first tick: the clock of the `[Resume]` lines.
    private var sinceFirstTick: String { Self.tenths(Self.uptime - (firstTickAt ?? Self.uptime)) }

    /// A torrent fills the input file (a streamer, or the tests' stand-in).
    private var hasTorrent: Bool { torrentOverride != nil || streamer != nil }

    /// Test hook: false, nothing starts a tick but the caller (`runTick`) —
    /// neither an explicit jump nor a position reported in a hole.
    var startsTicksOnDemand = true

    /// Test hook: one tick, now, on the pump queue — the tests drive the pump
    /// themselves, without `start()` (no server, no timer).
    func runTick(timer: Bool = true) {
        workQueue.sync { tick(timer: timer) }
    }

    /// Where the segments are written (the tests; the Mac's quit waits for it to go).
    var outputDirectory: URL { outputDir }

    /// The pass may be moved now: jumps are allowed (`allowsNativeJumps`), a
    /// torrent fills the file — a local file is all there: the pump reaches
    /// any position in file order —, the session can jump, nothing stopped.
    /// Any thread.
    private func canJump(_ session: MKVToHLSRemuxSession) -> Bool {
        guard allowsNativeJumps, hasTorrent, session.jumpCapability == .available, session.jumpFailure == nil else {
            return false
        }
        return stateLock.withLock { lockedHadStreamer && !lockedStopped && lockedFailureReason == nil }
    }

    /// The holes: what a jump skipped and a pass may still write. Any thread.
    private func currentHoles(_ session: MKVToHLSRemuxSession) -> IndexSet {
        let missing = session.missingSegments()
        return missing.isEmpty ? missing : missing.subtracting(stateLock.withLock { lockedPruned })
    }

    /// Every index below the high-water mark that is not on disk: pruned, or
    /// a hole. What the rules written for « pruned » take where they mean
    /// « not there ». Any thread.
    private func absentIndexes(_ session: MKVToHLSRemuxSession) -> IndexSet {
        let missing = session.missingSegments()
        let pruned = stateLock.withLock { lockedPruned }
        return missing.isEmpty ? pruned : pruned.union(missing)
    }

    /// The start lock and the jump it goes with. `stateLock` held.
    private func pinStartLocked(at seconds: Double, now: TimeInterval, explicit: Bool = true) {
        lockedStartPin = seconds
        lockedWantedSeconds = seconds
        lockedPositionsReportedAt = now
        if explicit { lockedExplicitJump = ExplicitJump(playerSeconds: seconds, reason: .resume) }
    }

    /// Bounded storage: the lowest offset a pass sent back to the cursor
    /// would read from — the Cluster of the segment before it (such a pass
    /// reads the lead-in), never above the reader. nil in full mode. Any thread.
    private func releaseFloor(for session: MKVToHLSRemuxSession) -> Int64? {
        guard isStorageBounded else { return nil }
        let reader = session.consumedInputOffset
        let offsets = session.segmentSourceOffsets()
        let cursor = session.nextSegmentIndex
        guard cursor >= 1, cursor - 1 < offsets.count else { return reader }
        return min(reader, offsets[cursor - 1])
    }

    /// A tick now, ahead of the timer's (any thread).
    private func tickNow() {
        guard startsTicksOnDemand else { return }
        workQueue.async { [weak self] in self?.tick(timer: false) }
    }

    /// A tick in `delay` seconds, ahead of the timer's; one at a time (any thread).
    private func scheduleTick(after delay: TimeInterval) {
        guard startsTicksOnDemand else { return }
        let schedule: Bool = stateLock.withLock {
            guard !lockedSoonTickScheduled, !lockedStopped else { return false }
            lockedSoonTickScheduled = true
            return true
        }
        guard schedule else { return }
        workQueue.asyncAfter(deadline: .now() + max(0, delay)) { [weak self] in
            guard let self = self else { return }
            self.stateLock.withLock { self.lockedSoonTickScheduled = false }
            self.tick(timer: false)
        }
    }

    /// How long (s) after a report of a position in a hole, or ahead of the
    /// pass, the pump looks at it (the timer's tick may be a second away).
    static let reportedHoleTickDelay: TimeInterval = 0.3

    private func setResumeReadiness(_ readiness: NativeResumeReadiness) {
        let (changed, handler): (Bool, ((NativeResumeReadiness) -> Void)?) = stateLock.withLock {
            guard lockedResumeReadiness != readiness else { return (false, nil) }
            lockedResumeReadiness = readiness
            return (true, lockedOnResumeReadiness)
        }
        guard changed, let handler = handler else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            handler(readiness)
        }
    }

    private func notifyJumpState(_ state: JumpState) {
        guard let handler = stateLock.withLock({ lockedOnJumpState }) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isStopped else { return }
            handler(state)
        }
    }

    /// One `[Resume] not native` line per reason.
    private func logNotNative(_ reason: String) {
        guard loggedNotNative != reason else { return }
        loggedNotNative = reason
        logResume("not native: \(reason) — VLC path")
    }

    /// What the session can do, once it is known, for a torrent that may jump.
    private func logJumpCapability(_ session: MKVToHLSRemuxSession) {
        guard !loggedCapability, allowsNativeJumps, hasTorrent else { return }
        switch session.jumpCapability {
        case .pending:
            return
        case .available:
            logResume("capability: native (\(session.indexedKeyframeCount) cue points, plan \(session.expectedSegmentCount) segments"
                      + (session.partialIndexGapSeconds.map {
                          String(format: "; the index stops %.1f s before the end: past it, the conversion runs on in file order", $0)
                      } ?? "") + ")")
        case .unavailable(let reason):
            // A resume near the start is still native (`resumeWithoutJumpOrVLC`).
            logResume("capability: no jumps (\(reason)) — a resume is native only where the conversion gets soon in file order")
        }
        loggedCapability = true
    }

    /// The pass's input is complete (after a jump: `isInputComplete`), once
    /// per pass.
    private func noteInputComplete(_ session: MKVToHLSRemuxSession, _ complete: Bool) {
        guard session.hasJumped else { return }
        guard complete else {
            loggedInputCompleteForRun = false
            return
        }
        guard !loggedInputCompleteForRun else { return }
        loggedInputCompleteForRun = true
        logResume("input complete for the run (reader \(session.consumedInputOffset), size \(torrent?.fileSize() ?? 0))")
    }

    // MARK: Prepared resume

    /// A prepared resume that can't be known native in time is `.vlcOnly`
    /// (every tick, before anything that may return early).
    private func expireResumePreparation() {
        guard stateLock.withLock({ lockedResumePhase == .prepared }), let start = firstTickAt else { return }
        if !allowsNativeJumps {
            resumeIsVLCOnly(Self.nativeJumpsOffReason)
        } else if !hasTorrent {
            resumeIsVLCOnly("no torrent fills this file")
        } else if Self.uptime - start >= Self.resumeReadinessTimeout {
            let after = "after \(Int(Self.resumeReadinessTimeout)) s"
            guard let session = lockedSessionValue, session.isHeaderParsed else {
                resumeIsVLCOnly("the header is not read \(after)")
                return
            }
            switch session.jumpCapability {
            case .pending where Self.isKeyframeIndexRead(capability: .pending, indexedKeyframes: session.indexedKeyframeCount):
                // The index is read; the plan waits for segment 0, whose head pieces are slow
                // to come (a seed slower than the film): a slow head, as below — no reason for
                // VLC. The plan, or its refusal, decides at a later tick.
                break
            case .pending: resumeWithoutJumpOrVLC(session, reason: "index not on disk (the keyframe index is not read \(after))")
            case .unavailable(let reason): resumeWithoutJumpOrVLC(session, reason: reason)
            case .available:
                // The index is read and the plan made: only segment 1 is still
                // to come (a slow head). Native as soon as it is written.
                break
            }
        }
    }

    /// This file resumes through VLC: nothing is (or stays) steered.
    private func resumeIsVLCOnly(_ reason: String) {
        let wasSteering: Bool = stateLock.withLock {
            let steering = lockedSteeringOffset != nil
            lockedResumePhase = .vlcOnly
            lockedSteeringOffset = nil
            lockedCommitRequested = false
            return steering
        }
        logNotNative(reason)
        if wasSteering, let session = lockedSessionValue {
            // Back to where the pass reads: the head.
            torrent?.setReadPosition(session.consumedInputOffset)
        }
        setResumeReadiness(.vlcOnly(reason))
    }

    /// The prepared resume, tick after tick: native as soon as the session can
    /// jump and segments 0 and 1 are written (the list is then frozen from the
    /// plan, the resume point's segment known, the torrent turned to its data);
    /// the probe of its Cluster while the question is up; `.vlcOnly` when the
    /// session can't jump after all.
    private func applyResumePreparation(_ session: MKVToHLSRemuxSession) {
        let (phase, fraction, commitRequested, decided) = stateLock.withLock {
            (lockedResumePhase, lockedResumeFraction, lockedCommitRequested, lockedResumeDecided)
        }
        switch phase {
        case .prepared:
            guard allowsNativeJumps, hasTorrent else { return }
            switch session.jumpCapability {
            case .pending: return
            case .unavailable(let reason): resumeWithoutJumpOrVLC(session, reason: reason); return
            case .available: break
            }
            // Segments 0 and 1 first: a rebuilt player item reads them again,
            // and bounded storage downloads nothing behind the read position.
            guard session.progress.segmentsWritten >= MKVToHLSRemuxSession.leadingGridSlots,
                  session.nextSegmentIndex >= MKVToHLSRemuxSession.leadingGridSlots else { return }
            guard session.freezePlaylistFromPlan() else {
                resumeIsVLCOnly("the playlists were frozen on estimates")
                return
            }
            let length = session.playlistDurationSeconds
            guard length > 0 else {
                resumeIsVLCOnly("no duration")
                return
            }
            let seconds = Double(fraction) * length
            // The torrent is turned to the segment the resume point is in — the
            // one the player's seek will load: no boundary tolerance for a
            // position that is chosen, not reported — unless the head pass has
            // written it already.
            var segment = Self.segmentIndex(coveringPlayerSeconds: seconds, durations: Self.playerTimeline(session),
                                            targetDuration: session.targetDuration)
            // Past a partial index's last keyframe: a jump to the plan's last
            // real segment, then the pass pumps on in file order — when that
            // is near enough (`RemuxRunPlanner.resumeRoute`).
            var pumps = false
            if session.isJumpPlanPartial, let last = session.lastJumpableSegment, segment > last {
                let reach = pumpReach(session, targetSeconds: seconds, fromSegment: last)
                if case .vlc(let reason)? = RemuxRunPlanner.resumeRoute(capability: .available, notReadReason: nil, isVOD: true,
                                                                          isBeyondPlan: true, reach: reach) {
                    resumeIsVLCOnly(reason)
                    return
                }
                logResume("\(Self.tenths(seconds)) s is past the keyframe index's last keyframe (segment \(last)): "
                          + "a jump there, then the conversion runs on in file order (\(reach.description))")
                segment = last
                pumps = true
            }
            let target = session.jumpTarget(forSegment: segment)
                .flatMap { $0.segment >= session.progress.segmentsWritten ? $0 : nil }
            let now = Self.uptime
            let mode = isStorageBounded ? "bounded" : "full"
            let floor = commitRequested ? releaseFloor(for: session) : nil
            stateLock.withLock {
                lockedResumeSeconds = seconds
                lockedSteeringOffset = target?.readOffset
                lockedResumePumps = pumps
                lockedResumePumpJump = pumps ? segment : nil
                if commitRequested {
                    lockedResumePhase = .committed
                    lockedCommitRequested = false
                    lockedReleaseFloor = floor
                    pinStartLocked(at: seconds, now: now)
                    if pumps { lockedPumpWatch = PumpWatch(target: seconds, startedAt: now, jumpSegment: segment) }
                } else {
                    lockedResumePhase = .steering
                }
            }
            steeringSince = now
            steeringSegment = target?.segment
            loggedProbe = nil
            if let target = target {
                logResume("prepared: \(Self.tenths(seconds)) s → segment \(target.segment) "
                          + "(player \(Self.tenths(target.playerStartSeconds)) s), keyframe offset \(target.keyframeOffset), "
                          + "read offset \(target.readOffset), lead-in \(target.readOffset != target.keyframeOffset ? 1 : 0), mode \(mode)")
                // A decided start (« Resume » from a show's page, a chained
                // episode's saved position) has its commit already: no question.
                let kind = decided || commitRequested ? "decided start" : "question up"
                logResume("steering: readPosition=\(target.readOffset) (\(kind), +\(sinceFirstTick) s)")
                // One line with both: the kind of start and how long after ready (`PlaybackStartMeasure`).
                streamer?.noteStartMeasure(.resumeSteering, detail: "read offset \(target.readOffset), segment \(target.segment), \(kind)")
            } else {
                logResume("prepared: \(Self.tenths(seconds)) s — its segment is already written, nothing to steer, mode \(mode)")
            }
            setResumeReadiness(.native)
        case .steering:
            guard canJump(session) else {
                if case .unavailable(let reason) = session.jumpCapability {
                    resumeIsVLCOnly(reason)
                } else {
                    resumeIsVLCOnly(session.jumpFailure ?? "the conversion can't jump any more")
                }
                return
            }
            probeResumeTarget(session)
        case .committed:
            guard !canJump(session) else { return }
            // Accepted, and the session can't jump any more: VLC there.
            let seconds = stateLock.withLock { lockedResumeSeconds } ?? 0
            var reason = session.jumpFailure ?? "the conversion can't jump any more"
            if case .unavailable(let why) = session.jumpCapability { reason = why }
            failJump(session, reason: reason, playerSeconds: seconds)
        case .none, .jumped, .cancelled, .vlcOnly, .pumping:
            return
        }
    }

    /// Where the pass would start toward `targetSeconds` in file order — the
    /// cursor, or segment `fromSegment` when a jump goes there first — and
    /// how far the target is from it (`RemuxRunPlanner.pumpReach`). Any thread.
    private func pumpReach(_ session: MKVToHLSRemuxSession, targetSeconds: Double,
                           fromSegment: Int?) -> RemuxRunPlanner.PumpReach {
        let durations = Self.playerTimeline(session)
        let cursor = session.nextSegmentIndex
        var fromSeconds = Self.segmentStart(index: cursor, durations: durations, targetDuration: session.targetDuration)
        var fromOffset = session.consumedInputOffset
        if let segment = fromSegment, segment > cursor, let jump = session.jumpTarget(forSegment: segment) {
            fromSeconds = jump.playerStartSeconds
            fromOffset = jump.readOffset
        }
        let size = torrent?.fileSize() ?? 0
        return RemuxRunPlanner.pumpReach(targetSeconds: targetSeconds, fromSeconds: fromSeconds, fromOffset: fromOffset,
                                         endSeconds: session.playlistDurationSeconds, fileSize: size,
                                         firstMissingOffset: torrent?.firstMissingOffset(fromOffset) ?? size)
    }

    /// The prepared resume can't jump (`reason`): native all the same when the
    /// pass reaches the resume point soon in file order — the start of the
    /// film, a few minutes in (`RemuxRunPlanner.resumeRoute`) —, VLC
    /// otherwise. Native: the readiness says so, the torrent is left to its
    /// download in order, and the answer pins the start there (the pump
    /// writes toward the position wanted, `checkPumpedResume` watches it).
    private func resumeWithoutJumpOrVLC(_ session: MKVToHLSRemuxSession, reason: String) {
        let (fraction, commitRequested) = stateLock.withLock { (lockedResumeFraction, lockedCommitRequested) }
        let length = session.playlistDurationSeconds
        let seconds = Double(fraction) * length
        let healthy = session.jumpFailure == nil && session.writeFailure == nil
        let reach = pumpReach(session, targetSeconds: seconds, fromSegment: nil)
        let route = RemuxRunPlanner.resumeRoute(capability: .unavailable(reason), notReadReason: nil,
                                                isVOD: session.totalDurationSeconds > 0 && length > 0, isBeyondPlan: false,
                                                reach: reach)
        guard healthy, route == .pump else {
            if healthy, case .vlc(let why)? = route { resumeIsVLCOnly(why) } else { resumeIsVLCOnly(reason) }
            return
        }
        let now = Self.uptime
        stateLock.withLock {
            lockedResumeSeconds = seconds
            lockedSteeringOffset = nil
            lockedResumePumps = true
            lockedResumePumpJump = nil
            if commitRequested {
                lockedCommitRequested = false
                lockedResumePhase = .jumped
                pinStartLocked(at: seconds, now: now, explicit: false)
                lockedPumpWatch = PumpWatch(target: seconds, startedAt: now)
            } else {
                lockedResumePhase = .pumping
            }
        }
        logResume("prepared: \(Self.tenths(seconds)) s, no jump (\(reason)) — native all the same: "
                  + "the conversion pumps ahead to it in file order (\(reach.description))")
        setResumeReadiness(.native)
    }

    /// A pumped resume the user accepted (`lockedPumpWatch`), every tick until
    /// its media is on disk: given up for VLC when the conversion is not
    /// getting there (`RemuxRunPlanner.pumpedResumeGivesUp`) — the player's
    /// cover waits on it with no item, which nothing else times out.
    private func checkPumpedResume(_ session: MKVToHLSRemuxSession) {
        guard var watch = stateLock.withLock({ lockedPumpWatch }) else { return }
        let now = Self.uptime
        let phase = stateLock.withLock { lockedResumePhase }
        guard phase == .jumped || phase == .committed else {
            stateLock.withLock { lockedPumpWatch = nil }
            return
        }
        if hasMediaToStart(fromPlayerSeconds: watch.target) {
            stateLock.withLock { lockedPumpWatch = nil }
            logResume("media at the resume point on disk, pumped in file order, "
                      + "\(Self.tenths(now - watch.startedAt)) s after the answer")
            return
        }
        let frontier = Self.segmentStart(index: session.nextSegmentIndex, durations: Self.playerTimeline(session),
                                         targetDuration: session.targetDuration)
        let remaining = watch.target - frontier
        if let jump = watch.jumpSegment {
            // The resume's jump first (taken at the next tick): the pass is
            // measured from its destination, the answer's clock restarted
            // there — else the jump itself would read as progress.
            guard session.nextSegmentIndex >= jump else {
                guard now - watch.startedAt >= RemuxRunPlanner.pumpStallSeconds else { return }
                stateLock.withLock { lockedPumpWatch = nil }
                resumeIsVLCOnly("the conversion did not get to the resume point's jump "
                                + "(\(Int(now - watch.startedAt)) s after the answer)")
                return
            }
            watch.jumpSegment = nil
            watch.startedAt = now
            watch.remainingAtStart = remaining
            stateLock.withLock { lockedPumpWatch = watch }
            return
        }
        guard let atStart = watch.remainingAtStart else {
            watch.remainingAtStart = remaining
            stateLock.withLock { lockedPumpWatch = watch }
            return
        }
        guard RemuxRunPlanner.pumpedResumeGivesUp(waited: now - watch.startedAt, remainingAtStart: atStart,
                                                  remaining: remaining) else { return }
        stateLock.withLock { lockedPumpWatch = nil }
        resumeIsVLCOnly("the conversion is not getting to the resume point in time (\(Self.tenths(remaining)) s of film "
                        + "left after \(Int(now - watch.startedAt)) s)")
    }

    /// While the question is up: what lies where the resume's jump would read,
    /// as soon as those bytes are there. Something else than a Cluster: the
    /// index is wrong about this file — VLC, before the user answers.
    private func probeResumeTarget(_ session: MKVToHLSRemuxSession) {
        guard loggedProbe != .cluster, stateLock.withLock({ lockedSteeringOffset }) != nil,
              let segment = steeringSegment, let target = session.jumpTarget(forSegment: segment) else { return }
        let probe = probeJumpTarget(session, target)
        guard probe != loggedProbe else { return }
        loggedProbe = probe
        let after = Self.tenths(Self.uptime - (steeringSince ?? Self.uptime))
        switch probe {
        case .cluster:
            logResume("probe: Cluster at \(target.keyframeOffset) valid, \(after) s after steering")
        case .notYet:
            logResume("probe: Cluster at \(target.keyframeOffset) not yet, \(after) s after steering")
        case .notACluster:
            logResume("probe: Cluster at \(target.keyframeOffset) not a Cluster, \(after) s after steering")
            resumeIsVLCOnly("the keyframe index does not point at a Cluster at the resume point")
        }
    }

    /// Bytes on disk at an offset the index gives that are enough to judge what
    /// lies there (a Cluster's header and its first child's).
    static let probeBytes: Int64 = 4096

    /// What lies where a jump to `target` reads (`MKVToHLSRemuxSession.probeJump`),
    /// told that those bytes are on disk when the torrent says so: an index that
    /// points into zeros is then « not a Cluster », not « not yet » for ever.
    private func probeJumpTarget(_ session: MKVToHLSRemuxSession,
                                 _ target: MKVToHLSRemuxSession.JumpTarget) -> MatroskaDemuxer.ClusterProbe {
        var onDisk = false
        if let torrent = torrent {
            let size = torrent.fileSize()
            func there(_ offset: Int64) -> Bool {
                size > 0 && torrent.firstMissingOffset(offset) >= min(size, offset + Self.probeBytes)
            }
            onDisk = there(target.keyframeOffset) && there(target.readOffset)
        }
        return session.probeJump(toSegment: target.segment, knownDownloaded: onDisk)
    }

    // MARK: The pass's next step

    private struct PlannedStep {
        var step: RemuxRunPlanner.Step
        /// The player's reported position (`wanted ?? played`).
        var position: Double?
        /// The explicit decision the step answers, when it is `.jump(_, .requested)`.
        var explicit: ExplicitJump?
        /// Why the needed segment is far (a `.farSeek` jump).
        var farReason: String?
        /// The segment of the player's position is on disk, and the media
        /// that follows it runs on for at least `onMediaMargin`: a hole the
        /// planner sends the pass to lies ahead of a player that plays on —
        /// nobody waits on that jump (`playsOnMediaAhead`).
        var positionOnMedia = false
    }

    /// The player at `position` (its segment `low`) plays on media that
    /// exists for at least `targetDuration` before the first segment of its
    /// run still to write. A player a second or so from the end of its run
    /// reaches the hole before the pass can have written it: its jump must
    /// be waited on (« Resuming at … », the jump-wait tracking), or on tvOS
    /// the item that reaches the hole drops its video variant with nobody
    /// watching (`ResumePolicy.jumpNeedsNewItem`). Pure.
    static func playsOnMediaAhead(position: Double?, low: Int?, highWater: Int, missing: IndexSet, pruned: IndexSet,
                                  durations: [Double], targetDuration: Double) -> Bool {
        guard let position = position, let low = low else { return false }
        func exists(_ index: Int) -> Bool {
            index < highWater && !missing.contains(index) && (index == 0 || !pruned.contains(index))
        }
        guard exists(low) else { return false }
        var end = low + 1
        while exists(end) { end += 1 }
        let runEnd = segmentStart(index: end, durations: durations, targetDuration: targetDuration)
        return runEnd - position >= max(1, targetDuration)
    }

    /// `RemuxRunPlanner.step` on the current state. `allowsJump` false: what
    /// the pump does without moving the pass.
    private func plannedStep(_ session: MKVToHLSRemuxSession, next: Int, durations: [Double], anchor: Int, limitAnchor: Int,
                             allowsJump: Bool) -> PlannedStep {
        let target = session.targetDuration
        let highWater = session.progress.segmentsWritten
        let missing = session.missingSegments()
        let jumping = allowsJump && canJump(session)
        let (played, wanted, pruned, pending, requests) = stateLock.withLock {
            (lockedPlayedSeconds, lockedWantedSeconds, lockedPruned, lockedExplicitJump, lockedRecentRequests)
        }
        let holes = missing.isEmpty ? missing : missing.subtracting(pruned)
        let position = wanted ?? played
        let low = position.map { seconds -> Int in
            // A position a hair before a segment's start is that segment's (a
            // player reports the start it settled on a hair early) — unless
            // AVPlayer is asking for the segment before it, or that segment is
            // still ahead of the pass: the position is then a seek target
            // inside it (`RemuxRunPlanner.playerSegment`).
            let tolerant = RemuxRunPlanner.lowSegment(playerSeconds: seconds, durations: durations, targetDuration: target)
            let exact = Self.segmentIndex(coveringPlayerSeconds: seconds, durations: durations, targetDuration: target)
            let requested = requests[exact].map { Self.uptime - $0 <= Self.requestAnchorLifetime } ?? false
            return Self.jumpableSegment(RemuxRunPlanner.playerSegment(exact: exact, tolerant: tolerant, next: next,
                                                                      exactRequested: requested), session)
        }
        let limitLow = low.map { Self.lookaheadLimit(anchor: $0, durations: durations, targetDuration: target) }
        // An explicit decision goes to the first segment still to write for
        // its position; none (all of it exists) or the cursor: nothing to jump to.
        var explicit: ExplicitJump?
        var explicitTarget: Int?
        // (Once segments 0 and 1 are written: no jump before — the pump is on them.)
        if jumping, let pending = pending, next >= MKVToHLSRemuxSession.leadingGridSlots,
           highWater >= MKVToHLSRemuxSession.leadingGridSlots {
            // The segment the player will load for that position (a chosen
            // position: no boundary tolerance).
            let segment = Self.jumpableSegment(Self.segmentIndex(coveringPlayerSeconds: pending.playerSeconds,
                                                                  durations: durations, targetDuration: target), session)
            let limit = Self.lookaheadLimit(anchor: segment, durations: durations, targetDuration: target)
            let first = RemuxRunPlanner.firstWritable(in: segment..<limit, highWater: highWater, holes: holes, pruned: pruned)
            if let first = first, first != next, session.jumpTarget(forSegment: first) != nil {
                explicit = pending
                explicitTarget = first
            } else {
                explicitJumpIsTaken(jumped: false)
                // (The last case: past the last segment of the plan — the film's
                // final unit, which only the pass at the frontier writes.)
                logResume("no jump: " + (first == nil ? "everything from \(Self.tenths(pending.playerSeconds)) s on exists"
                                         : first == next ? "the pass is already at segment \(next)"
                                         : "segment \(first ?? -1) is not one the conversion can jump to — pumping toward it"))
            }
        }
        // A position past a partial index's last keyframe (`low` brought back
        // to the plan's last real segment) that is too far to convert in file
        // order from there: no jump of the planner's own to that segment — the
        // pass pumps as without jumps, and the far-target watch hands the
        // position to VLC (`requestJump` refuses it too).
        var beyondIndexTooFar = false
        if jumping, session.isJumpPlanPartial, let last = session.lastJumpableSegment, let seconds = position,
           Self.segmentIndex(coveringPlayerSeconds: seconds, durations: durations, targetDuration: target) > last {
            beyondIndexTooFar = !pumpReach(session, targetSeconds: seconds, fromSegment: last).isNear
        }
        var farReason: String?
        let step = RemuxRunPlanner.step(next: next, highWater: highWater, holes: holes, pruned: pruned, low: low,
                                        limitLow: limitLow, anchor: anchor, limitAnchor: limitAnchor, canJump: jumping,
                                        explicitTarget: explicitTarget) { segment in
            if beyondIndexTooFar, segment == session.lastJumpableSegment { return false }
            guard let torrent = self.torrent, let jump = session.jumpTarget(forSegment: segment) else { return false }
            let cursorSeconds = Self.segmentStart(index: next, durations: durations, targetDuration: target)
            let reader = session.consumedInputOffset
            let local = torrent.firstMissingOffset(reader) >= jump.readOffset
            let far = RemuxRunPlanner.isFarForward(cursorSeconds: cursorSeconds, targetSeconds: jump.playerStartSeconds,
                                                   sourceLocalUpToTarget: local)
            if far {
                farReason = local ? "> \(Int(Self.lookaheadSeconds)) s ahead"
                                  : "bytes missing between reader \(reader) and target \(jump.readOffset)"
            }
            return far
        }
        if jumping, case .pump = step,
           let need = RemuxRunPlanner.need(highWater: highWater, holes: holes, pruned: pruned, low: low, limitLow: limitLow,
                                           anchor: anchor, limitAnchor: limitAnchor), need.fromLow, need.segment > next {
            // The player is ahead of the pass, near, and the way there is on
            // disk (said once, until the pass has caught up).
            if !loggedPumpThrough {
                loggedPumpThrough = true
                logResume(session.jumpTarget(forSegment: need.segment) == nil
                          ? "no jump: segment \(need.segment) is past the plan's last jump point — pumping toward it"
                          : "no jump: target \(need.segment - next) segment(s) ahead, data on disk — pumping through")
            }
        } else if jumping {
            loggedPumpThrough = false
        }
        let positionOnMedia = Self.playsOnMediaAhead(position: position, low: low, highWater: highWater, missing: missing,
                                                     pruned: pruned, durations: durations, targetDuration: target)
        return PlannedStep(step: step, position: position, explicit: explicit, farReason: farReason,
                           positionOnMedia: positionOnMedia)
    }

    /// The explicit decision is dealt with: the pass was sent there (`jumped`),
    /// or there was nothing to jump to.
    private func explicitJumpIsTaken(jumped: Bool) {
        stateLock.withLock {
            lockedExplicitJump = nil
            lockedSteeringOffset = nil
            if !jumped { lockedReleaseFloor = nil }
            if lockedResumePhase == .committed { lockedResumePhase = .jumped }
        }
    }

    /// Makes the jump the planner asked for, if it may be made now: one the
    /// player's position asks for passes the gate first (`JumpGate`). False:
    /// not now — the caller pumps on, or waits, as without a jump.
    private func makeJump(_ session: MKVToHLSRemuxSession, toSegment segment: Int, reason planned: RemuxRunPlanner.Reason,
                          plan: PlannedStep, timer: Bool) -> Bool {
        let now = Self.uptime
        var reason = planned
        var playerSeconds = plan.position
        switch planned {
        case .requested:
            reason = plan.explicit?.reason ?? .requested
            playerSeconds = plan.explicit?.playerSeconds
            _ = jumpGate.admit(segment: segment, now: now, explicit: true)
            logResume("jump decided (\(reason.rawValue)): segment \(segment) — "
                      + (reason == .resume ? "the resume the user accepted" : "asked by the player"))
            streamer?.noteStartMeasure(.jumpDecided, detail: "\(reason.rawValue), segment \(segment)", segment: segment)
        case .farSeek, .rewind:
            guard jumpGate.admit(segment: segment, now: now, explicit: false) else {
                if let delay = jumpGate.delayUntilAdmission(now: now) { scheduleTick(after: delay + 0.02) }
                return false
            }
            logResume("jump decided (\(reason.rawValue)): segment \(segment) — "
                      + (plan.positionOnMedia ? "a hole ahead of the player, who plays on media that exists"
                         : planned == .rewind ? "the player is in a hole behind the pass" : (plan.farReason ?? "far")))
            streamer?.noteStartMeasure(.jumpDecided, detail: "\(reason.rawValue), segment \(segment)", segment: segment)
        case .skipExisting, .resume, .revert:
            // Over what exists: nobody waits on it and nothing is re-downloaded.
            break
        }
        // The planner's own jumps to a hole within the lookahead of a player
        // that plays on media: the player waits on nothing (no « Resuming
        // at … » over a picture that plays).
        let playerWaits = !((planned == .farSeek || planned == .rewind) && plan.positionOnMedia)
        guard performJump(session, toSegment: segment, reason: reason, playerSeconds: playerSeconds,
                          playerWaits: playerWaits) else {
            if planned == .requested, timer {
                stateLock.withLock { lockedExplicitJump?.refusals += 1 }
            }
            return false
        }
        if planned == .requested { explicitJumpIsTaken(jumped: true) }
        return true
    }

    /// Moves the pass (`MKVToHLSRemuxSession.jump`) and everything that goes
    /// with it: the torrent is turned to where it now reads, at once; bounded
    /// storage keeps what it left until playback has run at the destination
    /// (`ProvisionalJump`); the player hears that it waits (`JumpState`),
    /// unless `playerWaits` is false (it plays on media that exists).
    /// False, and nothing changed, when the session refuses.
    @discardableResult
    private func performJump(_ session: MKVToHLSRemuxSession, toSegment segment: Int, reason: RemuxRunPlanner.Reason,
                             playerSeconds: Double?, playerWaits: Bool = true) -> Bool {
        let readerBefore = session.consumedInputOffset
        let cursorBefore = session.nextSegmentIndex
        let highWaterBefore = session.progress.segmentsWritten
        let bounded = isStorageBounded
        let floor = bounded ? releaseFloor(for: session) : nil
        // Somebody waits on it, unless it is the move over what exists or the
        // way back of an undone jump — which read the lead-in whatever the
        // tracks (a text cue that began before is then kept too).
        let waits = reason != .skipExisting && reason != .revert
        guard let target = session.jump(toSegment: segment, leadIn: waits ? .automatic : .always) else {
            if loggedRefusedJump != segment {
                loggedRefusedJump = segment
                logResume("no jump: the conversion can't go to segment \(segment) now (\(reason.rawValue)) — "
                          + "cursor \(cursorBefore), high-water mark \(highWaterBefore), capability \(session.jumpCapability)")
            }
            return false
        }
        loggedRefusedJump = nil
        loggedInputCompleteForRun = false
        loggedPumpThrough = false
        let now = Self.uptime
        var provisionalFloor: Int64?
        stateLock.withLock {
            if bounded, waits {
                if lockedProvisional == nil {
                    let lowest = [floor, lockedReleaseFloor].compactMap { $0 }.min() ?? readerBefore
                    lockedProvisional = ProvisionalJump(floorOffset: lowest, readerBefore: readerBefore,
                                                        oldFrontier: cursorBefore, target: segment)
                    provisionalFloor = lowest
                } else {
                    lockedProvisional?.target = segment
                }
            }
            lockedReleaseFloor = nil
            if waits, playerWaits {
                lockedJumpWait = JumpWait(segment: segment, playerSeconds: playerSeconds ?? target.playerStartSeconds,
                                          reason: reason, startedAt: now, readOffset: target.readOffset,
                                          playedAtJump: lockedPlayedSeconds)
            }
        }
        // The requests a late wait had made for the old place go first: the
        // report just below (and every tick's) is the last word on where to read.
        cancelWaitNudge("a new jump")
        // Now, not at the end of the tick: the torrent takes seconds to turn.
        torrent?.setReadPosition(target.readOffset)
        let mode = bounded ? "bounded mode, provisional" : "full mode"
        switch reason {
        case .skipExisting:
            logResume(segment >= highWaterBefore ? "hop to the frontier: segment \(segment)"
                                                 : "hop over what exists: segment \(segment) (the next hole)")
        case .revert:
            break   // `resolveProvisionalJump` says it.
        case .resume, .farSeek, .rewind, .requested:
            if segment > highWaterBefore {
                logResume("jump: segments \(highWaterBefore)…\(segment - 1) skipped as holes, segment \(segment) "
                          + "from read offset \(target.readOffset) (reader was \(readerBefore)) — \(mode)")
            } else if segment < cursorBefore {
                logResume("backward jump: segment \(segment) (\(Self.tenths(target.playerStartSeconds)) s), "
                          + "read offset \(target.readOffset) — hole, \(mode)")
            } else {
                logResume("jump: segment \(segment) from read offset \(target.readOffset) (reader was \(readerBefore)) "
                          + "— a hole ahead of the pass, \(mode)")
            }
        }
        if let floor = provisionalFloor { logResume("bounded: jump provisional (floor \(floor))") }
        if waits, playerWaits {
            // The previous wait's share is not this one's: the label under the new position
            // must not show it until the next timer tick (a step back within a segment's
            // tolerance would read as the same wait, then go back). A resume's jump keeps the
            // share its preparation showed (`JumpWaitProgressRule.labelClockStart`).
            if reason != .resume { waitProgressBox.value = nil }
            notifyJumpState(.waiting(playerSeconds: playerSeconds ?? target.playerStartSeconds))
        }
        return true
    }

    // MARK: Holes that can't be written any more

    /// The session lost its ability to jump (its plan abandoned, a write or a
    /// jump failed): what its jumps skipped will never be written. The holes
    /// become pruned, and the rules for pruned segments take over (404 once
    /// playback needs one, VLC there).
    private func retireHolesIfJumpsAreOver(_ session: MKVToHLSRemuxSession) {
        guard session.hasJumped else { return }
        if session.jumpCapability == .available, session.jumpFailure == nil, session.writeFailure == nil { return }
        var reason = session.jumpFailure ?? session.writeFailure ?? "the conversion can't jump any more"
        if case .unavailable(let why) = session.jumpCapability { reason = why }
        retireHoles(session, reason: reason)
    }

    private func retireHoles(_ session: MKVToHLSRemuxSession, reason: String) {
        let holes = currentHoles(session)
        stateLock.withLock {
            lockedProvisional = nil
            lockedReleaseFloor = nil
            lockedPruned.formUnion(holes)
            lockedNeverWritten.formUnion(holes)
        }
        guard !holes.isEmpty else { return }
        logResume("jumps are over (\(reason)): segment(s) \(Self.rangesDescription(holes)) will never be written — pruned")
        resolveHeldRequestsSoon()
    }

    /// A jump somebody waits on can't be followed through: the player plays
    /// that position another way (`onJumpFailed`), and the remux stops
    /// producing (`onHalted`; before `onReady`: `onFailure`).
    private func failJump(_ session: MKVToHLSRemuxSession, reason: String, playerSeconds: Double) {
        let (stateHandler, failedHandler): (((JumpState) -> Void)?, ((String, Double) -> Void)?) = stateLock.withLock {
            lockedJumpWait = nil
            lockedExplicitJump = nil
            lockedSteeringOffset = nil
            lockedStartPin = nil
            if lockedResumePhase == .committed || lockedResumePhase == .jumped { lockedResumePhase = .vlcOnly }
            return (lockedOnJumpState, lockedOnJumpFailed)
        }
        cancelWaitNudge("the jump failed")
        logResume("jump failed: \(reason) → VLC at \(Self.tenths(playerSeconds)) s")
        retireHoles(session, reason: reason)
        if readyFired {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isStopped else { return }
                stateHandler?(.failed(reason))
                failedHandler?(reason, playerSeconds)
            }
        }
        haltAfterWriteFailure(reason)
    }

    /// The session gave up a jump (`MKVToHLSRemuxSession.jumpFailure`: the
    /// index does not say true there): it produces nothing more.
    private func haltIfJumpFailed(_ session: MKVToHLSRemuxSession) -> Bool {
        guard let reason = session.jumpFailure else { return false }
        let seconds = stateLock.withLock { lockedJumpWait?.playerSeconds ?? lockedWantedSeconds ?? lockedPlayedSeconds } ?? 0
        failJump(session, reason: reason, playerSeconds: seconds)
        return true
    }

    /// Input bytes on disk past the pass's reader beyond which a tick that
    /// produced nothing was not waiting for the download (the largest Cluster
    /// read in one piece), and how many such timer ticks in a row fail a jump.
    /// (The first is a test hook: a small film has no 64 MiB.)
    static var jumpStallBytes: Int64 = 64 << 20
    static let jumpStallTicks = 3

    /// After the pump: the jump somebody waits on wrote its first segment; or
    /// it produces nothing although its data is on disk, or the session kept
    /// refusing an explicit one — failed (true: the remux halted).
    private func trackJumpWait(_ session: MKVToHLSRemuxSession, produced: Int, moreInput: Bool, timer: Bool) -> Bool {
        if let explicit = stateLock.withLock({ lockedExplicitJump }), explicit.refusals >= Self.jumpStallTicks {
            failJump(session, reason: "the conversion could not be moved there", playerSeconds: explicit.playerSeconds)
            return true
        }
        guard var wait = stateLock.withLock({ lockedJumpWait }), !wait.firstSegmentWritten else { return false }
        let startedAt = wait.startedAt
        if wait.segment < session.progress.segmentsWritten, !session.missingSegments().contains(wait.segment) {
            wait.firstSegmentWritten = true
            logResume("first segment \(wait.segment) written \(Self.tenths(Self.uptime - startedAt)) s after the jump "
                      + "(reader +\(max(0, session.consumedInputOffset - wait.readOffset)))")
            streamer?.noteStartMeasure(.jumpWritten, detail: "segment \(wait.segment), read from \(wait.readOffset) to "
                                       + "\(session.consumedInputOffset)", segment: wait.segment)
        } else if produced == 0, !wait.probed, session.jumpCapability == .available,
                  let target = session.jumpTarget(forSegment: wait.segment) {
            // Nothing written yet: what lies where the index sent the pass, as
            // soon as those bytes are there.
            switch probeJumpTarget(session, target) {
            case .notYet:
                return false
            case .cluster:
                wait.probed = true
            case .notACluster:
                failJump(session, reason: "the keyframe index does not point at a Cluster at \(target.readOffset)",
                         playerSeconds: wait.playerSeconds)
                return true
            }
        } else if timer {
            var stalled = false
            // The plan's last real segment is never cut by the pump: `finish()`
            // writes it, three idle timer ticks after the input is complete —
            // the very ticks this would count. It is not a stall; `finish()`
            // fails the jump itself if its keyframe never came. A partial
            // plan's last real segment is cut by the grid rule like the ones
            // after it: only once the whole input is read is it `finish()`'s.
            let isLastRealSegment = session.jumpTarget(forSegment: wait.segment) != nil
                && session.jumpTarget(forSegment: wait.segment + 1) == nil
            if produced == 0, !moreInput, !session.isWaitingToWrite, let torrent = torrent {
                let reader = session.consumedInputOffset
                let size = torrent.fileSize()
                let finishWritesIt = isLastRealSegment && (!session.isJumpPlanPartial || reader >= size)
                stalled = !finishWritesIt && size > 0
                    && torrent.firstMissingOffset(reader) >= min(size, reader + Self.jumpStallBytes)
            }
            wait.stalledTicks = stalled ? wait.stalledTicks + 1 : 0
        } else {
            return false
        }
        let stalledTicks = wait.stalledTicks
        stateLock.withLock {
            // Unless the wait ended, or another jump took its place, meanwhile.
            if lockedJumpWait?.startedAt == startedAt { lockedJumpWait = wait }
        }
        guard stalledTicks >= Self.jumpStallTicks else { return false }
        failJump(session, reason: "nothing is produced at the jump's destination although its data is on disk",
                 playerSeconds: wait.playerSeconds)
        return true
    }

    /// A report of the player's positions (any thread): the wait of a jump
    /// ends when playback has run at its destination — in the run of segments
    /// written from it, at a position played SINCE the jump — or when the
    /// player went to media that exists outside that run instead; and a
    /// position in a hole, or ahead of the pass, gets a tick ahead of the
    /// timer's.
    /// The players report the last position played until playback runs again:
    /// after a jump back, the one from before the seek. Once the holes between
    /// the destination and it are filled, it lies in the run (a short rewind
    /// into what a jump skipped): it, or a sample a hair after it from playback
    /// that ran while the jump was decided, is no landing. A position played
    /// since lies below it, or (a later seek forward) beyond it by more than a
    /// segment.
    private func noteReportForJumps(played: Double?, wanted: Double?) {
        guard let session = session else { return }
        let (wait, pinned) = stateLock.withLock { (lockedJumpWait, lockedStartPin != nil) }
        let jumping = canJump(session)
        guard wait != nil || (jumping && wanted != nil) else { return }
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        let highWater = session.progress.segmentsWritten
        let missing = session.missingSegments()
        let pruned = stateLock.withLock { lockedPruned }
        func segment(_ seconds: Double) -> Int {
            RemuxRunPlanner.lowSegment(playerSeconds: seconds, durations: durations, targetDuration: target)
        }
        func exists(_ index: Int) -> Bool {
            index < highWater && !missing.contains(index) && (index == 0 || !pruned.contains(index))
        }
        /// `index` is in the run of segments on disk that starts at the jump's
        /// destination `first` (false below it).
        func isInRun(from first: Int, _ index: Int) -> Bool {
            index >= first && !(first...index).contains { !exists($0) }
        }
        if let wait = wait {
            /// `played` was not the position played before the jump (see above).
            func playedSinceTheJump(_ played: Double) -> Bool {
                guard let before = wait.playedAtJump, segment(before) >= wait.segment else { return true }
                return played < before || played > before + max(target, 1)
            }
            var landedAt: Double?
            var givenUp = false
            if let played = played, isInRun(from: wait.segment, segment(played)), playedSinceTheJump(played) {
                landedAt = played
            } else if !pinned, let wanted = wanted, exists(segment(wanted)), !isInRun(from: wait.segment, segment(wanted)) {
                landedAt = wanted
                givenUp = true
            }
            if let position = landedAt {
                let ended: Bool = stateLock.withLock {
                    guard lockedJumpWait?.startedAt == wait.startedAt else { return false }
                    lockedJumpWait = nil
                    return true
                }
                if ended {
                    let after = "\(Self.tenths(Self.uptime - wait.startedAt)) s after it"
                    logResume(givenUp ? "jump to segment \(wait.segment) is not waited on any more: the player went to "
                                        + "\(Self.tenths(position)) s, where media exists, \(after)"
                                      : "jump to segment \(wait.segment) landed: playback ran at \(Self.tenths(position)) s, \(after)")
                    notifyJumpState(.landed(playerSeconds: position))
                }
            }
        }
        if jumping, let wanted = wanted {
            let low = segment(wanted)
            if !exists(low), !pruned.contains(low), low != session.nextSegmentIndex {
                scheduleTick(after: Self.reportedHoleTickDelay)
            }
        }
    }

    // MARK: Provisional jump (bounded storage)

    /// Bounded storage: what becomes of the provisional jump
    /// (`RemuxRunPlanner.provisionalOutcome`).
    ///  - Committed once playback has run where the pass now writes: the holes
    ///    below the pass are given up (pruned: the torrent data behind the
    ///    reader is released from now on), and a rewind before the destination
    ///    is blocked like any rewind past the kept media.
    ///  - Reverted when the player goes back before the old frontier first:
    ///    the pass returns there — to the first hole whose data is still on
    ///    disk or ahead of what was read —, what it wrote at the destination is
    ///    deleted and listed as holes again, and the film goes on in file order.
    private func resolveProvisionalJump(_ session: MKVToHLSRemuxSession) {
        guard let provisional = stateLock.withLock({ lockedProvisional }) else { return }
        let durations = Self.playerTimeline(session)
        let target = session.targetDuration
        func start(_ index: Int) -> Double { Self.segmentStart(index: index, durations: durations, targetDuration: target) }
        let cursor = session.nextSegmentIndex
        let (played, wanted) = stateLock.withLock { (lockedPlayedSeconds, lockedWantedSeconds) }
        let outcome = RemuxRunPlanner.provisionalOutcome(played: played, wanted: wanted,
                                                         targetStartSeconds: start(provisional.target),
                                                         runEndSeconds: start(max(cursor, provisional.target)),
                                                         oldFrontierSeconds: start(provisional.oldFrontier))
        if outcome != .revert { revertGate.reset() }
        switch outcome {
        case .keep:
            return
        case .commit:
            let below = session.missingSegments().intersection(IndexSet(integersIn: 0..<cursor))
            let givenUp: IndexSet = stateLock.withLock {
                let holes = below.subtracting(lockedPruned)
                lockedPruned.formUnion(holes)
                lockedNeverWritten.formUnion(holes)
                lockedProvisional = nil
                return holes
            }
            logResume("bounded: jump committed (played \(Self.tenths(played ?? 0)) s)"
                      + (givenUp.isEmpty ? "" : " — segment(s) \(Self.rangesDescription(givenUp)) given up"))
            resolveHeldRequestsSoon()
        case .revert:
            guard let position = wanted else { return }
            let low = RemuxRunPlanner.lowSegment(playerSeconds: position, durations: durations, targetDuration: target)
            guard revertGate.admit(segment: low, now: Self.uptime, explicit: false) else {
                if let delay = revertGate.delayUntilAdmission(now: Self.uptime) { scheduleTick(after: delay + 0.02) }
                return
            }
            revertProvisionalJump(session, provisional, wanted: position)
        }
    }

    private func revertProvisionalJump(_ session: MKVToHLSRemuxSession, _ provisional: ProvisionalJump, wanted: Double) {
        let highWater = session.progress.segmentsWritten
        let offsets = session.segmentSourceOffsets()
        let pruned = stateLock.withLock { lockedPruned }
        let holes = session.missingSegments().subtracting(pruned)
        // Where the pass goes back to: the old frontier, unless what it would
        // read there was released before the jump (a tight budget keeps little
        // behind the reader) — then the first hole that can still be read.
        // What lies before it is lost.
        var lost = IndexSet()
        var back: Int?
        var candidate = holes.integerGreaterThanOrEqualTo(provisional.oldFrontier)
        while let hole = candidate, back == nil, lost.count < 8 {
            let readFrom = hole >= 1 && hole - 1 < offsets.count ? offsets[hole - 1] : provisional.readerBefore
            if readFrom >= provisional.readerBefore
                || (torrent?.firstMissingOffset(readFrom) ?? readFrom) >= provisional.readerBefore {
                back = hole
            } else {
                lost.insert(hole)
                candidate = holes.integerGreaterThan(hole)
            }
        }
        guard let destination = back,
              performJump(session, toSegment: destination, reason: .revert, playerSeconds: nil) else { return }
        // What the pass wrote past the old frontier: deleted, holes again.
        var island = IndexSet(integersIn: min(destination, highWater)..<highWater)
        island.subtract(session.missingSegments())
        island.subtract(pruned)
        // Under the eviction passes' lock: none takes one of these for a
        // segment to prune while it becomes a hole.
        let taken = pruneLock.withLock { session.markMissing(island) }
        deleteSegmentFiles(session, taken)
        let hadWait: Bool = stateLock.withLock {
            lockedPruned.formUnion(lost)
            lockedNeverWritten.formUnion(lost)
            lockedProvisional = nil
            defer { lockedJumpWait = nil }
            return lockedJumpWait != nil
        }
        logResume("bounded: jump reverted (wanted \(Self.tenths(wanted)) s) — the pass is back at segment \(destination)"
                  + (taken.isEmpty ? "" : ", segment(s) \(Self.rangesDescription(taken)) deleted")
                  + (lost.isEmpty ? "" : ", segment(s) \(Self.rangesDescription(lost)) lost (their data was released)"))
        if hadWait { notifyJumpState(.landed(playerSeconds: wanted)) }
        resolveHeldRequestsSoon()
    }

    /// (prefix, extension) of the media files of one segment index, every rendition.
    private func segmentFileNames(_ session: MKVToHLSRemuxSession) -> [(String, String)] {
        [session.video?.segmentPrefix ?? "vseg"].map { ($0, "m4s") }
            + session.audioRenditions.map { ($0.segmentPrefix, "m4s") }
            + session.subtitleRenditions.map { ($0.segmentPrefix, "vtt") }
    }

    /// Deletes the files of these segments (each index under `fileLock`: a
    /// file being served is opened first).
    private func deleteSegmentFiles(_ session: MKVToHLSRemuxSession, _ indexes: IndexSet) {
        let names = segmentFileNames(session)
        let fm = FileManager.default
        for index in indexes {
            fileLock.withLock {
                for (prefix, ext) in names {
                    try? fm.removeItem(at: outputDir.appendingPathComponent("\(prefix)\(index).\(ext)"))
                }
            }
        }
    }

    // MARK: - Segment pruning

    /// Numeric index of a media segment (`vsegN.m4s`, `a{i}segN.m4s`,
    /// `s{j}segN.vtt`), nil for init segments / anything else.
    static func segmentIndex(_ name: String) -> Int? {
        guard name.hasSuffix(".m4s") || name.hasSuffix(".vtt"),
              let range = name.range(of: "seg", options: .backwards) else { return nil }
        let digits = name[range.upperBound...].prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Rendition number of `audio{i}_init.mp4` / `a{i}seg…` / `s{j}seg…`.
    private static func renditionNumber(_ name: String) -> Int? {
        let body: Substring
        if name.hasPrefix("audio") { body = name.dropFirst("audio".count) }
        else if name.hasPrefix("a") || name.hasPrefix("s") { body = name.dropFirst() }
        else { return nil }
        let digits = body.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    /// Segment `index` was deleted for good. Index 0 never is: any fresh
    /// AVPlayerItem (a starvation rebuild, an audio-rendition restore) loads
    /// it first, whatever its target.
    private func isPruned(_ index: Int) -> Bool {
        index > 0 && stateLock.withLock { lockedPruned.contains(index) }
    }

    /// A media segment request: anchors the lookahead while it is still
    /// wanted (`lookaheadAnchor`); evidence of where AVPlayer plays for
    /// `prunedRequestDecision`.
    private func noteRequested(_ index: Int) {
        let now = Self.uptime
        stateLock.withLock { lockedRecentRequests[index] = now }
    }

    /// The segment durations AVPlayer's clock runs on — the PLAYER timeline:
    /// the EXTINF list every media playlist of the session serves, i.e. its
    /// frozen VOD list (`playerTimelineDurations()`, which can differ from
    /// what the remux really cuts), else — an EVENT session, whose playlists
    /// list the written segments, or a VOD one before its first playlist —
    /// the durations of the segments written so far. Every position (`played`,
    /// `wanted`, `isAvailable`, the callback's argument), anchor and segment
    /// span is mapped through it (past its end: the target grid); byte and
    /// rate maths keep `segmentDurations()`.
    private static func playerTimeline(_ session: MKVToHLSRemuxSession) -> [Double] {
        session.playerTimelineDurations() ?? session.segmentDurations()
    }

    /// Index of the segment whose span [start, end) holds `playerSeconds`
    /// (0-based) on the player timeline `durations` (`playerTimeline`) —
    /// past its end: estimated on the target grid.
    /// `index` — a segment of the player's timeline a jump may be decided for
    /// — brought back to the plan's last real segment when it lies past it: a
    /// position at or past the end of the list, or in the film's last frame
    /// unit (which only the pass that finishes writes), is served by a jump to
    /// the last segment a jump can go to, not by the whole download in order.
    static func jumpableSegment(_ index: Int, _ session: MKVToHLSRemuxSession) -> Int {
        guard let last = session.lastJumpableSegment else { return index }
        return min(index, last)
    }

    static func segmentIndex(coveringPlayerSeconds playerSeconds: Double, durations: [Double], targetDuration: Double) -> Int {
        var elapsed = 0.0
        for (index, duration) in durations.enumerated() {
            elapsed += duration
            if playerSeconds < elapsed { return index }
        }
        return durations.count + Int(max(0, playerSeconds - elapsed) / max(0.5, targetDuration))
    }

    /// Start (s) of segment `index` on the player timeline `durations`: the
    /// sum of the durations before it — past their end, estimated on the
    /// target grid (the inverse of `segmentIndex(coveringPlayerSeconds:…)`).
    static func segmentStart(index: Int, durations: [Double], targetDuration: Double) -> Double {
        let written = min(max(0, index), durations.count)
        return durations.prefix(written).reduce(0, +)
            + Double(max(0, index - durations.count)) * max(0.5, targetDuration)
    }

    /// Thin wrapper kept for the test harnesses: equivalent to
    /// `updatePlaybackPositions(played: playheadSeconds, wanted: playheadSeconds)`,
    /// `playheadSeconds` being a position playback actually REACHED. It moves
    /// the lookahead there; over the disk budget, the segments furthest from
    /// it go first — never segment 0, nor those overlapping
    /// [playheadSeconds − `minimumKeepBehindSeconds`, playheadSeconds + L].
    func pruneSegments(playheadSeconds: Double) {
        updatePlaybackPositions(played: playheadSeconds, wanted: playheadSeconds)
    }

    /// Logs (once per episode) a reported `wanted` position past the remuxed
    /// range (the player-timeline start of the next segment to write) while
    /// the remux is still producing: the pump runs ahead to it.
    private func noteWantedPastRemux(_ wanted: Double?) {
        guard let session = session else { return }
        let progress = session.progress
        let remuxed = Self.segmentStart(index: progress.segmentsWritten, durations: Self.playerTimeline(session),
                                        targetDuration: session.targetDuration)
        let past = wanted.map { !progress.finished && $0 > remuxed + session.targetDuration } ?? false
        let episodeStarts: Bool = stateLock.withLock {
            defer { lockedWantedPastRemux = past }
            return past && !lockedWantedPastRemux
        }
        if episodeStarts, let wanted = wanted {
            print("[Remux] wanted position \(String(format: "%.1f", wanted)) s is past the remuxed range "
                  + "(\(String(format: "%.1f", remuxed)) s): the remux pumps ahead to it")
        }
    }

    // MARK: - Disk budget

    /// Who runs an eviction pass (`enforceDiskBudget`).
    private enum BudgetPass {
        /// The pump queue: the budget is re-evaluated first when stale, and
        /// the files are deleted at once (the next write finds the space).
        case pump
        /// An owner's report (main): a stale budget is re-evaluated on
        /// `budgetQueue` (which then runs its own pass); the files are deleted
        /// on a background queue.
        case report
        /// `budgetQueue`, right after an evaluation: the files are deleted at
        /// once.
        case afterEvaluation
    }

    /// Evicts, in every rendition, what the disk budget doesn't allow: while
    /// the deletable segments kept on disk exceed the allowance of the latest
    /// evaluation, the unprotected one furthest from the positions
    /// (`budgetPositions`: `played` and `wanted`, 0 while neither is
    /// reported, the start of the lookahead anchor — `anchor`, else the
    /// current one — and the start of the sticky budget anchor, first moved
    /// down to the lookahead anchor when it no longer reaches the positions:
    /// `stickyBudgetAnchor`) goes first (`evictionVictims`).
    /// `forceEvaluation` (the pump, after a failed write) re-evaluates the
    /// budget first whatever its age. Each index goes into `prunedIndexes`
    /// first (404 / `onUnavailableSegmentRequested` from then on), then its
    /// files are deleted. Any thread; passes are serialized (`pruneLock`).
    private func enforceDiskBudget(_ pass: BudgetPass, forceEvaluation: Bool = false, anchor: Int? = nil) {
        guard let session = session else { return }
        switch pass {
        case .pump: if forceEvaluation || budgetIsStale { evaluateDiskBudget() }
        case .report: scheduleBudgetEvaluationIfStale()
        case .afterEvaluation: break
        }
        // Segment spans and positions on the player timeline; bytes as written.
        // The holes a jump skipped are not on disk: neither counted nor
        // evicted (read before the bytes: a hole a pass fills meanwhile stays
        // out of this pass's victims).
        let holes = session.missingSegments()
        let durations = Self.playerTimeline(session)
        let bytes = session.segmentBytes()
        let target = session.targetDuration
        let anchorIndex = anchor ?? currentLookaheadAnchor(durations: durations, targetDuration: target)
        let anchorStart = Self.segmentStart(index: anchorIndex, durations: durations, targetDuration: target)
        let (victims, allowed, positions, pruned): ([Int], Int64, [Double], IndexSet) = pruneLock.withLock {
            let (played, wanted, pruned, allowed, stickyStart) = stateLock.withLock {
                () -> (Double?, Double?, IndexSet, Int64, Double?) in
                let sticky = Self.stickyBudgetAnchor(lockedStickyAnchor, anchor: anchorIndex,
                                                     played: lockedPlayedSeconds, wanted: lockedWantedSeconds,
                                                     durations: durations, targetDuration: target,
                                                     protectBehind: lockedProtectBehind)
                lockedStickyAnchor = sticky
                // Only when it adds something: at the anchor it is the anchor.
                let stickyStart = sticky.flatMap { $0 == anchorIndex ? nil
                    : Self.segmentStart(index: $0, durations: durations, targetDuration: target) }
                return (lockedPlayedSeconds, lockedWantedSeconds, lockedPruned, lockedAllowedKeptBytes, stickyStart)
            }
            let protectBehind = stateLock.withLock { lockedProtectBehind }
            let positions = Self.budgetPositions(played: played, wanted: wanted, anchorStart: anchorStart,
                                                 stickyStart: stickyStart)
            // Bounded storage: what lies ahead of the playhead is never
            // written again (the remux reads forward, and the torrent data
            // there is released): behind it goes first. Full mode: unchanged.
            let boundedPlayhead = isStorageBounded ? [played, wanted].compactMap { $0 }.min() : nil
            var victims = Self.evictionVictims(durations: durations, segmentBytes: bytes,
                                               pruned: holes.isEmpty ? pruned : pruned.union(holes),
                                               positions: positions, allowedKeptBytes: allowed,
                                               protectBehind: protectBehind, behindFirstOf: boundedPlayhead)
            if !victims.isEmpty, session.hasJumped {
                // A segment an undone jump took back since the bytes were read
                // (`revertProvisionalJump`, under this lock too) is a hole now,
                // not something to prune.
                let missing = session.missingSegments()
                victims.removeAll { missing.contains($0) }
            }
            guard !victims.isEmpty else { return ([], allowed, positions, pruned) }
            let evicted = IndexSet(victims)
            stateLock.withLock { lockedPruned.formUnion(evicted) }
            return (victims, allowed, positions, pruned.union(evicted))
        }
        guard !victims.isEmpty else { return }
        let names = [session.video?.segmentPrefix ?? "vseg"]
            .map { ($0, "m4s") }
            + session.audioRenditions.map { ($0.segmentPrefix, "m4s") }
            + session.subtitleRenditions.map { ($0.segmentPrefix, "vtt") }
        let directory = outputDir
        let fileLock = self.fileLock
        let delete = {
            let fm = FileManager.default
            for index in victims {
                // Per index: a file being handed to GCDWebServer is opened
                // first (`answer`), and a request waits for one index at most.
                fileLock.withLock {
                    for (prefix, ext) in names {
                        try? fm.removeItem(at: directory.appendingPathComponent("\(prefix)\(index).\(ext)"))
                    }
                }
            }
        }
        if case .report = pass { DispatchQueue.global(qos: .utility).async(execute: delete) } else { delete() }
        // Coalesced log: at most one line per `budgetRefreshInterval`.
        let now = Self.uptime
        let earlier: Int? = stateLock.withLock {
            if let last = lockedEvictionLoggedAt, now - last < Self.budgetRefreshInterval {
                lockedEvictedSinceLog += victims.count
                return nil
            }
            lockedEvictionLoggedAt = now
            let earlier = lockedEvictedSinceLog
            lockedEvictedSinceLog = 0
            return earlier
        }
        guard let earlier = earlier else { return }
        let count = min(durations.count, bytes.count)
        let kept = count > 1 ? (1..<count).reduce(Int64(0)) { pruned.contains($1) ? $0 : $0 + bytes[$1] } : 0
        print("[Remux] disk budget: evicted segment(s) \(Self.rangesDescription(IndexSet(victims)))"
              + (earlier > 0 ? " (+\(earlier) since the last log)" : "")
              + ", the furthest from \(positions.map { String(format: "%.1f", $0) }.joined(separator: " / ")) s; "
              + String(format: "deletable segments kept %.1f MB, allowed %.1f MB", Double(kept) / 1e6, Double(allowed) / 1e6))
    }

    /// The positions the disk budget protects around (pure): `played` and
    /// `wanted` — 0 while neither is known: a fresh item that isn't
    /// positioned yet loads segment 0 and prefetches from there (its resume
    /// seek comes once it is ready) —, `anchorStart`, the start of the
    /// lookahead anchor segment, and `stickyStart`, the start of the sticky
    /// budget anchor segment (`stickyBudgetAnchor`; nil when it is the
    /// anchor) when it lies ahead of one of those reported positions: it
    /// keeps what the pump wrote ahead of where playback is — behind all of
    /// them (playback moved on while the pump wrote nothing: a finished
    /// remux) it would only keep media behind their 3 min.
    static func budgetPositions(played: Double?, wanted: Double?, anchorStart: Double,
                                stickyStart: Double? = nil) -> [Double] {
        let reported = [played, wanted].compactMap { $0 }
        let positions = reported.isEmpty ? [0] : reported
        let sticky = stickyStart.flatMap { start in positions.contains { start > $0 } ? start : nil }
        return positions + [anchorStart] + (sticky.map { [$0] } ?? [])
    }

    /// The sticky budget anchor an eviction pass protects around (pure; a
    /// segment index, nil while the pump never wrote toward an anchor).
    /// `sticky` is the highest lookahead anchor the pump wrote toward or
    /// held at its limit for (`raiseStickyAnchor`): it follows the anchor
    /// forward — a far one the pump runs to included —, and does NOT fall
    /// back with it when AVPlayer's requests age out (a pause > 30 s with a
    /// full buffer: AVPlayer asks for nothing) nor when the playhead moves
    /// back (a rewind). So the lookahead the pump already wrote ahead of the
    /// region being played, up to sticky + L, stays protected: playing on
    /// after a pause, or after a rewind within the kept media, never runs
    /// into a hole the budget made (the pump never writes an evicted segment
    /// again). It is set to the current `anchor` only once its protected
    /// region [start − `protectBehind`, start + `lookahead`] no longer
    /// reaches the region of any position — `played`, `wanted` or the
    /// anchor's start: none within `protectBehind` + `lookahead` (6 min) of
    /// its start. That is a jump away from it: back from a far seek (its
    /// target region is evictable again, like the span the seek skipped), a
    /// rewind by more than about 6 min, or a far resume target leaving behind
    /// the start-up region an unpositioned item made the pump write. It
    /// writes nothing: it keeps what the pump wrote for an earlier anchor
    /// (never past that anchor + L) — past the positions' own regions, after
    /// a pause AVPlayer's forward buffer, after a rewind by D that plus D, at
    /// most 6 min.
    static func stickyBudgetAnchor(_ sticky: Int?, anchor: Int, played: Double?, wanted: Double?,
                                   durations: [Double], targetDuration: Double,
                                   protectBehind: Double = RemuxPlayback.minimumKeepBehindSeconds,
                                   lookahead: Double = RemuxPlayback.lookaheadSeconds) -> Int? {
        guard let sticky = sticky, sticky != anchor else { return sticky }
        let start = segmentStart(index: sticky, durations: durations, targetDuration: targetDuration)
        let anchorStart = segmentStart(index: anchor, durations: durations, targetDuration: targetDuration)
        let reach = max(0, protectBehind) + max(0, lookahead)
        let near = [played, wanted, anchorStart].compactMap { $0 }.contains { abs(start - $0) <= reach }
        return near ? sticky : anchor
    }

    /// The pump wrote toward `anchor`, or holds at its lookahead limit (its
    /// whole lookahead is written): raises the sticky budget anchor to it
    /// (`stickyBudgetAnchor`). Pump queue.
    private func raiseStickyAnchor(to anchor: Int) {
        stateLock.withLock { lockedStickyAnchor = max(lockedStickyAnchor ?? anchor, anchor) }
    }

    /// The disk budget (pure): how many bytes of deletable segments —
    /// written, not pruned, index ≥ 1, every rendition — the remux may keep
    /// on disk:
    /// `availableBytes + keptDeletableBytes − reserveBytes − remainingTorrentBytes − lookaheadSeconds × rate`,
    /// at least 0. `available + kept` is the room the remux would have if it
    /// kept nothing; the reserve (2 GiB) is never used; what the torrent still
    /// has to write is the torrent's; one lookahead at the output rate stays
    /// free for what no budget evicts (the protected segments around the
    /// positions, the segment being written). Between two evaluations the
    /// value stands: the remux's and the torrent's own writes and deletions
    /// cancel out in the formula. Free space or a rate that is unknown,
    /// zero or not finite → 0: every unprotected segment goes.
    static func allowedKeptBytes(availableBytes: Int64?, keptDeletableBytes: Int64, remainingTorrentBytes: Int64,
                                 outputBytesPerSecond: Double?, lookaheadSeconds: Double = RemuxPlayback.lookaheadSeconds,
                                 reserveBytes: Int64 = RemuxPlayback.rewindReserveBytes) -> Int64 {
        guard let available = availableBytes, let rate = outputBytesPerSecond, rate.isFinite, rate > 0 else { return 0 }
        let room = Double(available) + Double(max(0, keptDeletableBytes)) - Double(max(0, reserveBytes))
            - Double(max(0, remainingTorrentBytes)) - max(0, lookaheadSeconds) * rate
        guard room.isFinite, room > 0 else { return 0 }
        return room >= Double(Int64.max) ? Int64.max : Int64(room)
    }

    /// The rewind depth (s) a budget of `allowedKeptBytes` gives linear
    /// playback, which keeps [played − W, played + lookahead] (pure):
    /// `allowed / rate − lookahead`, at least `minimum` — what the budget
    /// protects behind every position anyway. Unknown, zero or non-finite
    /// rate → `minimum`.
    static func rewindSeconds(allowedKeptBytes: Int64, outputBytesPerSecond: Double?,
                              lookaheadSeconds: Double = RemuxPlayback.lookaheadSeconds,
                              minimum: Double = RemuxPlayback.minimumKeepBehindSeconds) -> Double {
        guard let rate = outputBytesPerSecond, rate.isFinite, rate > 0 else { return minimum }
        let seconds = Double(max(0, allowedKeptBytes)) / rate - max(0, lookaheadSeconds)
        return seconds.isFinite ? max(minimum, seconds) : minimum
    }

    /// The disk budget's evictions (pure), in order: while the deletable
    /// segments kept on disk — written (`segmentBytes`, per index, every
    /// rendition; their spans on the player timeline `durations`, which may
    /// list more segments than were written), not in `pruned`, index ≥ 1 —
    /// exceed `allowedKeptBytes`, the unprotected one furthest from every
    /// position.
    /// Protected: segment 0, and every segment overlapping
    /// [X − protectBehind, X + lookahead] for a position X. Distance from X:
    /// X − the segment's end when it ends at or before X (behind), else its
    /// start − (X + lookahead) (ahead); the smallest over the positions
    /// counts, and ties go to the lower index. Empty when everything fits —
    /// also when only protected segments are left over the budget.
    /// `behindFirstOf` (bounded storage: the playhead, the lower of `played`
    /// and `wanted`): every segment that ends at or before it goes before any
    /// segment past it, each group furthest first — after a rewind the media
    /// the remux wrote ahead of the new playhead is what playback reaches
    /// next, and it can't be written again. nil: distance alone (full mode).
    static func evictionVictims(durations: [Double], segmentBytes: [Int64], pruned: IndexSet, positions: [Double],
                                allowedKeptBytes: Int64,
                                protectBehind: Double = RemuxPlayback.minimumKeepBehindSeconds,
                                lookahead: Double = RemuxPlayback.lookaheadSeconds,
                                behindFirstOf playhead: Double? = nil) -> [Int] {
        let count = min(durations.count, segmentBytes.count)
        guard count > 1 else { return [] }
        var kept: Int64 = 0
        for index in 1..<count where !pruned.contains(index) { kept += max(0, segmentBytes[index]) }
        guard kept > allowedKeptBytes else { return [] }
        let xs = positions.filter { $0.isFinite }
        var candidates: [(ahead: Bool, distance: Double, index: Int)] = []
        let behindLimit = playhead.flatMap { $0.isFinite ? $0 : nil }
        var start = durations[0]
        for index in 1..<count {
            let end = start + durations[index]
            if !pruned.contains(index) {
                var distance = Double.infinity
                var isProtected = false
                for x in xs {
                    if end >= x - protectBehind && start <= x + lookahead { isProtected = true; break }
                    distance = min(distance, end <= x ? x - end : start - (x + lookahead))
                }
                let ahead = behindLimit.map { end > $0 } ?? false
                if !isProtected { candidates.append((ahead, distance, index)) }
            }
            start = end
        }
        candidates.sort {
            if $0.ahead != $1.ahead { return !$0.ahead }
            return $0.distance != $1.distance ? $0.distance > $1.distance : $0.index < $1.index
        }
        var victims: [Int] = []
        for candidate in candidates {
            guard kept > allowedKeptBytes else { break }
            victims.append(candidate.index)
            kept -= max(0, segmentBytes[candidate.index])
        }
        return victims
    }

    /// "1…69, 131…140" (logs).
    private static func rangesDescription(_ indexes: IndexSet) -> String {
        indexes.rangeView.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)…\($0.upperBound - 1)" }
            .joined(separator: ", ")
    }

    /// Output rate (bytes per second of media) measured on the segments
    /// written so far — the larger of the whole output's average and the
    /// average of the `kept` segments (the span the budget keeps on disk), so
    /// a budget over high-bitrate scenes isn't sized with a lower overall
    /// average. nil until a second of media is written. `holes`: indexes a
    /// jump skipped — listed with their planned duration and 0 byte, they are
    /// left out of both averages (they would divide the rate).
    static func outputBytesPerSecond(segmentBytes: [Int64], durations: [Double], kept: Range<Int>? = nil,
                                     excluding holes: IndexSet = IndexSet()) -> Double? {
        let count = min(segmentBytes.count, durations.count)
        guard count > 0 else { return nil }
        func average(_ range: Range<Int>) -> Double? {
            var seconds = 0.0
            var bytes: Int64 = 0
            if holes.isEmpty {
                seconds = durations[range].reduce(0, +)
                bytes = segmentBytes[range].reduce(0, +)
            } else {
                for index in range where !holes.contains(index) {
                    seconds += durations[index]
                    bytes += segmentBytes[index]
                }
            }
            guard seconds >= 1, bytes > 0 else { return nil }
            return Double(bytes) / seconds
        }
        guard let overall = average(0..<count) else { return nil }
        if let kept = kept?.clamped(to: 0..<count), !kept.isEmpty, let local = average(kept) {
            return max(overall, local)
        }
        return overall
    }

    /// Free space of the volume holding `url` (or its parent while it
    /// doesn't exist), read afresh on every call, from any thread:
    /// `volumeAvailableCapacityForImportantUsage`, falling back to
    /// `volumeAvailableCapacity` (the only one tvOS has);
    /// `freeSpaceProvider` first. Foundation caches resource values on a URL
    /// instance, and a cache filled off the main run loop (the pump, the
    /// budget queue) never expires: each query goes through a NEW URL with
    /// an empty cache, never through `url` itself (every copy of which
    /// shares one cache).
    static func availableCapacity(of url: URL) -> Int64? {
        if let provider = freeSpaceProvider, let value = provider(url) { return value }
        for path in [url.path, url.deletingLastPathComponent().path] {
            var candidate = URL(fileURLWithPath: path)
            candidate.removeAllCachedResourceValues()
            #if os(tvOS)
            guard let values = try? candidate.resourceValues(forKeys: [.volumeAvailableCapacityKey]) else { continue }
            if let capacity = values.volumeAvailableCapacity { return Int64(capacity) }
            #else
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
            guard let values = try? candidate.resourceValues(forKeys: keys) else { continue }
            if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
            if let capacity = values.volumeAvailableCapacity { return Int64(capacity) }
            if let important = values.volumeAvailableCapacityForImportantUsage { return important }
            #endif
        }
        return nil
    }

    /// Bytes the torrent still has to write: fileSize × (1 − totalProgress)
    /// while a streamer is attached (a preallocated torrent file has its full
    /// size from the start, its missing pieces take no space yet), else 0.
    private var remainingTorrentBytes: Int64 {
        guard let torrent = torrent else { return 0 }
        let progress = Double(torrent.totalProgress())
        let size = ((try? FileManager.default.attributesOfItem(atPath: inputFile.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, progress.isFinite else { return 0 }
        return Int64(Double(size) * min(1, max(0, 1 - progress)))
    }

    /// The disk budget is due for a re-evaluation: never evaluated, last
    /// evaluated `budgetRefreshInterval` ago, or the remux wrote
    /// `budgetRefreshBytes` since — and none is running on `budgetQueue`.
    private var budgetIsStale: Bool {
        let written = session?.bytesWritten ?? 0
        return stateLock.withLock { !lockedBudgetInFlight && isBudgetStaleLocked(writtenBytes: written) }
    }

    /// `budgetIsStale` without the in-flight test. `stateLock` held.
    private func isBudgetStaleLocked(writtenBytes: Int64) -> Bool {
        guard let at = lockedBudgetEvaluatedAt else { return true }
        return Self.uptime - at >= Self.budgetRefreshInterval
            || writtenBytes - lockedBudgetEvaluatedBytes >= Self.budgetRefreshBytes
    }

    /// A report's pass: a stale budget is re-evaluated on `budgetQueue` (one
    /// evaluation at a time), followed there by an eviction pass.
    private func scheduleBudgetEvaluationIfStale() {
        let written = session?.bytesWritten ?? 0
        let schedule: Bool = stateLock.withLock {
            guard !lockedBudgetInFlight, isBudgetStaleLocked(writtenBytes: written) else { return false }
            lockedBudgetInFlight = true
            return true
        }
        guard schedule else { return }
        budgetQueue.async { [weak self] in
            guard let self = self else { return }
            self.evaluateDiskBudget()
            self.stateLock.withLock { self.lockedBudgetInFlight = false }
            self.enforceDiskBudget(.afterEvaluation)
        }
    }

    /// Re-evaluates the disk budget (any thread) with a FRESH free-space
    /// reading (`availableCapacity`), the deletable segments kept now, what
    /// the torrent still has to write and the output rate; logs it when the
    /// allowance moved by more than 20 %. While no output rate is measurable
    /// yet nothing changes: the allowance stays 0 and "not evaluated".
    private func evaluateDiskBudget() {
        guard let session = session else { return }
        let writtenBytes = session.bytesWritten
        let holes = session.missingSegments()
        let durations = session.segmentDurations()
        let bytes = session.segmentBytes()
        let pruned = stateLock.withLock { lockedPruned }
        // Every segment on disk the budget could delete: all written ones but
        // segment 0, the pruned ones and the holes a jump skipped.
        let count = min(durations.count, bytes.count)
        var kept = IndexSet(integersIn: min(1, count)..<count)
        kept.subtract(pruned)
        kept.subtract(holes)
        let span = kept.first.flatMap { first in kept.last.map { first..<($0 + 1) } }
        guard let rate = Self.outputBytesPerSecond(segmentBytes: bytes, durations: durations, kept: span,
                                                   excluding: holes) else { return }
        let keptBytes = kept.reduce(Int64(0)) { $0 + bytes[$1] }
        if isStorageBounded, let boundedSession = boundedSession {
            evaluateBoundedDiskBudget(boundedSession, writtenBytes: writtenBytes, keptBytes: keptBytes, rate: rate)
            return
        }
        let available = Self.availableCapacity(of: outputDir)
        let remaining = remainingTorrentBytes
        let allowed = Self.allowedKeptBytes(availableBytes: available, keptDeletableBytes: keptBytes,
                                            remainingTorrentBytes: remaining, outputBytesPerSecond: rate)
        let changed: Bool = stateLock.withLock {
            lockedAllowedKeptBytes = allowed
            lockedBudgetRate = rate
            lockedBudgetEvaluatedAt = Self.uptime
            lockedBudgetEvaluatedBytes = writtenBytes
            if let logged = lockedLoggedAllowance, abs(Double(allowed) - Double(logged)) <= 0.2 * Double(logged) { return false }
            lockedLoggedAllowance = allowed
            return true
        }
        if changed {
            func gb(_ value: Int64?) -> String { value.map { String(format: "%.2f GB", Double($0) / 1e9) } ?? "?" }
            let rewind = Self.rewindSeconds(allowedKeptBytes: allowed, outputBytesPerSecond: rate)
            print("[Remux] disk budget: \(gb(allowed)) of segments may stay on disk (free \(gb(available)), "
                  + "own kept \(gb(keptBytes)), reserve \(gb(Self.rewindReserveBytes)), torrent left \(gb(remaining)), "
                  + "lookahead \(gb(Int64(Self.lookaheadSeconds * rate))), remux \(String(format: "%.2f", rate / 1e6)) MB/s)"
                  + " — rewind window of linear playback ≈ \(rewind >= 1e7 ? "∞" : "\(Int(rewind.rounded())) s")")
        }
    }

    /// Bounded mode's `evaluateDiskBudget`: the allowance is the HLS share
    /// of the split (`StorageBudget.hlsAllowedBytes`, fresh free space, the
    /// torrent's budget and what it holds on disk) — no 2 GiB reserve, no
    /// remaining-torrent term — and the eviction's protected span behind
    /// each position follows the split's rewind (60…180 s).
    private func evaluateBoundedDiskBudget(_ boundedSession: BoundedStorageSession, writtenBytes: Int64,
                                           keptBytes: Int64, rate: Double) {
        let split = boundedSession.remuxSplit(hlsDeletableBytes: keptBytes, outputBytesPerSecond: rate)
        let allowed = split.hlsAllowedBytes
        let changed: Bool = stateLock.withLock {
            lockedAllowedKeptBytes = allowed
            lockedBudgetRate = rate
            lockedBudgetEvaluatedAt = Self.uptime
            lockedBudgetEvaluatedBytes = writtenBytes
            lockedProtectBehind = split.protectBehindSeconds
            if let logged = lockedLoggedAllowance, abs(Double(allowed) - Double(logged)) <= 0.2 * Double(logged) { return false }
            lockedLoggedAllowance = allowed
            return true
        }
        if changed {
            func gb(_ value: Int64) -> String { String(format: "%.2f GB", Double(value) / 1e9) }
            print("[Remux] disk budget (bounded storage): \(gb(allowed)) of segments may stay on disk "
                  + "(room \(gb(split.roomBytes)) after the \(gb(BoundedStorage.reserveBytes)) reserve, "
                  + "own kept \(gb(keptBytes)), torrent budget \(gb(split.torrentBudget)), "
                  + "HLS ahead \(gb(split.hlsAheadBytes)), remux \(String(format: "%.2f", rate / 1e6)) MB/s)"
                  + " — native rewind ≈ \(Int(split.rewindSeconds.rounded())) s, protected \(Int(split.protectBehindSeconds)) s")
        }
    }

    /// Tells the torrent where to download next (pump queue, after each
    /// tick; `RemuxSteering.readPosition`): in bounded mode where the remux
    /// reads — the window follows the reader; in both modes the resume point
    /// while a prepared resume waits, then the pass's reader once a jump was
    /// made. Never in full mode for a film played in file order
    /// (PopcornTorrent's own window, unchanged).
    private func reportReadPosition(_ session: MKVToHLSRemuxSession) {
        guard let torrent = torrent else { return }
        let (stopped, prepared, nudge) = stateLock.withLock { (lockedStopped, lockedSteeringOffset, lockedNudgeOffset) }
        guard let offset = RemuxSteering.readPosition(isStopped: stopped, preparedOffset: prepared,
                                                      isBounded: isStorageBounded, hasJumped: session.hasJumped,
                                                      readerOffset: session.consumedInputOffset,
                                                      nudgeOffset: nudge) else { return }
        torrent.setReadPosition(offset)
    }

    // MARK: A late jump's wait, made known to the engine (pump queue unless noted)

    /// The engine's local server (`PlaybackRouting.playableLocalURL`: 127.0.0.1),
    /// set by the player; nil: no request is ever made (`RemuxWaitNudge`).
    var engineServerURL: URL? {
        get { stateLock.withLock { lockedEngineServerURL } }
        set { stateLock.withLock { lockedEngineServerURL = newValue } }
    }

    /// After every tick (`RemuxWaitNudge`): while a jump somebody waits on is
    /// late in full storage mode, one request in flight per missing piece of
    /// what its first two segments need; none otherwise.
    private func updateWaitNudge(_ session: MKVToHLSRemuxSession) {
        let wait = stateLock.withLock { lockedJumpWait }
        guard let wait = wait, let torrent = torrent else {
            cancelWaitNudge("no jump waits")
            return
        }
        // What the player waits for there: the jump's first two segments (the
        // first alone when it is the plan's last).
        let missing = session.missingSegments()
        let highWater = session.progress.segmentsWritten
        func written(_ index: Int) -> Bool { index < highWater && !missing.contains(index) }
        let lastNeeded = session.jumpTarget(forSegment: wait.segment + 1) != nil ? wait.segment + 1 : wait.segment
        guard !(written(wait.segment) && written(lastNeeded)) else {
            cancelWaitNudge("the jump's first segments are written")
            return
        }
        let now = Self.uptime
        let reader = session.consumedInputOffset
        if nudgeTrack?.waitStartedAt != wait.startedAt {
            nudgeTrack = NudgeTrack(waitStartedAt: wait.startedAt, reader: reader, since: wait.startedAt)
        } else if nudgeTrack?.reader != reader {
            nudgeTrack?.reader = reader
            nudgeTrack?.since = now
        }
        guard let track = nudgeTrack else { return }
        let bounded = isStorageBounded
        let strategy = RemuxWaitNudge.strategy
        let alreadyLate = track.late
        // Cheap until the pass has stood still for the shortest lateness.
        guard !bounded, strategy != .off,
              alreadyLate || now - track.since >= RemuxWaitNudge.minimumLateSeconds else {
            cancelWaitNudge(bounded ? "bounded storage" : "not late")
            return
        }
        let size = torrent.fileSize()
        let pieceLength = torrent.pieceLength()
        let head = torrent.firstMissingOffset(0)
        let phase: Int64? = pieceLength > 0 && head > 0 && head < size ? head % pieceLength : nil
        // The same end as the share on screen (`jumpNeedEnd`), the file's end when not known.
        let needEnd = Self.jumpNeedEnd(session, segment: wait.segment, fileSize: size) ?? size
        let input = RemuxWaitNudge.Input(strategy: strategy, isBounded: bounded, jumpWaiting: true,
                                         startWritten: false, readerOffset: reader,
                                         secondsBlocked: now - track.since,
                                         firstMissing: torrent.firstMissingOffset(reader),
                                         demuxerBlocked: session.demuxerBlockedOffset, needEnd: needEnd,
                                         fileSize: size, pieceLength: pieceLength, piecePhase: phase,
                                         downloadRate: torrent.downloadRate(), alreadyLate: alreadyLate)
        let wanted = RemuxWaitNudge.requests(input) { torrent.firstMissingOffset($0) }
        guard !wanted.isEmpty, let waiter = waitNudgeExecutor(torrent) else {
            cancelWaitNudge(wanted.isEmpty ? "nothing missing to wait for" : "no engine server")
            return
        }
        let plan = RemuxWaitNudge.plan(inFlight: waiter.inFlight, wanted: wanted, strategy: strategy)
        waiter.apply(plan)
        stateLock.withLock { lockedNudgeOffset = wanted.first?.offset }
        if !alreadyLate {
            nudgeTrack?.late = true
            let rate = torrent.downloadRate()
            logResume("jump wait late: the pass has read nothing for \(Self.tenths(now - track.since)) s at \(reader), "
                      + "blocked at \(wanted[0].offset) (\(Self.tenths(Double(max(0, needEnd - reader)) / 1_048_576)) MiB "
                      + "still needed, \(rate) B/s) — the engine is asked for \(wanted.count) piece(s) "
                      + "(\(strategy.rawValue), its server) so that it treats them as waited for")
        } else if !plan.start.isEmpty {
            logResume("jump wait: the engine is asked for \(plan.start.count) more piece(s) from \(plan.start[0].offset) "
                      + "(\(waiter.inFlight.count) in flight, reader \(reader))")
        }
    }

    /// The executor of `updateWaitNudge`, made at its first request: the test's
    /// stand-in (`RemuxTorrentView.requestRange`) or the engine's own server.
    private func waitNudgeExecutor(_ torrent: RemuxTorrentView) -> RemuxEngineWaiter? {
        let existing: RemuxEngineWaiter?? = stateLock.withLock {
            if lockedNudgeClosed { return .some(nil) }
            return lockedNudgeWaiter.map { .some($0) }
        }
        if let existing = existing { return existing }
        let made: RemuxEngineWaiter
        if let send = torrent.requestRange {
            made = RemuxEngineWaiter(send: send)
        } else if let url = RemuxEngineHTTPSender.loopbackURL(engineServerURL) {
            let sender = RemuxEngineHTTPSender(url: url)
            made = RemuxEngineWaiter(send: { sender.send($0, done: $1) }, onClose: { sender.invalidate() })
        } else {
            if !loggedNoEngineURL {
                loggedNoEngineURL = true
                logResume("jump wait late, but the engine's local server is not known — nothing asked")
            }
            return nil
        }
        // A request that ended by itself once its piece is on disk: the next piece is asked
        // now, not at the next 1 s tick (with two in flight at most, held pieces are taken back
        // two by two). A request that failed while its piece is still missing waits for the
        // tick, as before (no loop on a server that refuses).
        made.onEnded = { [weak self] request in
            guard let self = self else { return }
            self.workQueue.async { [weak self] in
                guard let self = self, torrent.firstMissingOffset(request.offset) > request.offset else { return }
                self.scheduleTick(after: 0)
            }
        }
        let kept: RemuxEngineWaiter? = stateLock.withLock {
            if lockedNudgeClosed { return nil }
            if lockedNudgeWaiter == nil { lockedNudgeWaiter = made }
            return lockedNudgeWaiter
        }
        if kept !== made { made.close() }
        return kept
    }

    /// Every request in flight is cancelled (the jump's first segment is
    /// written, a new jump, a failure, …). Any thread.
    private func cancelWaitNudge(_ reason: String) {
        let waiter = stateLock.withLock { () -> RemuxEngineWaiter? in
            lockedNudgeOffset = nil
            return lockedNudgeWaiter
        }
        guard let count = waiter?.cancelAll(), count > 0 else { return }
        logResume("jump wait: \(count) request(s) to the engine cancelled — \(reason)")
    }

    /// `stop()`: everything cancelled for good, the HTTP session let go (the player closed, a
    /// hand-off to VLC, the next episode): said when requests were in flight.
    private func closeWaitNudge() {
        let waiter = stateLock.withLock { () -> RemuxEngineWaiter? in
            lockedNudgeClosed = true
            lockedNudgeOffset = nil
            defer { lockedNudgeWaiter = nil }
            return lockedNudgeWaiter
        }
        guard let count = waiter?.close(), count > 0 else { return }
        logResume("jump wait: \(count) request(s) to the engine cancelled — the conversion stops")
    }

    var statsSummary: String {
        guard let session = session else { return "préparation…" }
        return session.statsSummary
    }
}

/// What the remux asks of the torrent that fills its input file — the
/// streamer's own calls, as closures so that a test can stand in for it.
struct RemuxTorrentView {
    /// `PTTorrentStreamer.readPosition`: where to download next.
    var setReadPosition: (Int64) -> Void
    /// `firstMissingOffset(from:)`: the first offset at or after the
    /// argument that is not on disk (the file size when all is).
    var firstMissingOffset: (Int64) -> Int64
    var fileSize: () -> Int64
    /// The stream runs in bounded storage.
    var isBounded: () -> Bool
    /// `torrentStatus.totalProgress`.
    var totalProgress: () -> Float
    /// Every byte of the file is on disk now.
    var isFileComplete: () -> Bool
    /// The torrent's piece length (0: unknown).
    var pieceLength: () -> Int64 = { 0 }
    /// The torrent's download rate (B/s).
    var downloadRate: () -> Int64 = { 0 }
    /// Tests: stands in for the requests to the engine's server
    /// (`RemuxWaitNudge`); nil: the engine's own server (`engineServerURL`).
    var requestRange: RemuxEngineWaiter.Send?

    static func live(_ streamer: PTTorrentStreamer) -> RemuxTorrentView {
        RemuxTorrentView(setReadPosition: { streamer.readPosition = $0 },
                         firstMissingOffset: { streamer.firstMissingOffset(from: $0) },
                         fileSize: { streamer.fileSize.longLongValue },
                         isBounded: { streamer.storageMode == .bounded },
                         totalProgress: { streamer.torrentStatus.totalProgress },
                         isFileComplete: { streamer.isFileComplete },
                         pieceLength: { streamer.storageStatistics["pieceLength"]?.int64Value ?? 0 },
                         downloadRate: { Int64(max(0, streamer.torrentStatus.downloadSpeed)) })
    }
}
