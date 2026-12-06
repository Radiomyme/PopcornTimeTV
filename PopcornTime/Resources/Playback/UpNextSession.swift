import Foundation
import Combine
import PopcornKit
import PopcornTorrent

// Episode chaining (5.3.0): the app's half. One `UpNextSession` per playback
// of an episode links the player, the planner (PopcornKit `UpNextPlanner`,
// `UpNextCountdown`) and the platform's play flow. The decisions are
// PopcornKit's; the players report where they are and show the card.
//
// WHAT A PLAYER CALLS (all on the main thread):
//
//   let session = UpNextSession.begin(episode: episode, streamer: streamer, host: host)
//                                    // when playback starts; nil: a movie, the last episode,
//                                    // a show without a guide — the player does what it did
//   session?.tick(position: s, duration: d, isPlaying: wants)   // its 1 Hz clock
//   session?.itemEnded()             // its file ended; true: the session handles the end
//                                    // (do NOT close or loop yourself), false: do as before
//   session?.playerClosed()          // the user left the player (nothing starts)
//   session?.accept() / .cancel() / .chooseVersion()   // the card's buttons
//   session?.chose(torrent) / .choiceCancelled()        // what the chooser answered
//   session.card                     // @Published: the card to show (nil: none)
//
// WHAT A PLAYER (OR ITS PLATFORM) IMPLEMENTS: `UpNextSession.Host`
//
//   startNext(plan) -> Bool   tear this stream down (its data deleted: bounded
//                             storage, error -7 on the same pack), then play
//                             plan.torrent for plan.episode through the platform's
//                             normal flow; false: it could not → fallBack runs
//   fallBack(episode)         today's behaviour: playNext → chooseQuality (sources,
//                             « Always Ask » chooser, « No torrents found »)
//   chooseVersion(plan)       the chooser on the next episode, plan.torrent first;
//                             playback goes on behind; answer with chose / choiceCancelled
//   closePlayer()             close the player as at the end of an episode before 5.3
//
// If anything of the new route fails (no plan, a start refused), the
// session calls `fallBack`: the next episode still plays as it did before.

/// The setting « Autoplay next episode » (decision D8: on by default, the
/// three platforms) and how chaining reads the quality setting.
enum UpNextPreferences {
    /// A Bool; absent = on. The settings rows of the three platforms use it
    /// (`@AppStorage(UpNextPreferences.autoPlayNextKey) var autoPlayNext = true`).
    static let autoPlayNextKey = "autoPlayNextEpisode"

    static var autoPlayNext: Bool {
        get { (UserDefaults.standard.object(forKey: autoPlayNextKey) as? NSNumber)?.boolValue ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoPlayNextKey) }
    }

    /// The setting « Next Episode Card » (« Carte Épisode suivant »): how
    /// many seconds before the end of an episode its card comes, one of
    /// `UpNextCountdown.cardLeadChoices` (30 / 45 / 60 / 90); absent or
    /// anything else = 60 (`UpNextCountdown.defaultCardLead`). An Int; the
    /// rows of the three platforms read and write it here.
    static let cardLeadKey = "upNextCardLead"

    static var cardLead: TimeInterval {
        get { UpNextCountdown.cardLead(stored: UserDefaults.standard.object(forKey: cardLeadKey)) }
        set { UserDefaults.standard.set(Int(UpNextCountdown.cardLead(stored: Int(newValue))), forKey: cardLeadKey) }
    }

    /// `cardLead` in whole seconds (the settings rows).
    static var cardLeadSeconds: Int {
        get { Int(cardLead) }
        set { cardLead = TimeInterval(newValue) }
    }

    /// The card of before 5.3 (no session: native proposal without a show
    /// guide) at the same time as the session's: the setting, at most a
    /// third of a file of `duration` seconds.
    static func legacyCardLead(duration: TimeInterval, lead: TimeInterval = cardLead) -> TimeInterval {
        UpNextCountdown.effectiveCardLead(lead, duration: duration)
    }

    /// The card of before 5.3, at each 1 s tick of its countdown: the seconds left are the
    /// file's own (`remaining`: duration − current time), at most `total` — a pause or a stall
    /// holds the count, and the next episode starts at the end of the file, not 60–90 s of wall
    /// clock after the card came. Not known (no item, no duration): one second less than
    /// `previous`. 0: the end — the next episode starts.
    static func legacySecondsLeft(remaining: TimeInterval?, total: Int, previous: Int) -> Int {
        guard let remaining = remaining, remaining.isFinite else { return max(0, previous - 1) }
        return min(total, max(0, Int(remaining.rounded())))
    }

    /// "60 s before the end" (« 60 s avant la fin »).
    static func cardLeadText(_ seconds: Int) -> String {
        String(format: "Settings.UpNextCard.Value".localized, seconds)
    }

    /// The quality setting is « Always Ask ». Apple TV: "autoSelectQuality"
    /// absent or not Balanced (stored localized, `GlassSettingsStore`; Quick
    /// Start and Best Picture are Balanced with their priority); iPhone /
    /// iPad and Mac: "" (absent = Balanced).
    static var qualityAlwaysAsks: Bool {
        let stored = UserDefaults.standard.string(forKey: "autoSelectQuality")
        #if os(tvOS)
        guard let stored = stored, !stored.isEmpty else { return true }
        return stored != "Balanced" && stored != "Balanced".localized
        #else
        return stored?.isEmpty ?? false
        #endif
    }
}

/// What starts the next episode.
struct UpNextPlan {
    /// The next episode, its show attached.
    let episode: Episode
    /// The release to play; nil: none (the chooser / today's flow).
    var torrent: Torrent?
    /// The episode's releases, merged as the chooser merges them: the next
    /// stream's other releases (another source, a lighter one), the chooser's list.
    var sources: [Torrent]
    var rule: UpNextChoice.Rule
    var reasons: [String]
    /// Its subtitles when the search already answered (the start reuses them).
    var subtitles: [Subtitle]?
    /// The chooser rather than `torrent` (no clear continuity and the quality
    /// setting is « Always Ask », decision D3; or no release).
    var needsChooser: Bool
    /// The user picked it in « Choose Version »: that release streams, even
    /// when the episode was downloaded (the Mac plays a download otherwise).
    var isUsersChoice = false

    /// The card's version line: "1080p HEVC · same pack", nil when none.
    var versionLine: String? {
        guard let torrent = torrent, !needsChooser else { return nil }
        return UpNextText.versionLine(rule: rule, label: torrent.qualityLabel)
    }
}

/// The texts of the cards, the same on the three platforms.
enum UpNextText {
    /// "1080p HEVC · same pack" (`UpNext.SamePack`), "· same group",
    /// "· same quality"; the label alone for a balanced pick.
    static func versionLine(rule: UpNextChoice.Rule, label: String) -> String? {
        let label = label.isEmpty ? "?" : label
        switch rule {
        case .samePack: return String(format: "UpNext.SamePack".localized, label)
        case .sameGroup: return String(format: "UpNext.SameGroup".localized, label)
        case .sameClass, .sameResolution: return String(format: "UpNext.SameQuality".localized, label)
        case .balanced: return label
        case .none: return nil
        }
    }

    /// « Resume » / a Home card replaying the release remembered: "1080p HEVC · same release".
    static func versionLine(resume rule: UpNextResume.Rule, label: String) -> String {
        let label = label.isEmpty ? "?" : label
        return String(format: (rule == .samePack ? "UpNext.SamePack" : "UpNext.SameRelease").localized, label)
    }

    /// "S1 · E3 — Title" ("S1 · É3 — Titre").
    static func episodeTitle(_ episode: Episode) -> String {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(format: "UpNext.EpisodeTitle".localized, episode.season, episode.episode, title.isEmpty ? "" : title)
            .trimmingCharacters(in: CharacterSet(charactersIn: " —-"))
    }
}

/// What a card shows: the same model for the Apple TV cards (native and
/// VLC players) and `UpNextCardView` (iPhone / iPad, Mac).
struct UpNextCardState: Equatable {
    typealias Kind = UpNextCountdown.Card.Kind

    let kind: Kind
    /// The next episode's id.
    let episodeID: String
    /// "Next episode", "Episode finished", "Still watching?".
    let headline: String
    /// "S1 · E3 — Title".
    let title: String
    let showTitle: String?
    /// "1080p HEVC · same pack", "Finding the version…"; nil: no line.
    let versionLine: String?
    /// The episode's still, else the show's backdrop.
    let imageURL: URL?
    /// Whole seconds before it starts on its own; nil: it does not.
    let secondsLeft: Int?
    /// The countdown's full length, for a ring.
    let total: Int?
    /// "Plays automatically in 12 s"; nil without a countdown.
    var countdownText: String? {
        secondsLeft.map { String(format: "UpNext.Countdown".localized, $0) }
    }
    /// 0…1 of the countdown elapsed (a ring), nil without one.
    var progress: Double? {
        guard let left = secondsLeft, let total = total, total > 0 else { return nil }
        return min(1, max(0, 1 - Double(left) / Double(total)))
    }
    /// The « Still watching? » message ("3 episodes in a row…").
    let message: String?
    /// Where the image is also found when `imageURL` fails (the show's
    /// backdrop after the episode's still).
    var imageAlternates: [URL] = []

    /// The buttons' titles.
    var playNowTitle: String { kind == .stillWatching ? "UpNext.StillWatching.Continue".localized : "UpNext.PlayNow".localized }
    var cancelTitle: String { kind == .stillWatching ? "UpNext.StillWatching.Stop".localized : "UpNext.Cancel".localized }
    var backToVideoTitle: String { "UpNext.BackToVideo".localized }
    var chooseVersionTitle: String { "UpNext.ChooseVersion".localized }

    /// VoiceOver: one sentence.
    var accessibilityLabel: String {
        [headline, showTitle, title, versionLine, countdownText, message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

@MainActor
final class UpNextSession: ObservableObject {

    /// What the platform does for the session (see the top of this file).
    struct Host {
        var startNext: (UpNextPlan) -> Bool
        var fallBack: (Episode) -> Void
        var chooseVersion: (UpNextPlan) -> Void
        var closePlayer: () -> Void
        /// Source keys the chooser leaves out (tvOS: the sources of
        /// `AppDelegate` that did not answer).
        var excludedSourceKeys: () -> Set<String> = { [] }

        init(startNext: @escaping (UpNextPlan) -> Bool, fallBack: @escaping (Episode) -> Void,
             chooseVersion: @escaping (UpNextPlan) -> Void, closePlayer: @escaping () -> Void,
             excludedSourceKeys: @escaping () -> Set<String> = { [] }) {
            self.startNext = startNext
            self.fallBack = fallBack
            self.chooseVersion = chooseVersion
            self.closePlayer = closePlayer
            self.excludedSourceKeys = excludedSourceKeys
        }
    }

    /// Everything the session reads from the world (the tests replace it).
    struct Environment {
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// Runs `block` every `interval` seconds on the main thread until the
        /// returned cancel is called.
        var every: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void = { interval, block in
            let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { block() } }
            // Whole seconds on the card: a tenth of slack lets the system group wake-ups.
            timer.tolerance = interval / 10
            RunLoop.main.add(timer, forMode: .common)
            return { timer.invalidate() }
        }
        /// The episode's sources (EpisodeSourceResolver: 10 min cache, joined requests).
        var resolveSources: (Episode, @escaping (EpisodeSourceResolver.Sources) -> Void) -> Void = { episode, completion in
            guard let showID = episode.show?.id else { return completion(EpisodeSourceResolver.Sources()) }
            EpisodeSourceResolver.shared.resolve(showId: showID, showTitle: episode.show?.title, season: episode.season,
                                                 episode: episode.episode,
                                                 isEnough: { $0.count > 0 && $0.awaited.isEmpty }, askedAhead: true,
                                                 completion: completion)
        }
        var prefetchSubtitles: (Episode) -> Void = { SubtitleSearch.shared.prefetch(for: $0, showId: $0.show?.id) }
        var knownSubtitles: (Episode) -> [Subtitle]? = { SubtitleSearch.shared.answer(for: $0, showId: $0.show?.id) }
        var packFiles: (String) -> PackFiles? = { PlaybackReleaseRegistry.packFiles(forLink: $0) }
        var autoAdvance: () -> Bool = { UpNextPreferences.autoPlayNext }
        var qualityAlwaysAsks: () -> Bool = { UpNextPreferences.qualityAlwaysAsks }
        /// What the native player reads here (native first).
        var capabilities: () -> PlaybackCapabilities.Snapshot = { PlaybackCapabilities.current }
        var tuning: UpNextCountdown.Tuning = .standard
        var log: (String) -> Void = { print($0) }
        var date: () -> Date = Date.init

        /// The app's: the clocks, the resolver, the settings (the card's
        /// time: « Next Episode Card ») — and the DEBUG bench's tuning
        /// (`-PTDebugUpNextCardAt`, which wins, `-PTDebugUpNextStillAfter`).
        static var live: Environment {
            var environment = Environment()
            environment.tuning.cardLead = UpNextPreferences.cardLead
            #if DEBUG
            environment.tuning = UpNextDebugHooks.tuning(environment.tuning)
            #endif
            return environment
        }
    }

    /// The session of the playback in progress (one at a time).
    private(set) static var current: UpNextSession?
    /// Episodes chained by the countdown alone in a row, per show (decision D6).
    private static var chain: (showID: String, count: Int)?

    let episode: Episode
    let next: Episode
    let playing: Torrent?
    @Published private(set) var card: UpNextCardState?
    @Published private(set) var plan: UpNextPlan?

    private var countdown: UpNextCountdown
    private let host: Host
    private let environment: Environment
    private var stopTimer: (() -> Void)?
    private var prefetchedAt: TimeInterval?
    private var isOver = false
    private var lastPhase: UpNextCountdown.Phase = .idle
    /// When the session published its card (of the kind on screen): how
    /// long it has been up, for the accept line when the screen does not
    /// say (AVKit shows its proposal a second or two later).
    private var cardShownAt: TimeInterval?
    #if DEBUG
    private var debugAnswerScheduled = false
    #endif

    /// The session of `episode`'s playback, made current (the previous one
    /// ends). nil — the player then does what it did before 5.3 — for a
    /// movie, the last episode, a special, an episode whose next one cannot
    /// be played yet, a show whose guide is not loaded.
    ///
    /// - Parameters:
    ///   - playing: the release playing (default: the stream's context, else
    ///     the one noted for the episode).
    ///   - streamer: the stream (its `PlaybackStreamContext` names the release).
    static func begin(episode: Episode, playing: Torrent? = nil, streamer: PTTorrentStreamer? = nil, host: Host,
                      environment: Environment = .live) -> UpNextSession? {
        current?.end(reason: "another playback")
        guard let show = episode.show, episode.season >= 0, episode.episode > 0 else { return nil }
        let number = EpisodeNumber(season: episode.season, episode: episode.episode)
        guard let nextNumber = UpNextPlanner.episode(after: number, guide: show.guideEpisodes, now: environment.date())?.number,
              var next = show.episodes.first(where: { $0.season == nextNumber.season && $0.episode == nextNumber.episode }) else {
            environment.log("[UpNext] \(Self.name(number)) of \(show.id): no next episode to offer")
            return nil
        }
        next.show = show
        let chained = chain?.showID == show.id ? chain?.count ?? 0 : 0
        let release = playing ?? PlaybackStreamContext.of(streamer)?.torrent ?? PlaybackReleaseRegistry.torrent(for: episode.id)
        let session = UpNextSession(episode: episode, next: next, playing: release, chained: chained, host: host,
                                    environment: environment)
        current = session
        environment.log("[UpNext] begin \(Self.name(number)) → \(Self.name(nextNumber)) of \(show.id), autoplay "
                        + "\(session.countdown.autoAdvance ? "on" : "off"), chained \(chained)"
                        + (release.map { ", playing \($0.quality ?? "?")" } ?? ""))
        session.stopTimer = environment.every(1) { [weak session] in session?.clockTick() }
        session.planSamePackIfKnown()
        return session
    }

    private init(episode: Episode, next: Episode, playing: Torrent?, chained: Int, host: Host, environment: Environment) {
        self.episode = episode
        self.next = next
        self.playing = playing
        self.host = host
        self.environment = environment
        countdown = UpNextCountdown(autoAdvance: environment.autoAdvance(), chainedWithoutAction: chained,
                                    tuning: environment.tuning)
    }

    deinit {
        stopTimer?()
    }

    // MARK: What the player calls

    /// The player's 1 Hz clock: `position` / `duration` in seconds of the
    /// file (`duration` nil while not known — a remux still writing an EVENT
    /// playlist passes its `totalDurationSeconds` when > 0, else nil: the card
    /// then comes after the file, never on a guessed length); `isPlaying`:
    /// the user wants playback (false only for the user's own pause).
    func tick(position: Double, duration: Double?, isPlaying: Bool) {
        guard !isOver else { return }
        handle(countdown.tick(now: environment.now(), position: position, duration: duration, isPlaying: isPlaying))
    }

    /// The credits that end the file start at `start` (seconds; nil: none,
    /// or taken back): the card comes there (`UpNextCountdown.useCredits`).
    /// `SkipMarkerWatch` calls it at each tick; calling again is free.
    func useCredits(at start: Double?) {
        guard !isOver, countdown.creditsStart != start else { return }
        let previous = countdown.creditsStart
        countdown.useCredits(at: start)
        if start == nil, previous != nil, countdown.creditsStart == nil {
            environment.log("[UpNext] credits taken back: the card comes before the end of the file")
        }
        if countdown.creditsStart == start, let start = start {
            // The file's length not known yet: the card's times come with `armed`.
            if let card = countdown.cardAt, let end = countdown.countdownEnd {
                environment.log("[UpNext] credits at \(Int(start)) s: card at \(Int(card)) s, next episode at \(Int(end)) s")
            } else {
                environment.log("[UpNext] credits at \(Int(start)) s: the card comes there (length not known yet)")
            }
        }
    }

    /// The file ended. True: the session handles the end (after-play card,
    /// start, or the player's close through `Host.closePlayer`) — the player
    /// must not close or loop by itself; false: do as before.
    @discardableResult
    func itemEnded() -> Bool {
        guard !isOver, countdown.phase != .closed else { return false }
        environment.log("[UpNext] file ended (phase \(countdown.phase))")
        handle(countdown.itemEnded(now: environment.now()))
        return true
    }

    /// The user left the player: nothing starts, and the count of episodes
    /// chained with no action starts again (a later playback of the show is
    /// the user's own).
    func playerClosed() {
        guard !isOver else { return }
        countdown.closed()
        UpNextSession.resetChain(of: episode)
        end(reason: "player closed")
    }

    /// « Play Now » (and « Continue » on « Still watching? »). `source`:
    /// which press or path accepted, logged with how long the card had
    /// been on screen — "[UpNext] outcome accepted (Play Now, card up
    /// 12.4 s)": an accidental press as the card slid in reads « 0.3 s ».
    func accept(source: UpNextAcceptSource = .cardButton) {
        guard !isOver else { return }
        let sessionCardUp = cardShownAt.map { environment.now() - $0 }
        environment.log("[UpNext] outcome accepted (\(source.logText(sessionCardUp: sessionCardUp)))")
        handle(countdown.accept(now: environment.now()))
    }

    /// « Cancel » / « Back to the Video » (and « Stop » on « Still watching? »).
    func cancel() {
        guard !isOver else { return }
        environment.log("[UpNext] outcome cancelled")
        handle(countdown.cancel(now: environment.now()))
    }

    /// « Choose Version ».
    func chooseVersion() {
        guard !isOver else { return }
        environment.log("[UpNext] outcome choose version")
        handle(countdown.choose(now: environment.now()))
    }

    /// The chooser's pick: it starts.
    func chose(_ torrent: Torrent) {
        guard !isOver else { return }
        var chosen = plan ?? UpNextPlan(episode: next, torrent: nil, sources: [], rule: .none, reasons: [], subtitles: nil,
                                        needsChooser: false)
        chosen.torrent = torrent
        chosen.needsChooser = false
        chosen.isUsersChoice = true
        chosen.reasons = ["chosen: \(torrent.quality ?? "?")"]
        plan = chosen
        handle(countdown.chose(now: environment.now()))
    }

    /// The chooser was left without a pick.
    func choiceCancelled() {
        guard !isOver else { return }
        environment.log("[UpNext] chooser left without a pick")
        handle(countdown.choiceCancelled(now: environment.now()))
    }

    // MARK: The plan

    /// The release played is a season pack whose file list holds the next
    /// episode: the plan is that pack, at once (the sources are still asked
    /// at `prefetchAt`, for another source and the fallback). A pack only
    /// VLC plays is planned too (nothing else is known yet), but the
    /// sources decide when they come: native first (`sourcesArrived`).
    private func planSamePackIfKnown() {
        guard plan == nil, let playing = playing, let files = environment.packFiles(playing.url), files.isMultiFile else { return }
        let number = EpisodeNumber(season: next.season, episode: next.episode)
        let choice = UpNextPlanner.continuity(playing: playing, packFiles: files, next: number, candidates: [],
                                              capabilities: environment.capabilities())
        guard choice.rule == .samePack else { return }
        adopt(choice, sources: [], elapsed: nil)
    }

    private func prefetch() {
        prefetchedAt = environment.now()
        environment.log("[UpNext] prefetch \(Self.name(next)): sources, subtitles")
        environment.prefetchSubtitles(next)
        planSamePackIfKnown()
        environment.resolveSources(next) { [weak self] sources in
            MainActor.assumeIsolated { self?.sourcesArrived(sources) }
        }
    }

    private func sourcesArrived(_ sources: EpisodeSourceResolver.Sources) {
        guard !isOver else { return }
        let candidates = sources.merged(withBase: next.torrents, runtime: Torrent.mediaRuntime(of: next))
        let elapsed = prefetchedAt.map { environment.now() - $0 }
        if var known = plan, known.rule == .samePack, !packPlaysThroughVLC {
            // The pack stays; the list is the next stream's other releases.
            known.sources = candidates
            plan = known
            environment.log("[UpNext] sources of \(Self.name(next)) in: \(candidates.count) release(s), same pack kept")
            return
        }
        // (A pack only VLC plays: the planner looks at the releases now —
        // a native one goes first, else the pack again.)
        let number = EpisodeNumber(season: next.season, episode: next.episode)
        let choice: UpNextChoice
        if let playing = playing {
            choice = UpNextPlanner.continuity(playing: playing, packFiles: environment.packFiles(playing.url), next: number,
                                              candidates: candidates, excluded: host.excludedSourceKeys(),
                                              capabilities: environment.capabilities())
        } else {
            let pool = candidates.filter { !host.excludedSourceKeys().contains(MagnetLink.sourceKey(of: $0.url)) }
            choice = UpNextChoice(torrent: Torrent.balancedPick(from: pool), rule: pool.isEmpty ? .none : .balanced,
                                  reasons: ["release played unknown"])
        }
        adopt(choice, sources: candidates, elapsed: elapsed)
    }

    /// The release played is a pack that only VLC plays (DTS / TrueHD only,
    /// AVI, penalized): `ReleaseProfile.vlcOnlyReason`.
    private var packPlaysThroughVLC: Bool {
        guard let playing = playing else { return false }
        return ReleaseProfile(playing, isMultiFile: true, capabilities: environment.capabilities()).vlcOnlyReason != nil
    }

    private func adopt(_ choice: UpNextChoice, sources: [Torrent], elapsed: TimeInterval?) {
        let number = EpisodeNumber(season: next.season, episode: next.episode)
        let asks = environment.qualityAlwaysAsks()
        let needsChooser = choice.torrent == nil || (choice.rule == .balanced && asks)
        var reasons = choice.reasons
        if choice.rule == .balanced && asks { reasons.append("no clear continuity and « Always Ask »: the chooser") }
        plan = UpNextPlan(episode: next, torrent: choice.torrent, sources: sources, rule: choice.rule, reasons: reasons,
                          subtitles: nil, needsChooser: needsChooser)
        environment.log(UpNextChoice(torrent: choice.torrent, rule: choice.rule, reasons: reasons).logLine(next: number, elapsed: elapsed))
        if choice.torrent == nil {
            handle(countdown.planFailed(now: environment.now()))
        } else {
            handle(countdown.planReady(now: environment.now()))
        }
    }

    // MARK: Effects

    private func handle(_ effects: [UpNextCountdown.Effect]) {
        if countdown.phase != lastPhase {
            logPhase(from: lastPhase, to: countdown.phase)
            lastPhase = countdown.phase
        }
        for effect in effects {
            guard !isOver else { break }
            switch effect {
            case .prefetch:
                prefetch()
            case .start(let trigger):
                start(trigger)
            case .openChooser(.userAsked):
                let current = plan ?? UpNextPlan(episode: next, torrent: nil, sources: [], rule: .none, reasons: [],
                                                 subtitles: nil, needsChooser: true)
                environment.log("[UpNext] chooser on \(Self.name(next))" + (current.torrent.map { ", \($0.quality ?? "?") first" } ?? ""))
                host.chooseVersion(current)
            case .openChooser(.noPlan):
                fallBack("no plan in time")
            case .closePlayer:
                environment.log("[UpNext] the player closes (as before 5.3)")
                UpNextSession.resetChain(of: episode)
                end(reason: "closed at the end")
                host.closePlayer()
            }
        }
        refreshCard()
    }

    private func start(_ trigger: UpNextCountdown.Trigger) {
        guard var plan = plan, let torrent = plan.torrent, !plan.needsChooser else {
            fallBack(plan == nil ? "no plan" : "the chooser (\(plan?.rule.rawValue ?? "none"))")
            return
        }
        // Only a start of the plan's own release counts towards « Still
        // watching? » (D6): today's flow (the chooser) is the user's pick.
        UpNextSession.chain = (episode.show?.id ?? "", countdown.chainedAfterStart)
        plan.subtitles = environment.knownSubtitles(next)
        // The next stream knows the episode's other releases (another
        // source, a lighter one: `BandwidthDeficitMonitor`).
        if !plan.sources.isEmpty { PlaybackStreamContext.noteSources(plan.sources, forMediaID: next.id) }
        environment.log("[UpNext] start \(Self.name(next)) (\(trigger.rawValue)) rule=\(plan.rule.rawValue) "
                        + "torrent=\(torrent.quality ?? "?")" + (plan.subtitles.map { ", \($0.count) subtitle language(s) known" } ?? ""))
        end(reason: "started")
        if !host.startNext(plan) {
            environment.log("[UpNext] fallback \(Self.name(next)): the start was refused, today's flow")
            UpNextSession.resetChain(of: episode)
            host.fallBack(next)
        }
    }

    private func fallBack(_ reason: String) {
        environment.log("[UpNext] fallback \(Self.name(next)): \(reason) — playNext → chooseQuality")
        UpNextSession.resetChain(of: episode)
        end(reason: "fallback")
        host.fallBack(next)
    }

    /// Ends the session: no timer, no card, no more effects.
    private func end(reason: String) {
        guard !isOver else { return }
        isOver = true
        stopTimer?()
        stopTimer = nil
        if card != nil { card = nil }
        if UpNextSession.current === self { UpNextSession.current = nil }
        environment.log("[UpNext] end (\(reason))")
    }

    private func clockTick() {
        guard !isOver else { return }
        handle(countdown.clock(now: environment.now()))
    }

    private func refreshCard() {
        guard !isOver, let shown = countdown.card else {
            if card != nil { card = nil }
            cardShownAt = nil
            return
        }
        let line: String?
        if let plan = plan {
            line = plan.versionLine
        } else {
            line = countdown.plan == .failed ? nil : "UpNext.FindingVersion".localized
        }
        let headline: String
        switch shown.kind {
        case .countdown: headline = "ContinueWatching.NextEpisode".localized
        case .postPlay: headline = "UpNext.Ended".localized
        case .stillWatching: headline = "UpNext.StillWatching".localized
        }
        let message = shown.kind == .stillWatching
            ? String(format: "UpNext.StillWatching.Message".localized, countdown.chainedWithoutAction) : nil
        let state = UpNextCardState(kind: shown.kind, episodeID: next.id, headline: headline,
                                    title: UpNextText.episodeTitle(next), showTitle: next.show?.title,
                                    versionLine: line, imageURL: imageURL, secondsLeft: shown.secondsLeft, total: shown.total,
                                    message: message, imageAlternates: imageAlternates)
        guard state != card else { return }
        if card?.kind != state.kind {
            cardShownAt = environment.now()
            environment.log("[UpNext] card shown: \(state.kind.rawValue)"
                            + (state.secondsLeft.map { ", \($0) s" } ?? ", no countdown") + (line.map { " — \($0)" } ?? ""))
            #if DEBUG
            if !debugAnswerScheduled {
                debugAnswerScheduled = true
                UpNextDebugHooks.scheduleAnswer(for: self)
            }
            #endif
        }
        card = state
    }

    /// The episode's still (metahub), else its own image, else the show's backdrop.
    private var imageURL: URL? {
        if let show = next.show, let url = LibraryArtwork.episodeStillURL(showID: show.id, EpisodeNumber(season: next.season, episode: next.episode)) {
            return url
        }
        return (next.largeBackgroundImage ?? next.show?.largeBackgroundImage).flatMap(URL.init(string:))
    }

    /// The card's image when `imageURL` gives none: the episode's own, then
    /// the show's backdrop.
    private var imageAlternates: [URL] {
        let urls = [next.largeBackgroundImage, next.show?.largeBackgroundImage].compactMap { $0.flatMap(URL.init(string:)) }
        return urls.filter { $0 != imageURL }.reduce(into: [URL]()) { if !$0.contains($1) { $0.append($1) } }
    }

    private func logPhase(from old: UpNextCountdown.Phase, to new: UpNextCountdown.Phase) {
        // (A plan known before the length — the same pack — arms straight to « ready ».)
        if old == .idle, new == .armed || new == .preparing || new == .ready || new == .offered {
            environment.log("[UpNext] armed \(Self.name(episode)) → \(Self.name(next)): prefetch at "
                            + "\(Int(countdown.prefetchAt ?? -1)) s, card at \(Int(countdown.cardAt ?? -1)) s "
                            + "(duration \(Int(countdown.duration ?? -1)) s)")
        }
        if case .stillWatching = new {
            environment.log("[UpNext] still watching? after \(countdown.chainedWithoutAction) episodes chained with no action")
        }
    }

    /// The next playback of `episode`'s show starts a new count (D6).
    private static func resetChain(of episode: Episode) {
        if chain?.showID == episode.show?.id { chain = nil }
    }

    private static func name(_ number: EpisodeNumber) -> String {
        String(format: "S%02dE%02d", number.season, number.episode)
    }

    private static func name(_ episode: Episode) -> String {
        name(EpisodeNumber(season: episode.season, episode: episode.episode))
    }
}

// MARK: - « Choisir la source »

/// « Choose Source » (5.6.0): « Resume » replays the release a title was
/// played from without asking (`UpNextResume`, decision D2), and nothing else
/// led to another release once one was remembered. This is the way to one,
/// the same on the three platforms:
///   - the page offers it beside Play while a release is remembered for what
///     Play starts (`remembered(for:)`), and in Play's long-press menu;
///   - the chooser lists the title's releases, the remembered one marked
///     (and added when today's list no longer has it: `releases`), whatever
///     the automatic quality;
///   - the pick plays from the saved position, decided as « Resume » does it
///     (no « Resume at …? », a finished title starts over:
///     `ResumePolicy.startPosition`). The saved fraction is the same moment
///     of the film in any release of it (a 25 fps release runs 4 % shorter);
///   - its stream's saves remember it (`PlaybackReleaseRegistry` → the
///     entry's "rl"): the next « Resume » replays the new release.
/// A plain press on Play / Resume is unchanged.
enum SourceChoice {

    /// What « Resume » replays for `mediaID` without asking: the title's own
    /// release (`.sameRelease`), or the show's pack that holds the episode
    /// (`.samePack`). nil: Play asks or picks anyway.
    static func remembered(for mediaID: String, library: Library = .shared,
                           capabilities: PlaybackCapabilities.Snapshot = PlaybackCapabilities.current) -> UpNextResume.Choice? {
        guard let choice = UpNextResume.choice(mediaID: mediaID, library: library, capabilities: capabilities),
              choice.replaysRemembered else { return nil }
        return choice
    }

    /// Whether `torrent` is the remembered release: the same info-hash (the
    /// remembered magnet is a short copy of the listed one), or the same
    /// .torrent.
    static func isRemembered(_ torrent: Torrent, _ remembered: UpNextResume.Choice?) -> Bool {
        guard let remembered else { return false }
        return MagnetLink.sourceKey(of: torrent.url) == remembered.release.sourceKey
    }

    /// The releases the chooser lists: `listed`, plus the remembered one when
    /// none of them is it — unless it is `excluded` (it did not answer this
    /// session).
    static func releases(listed: [Torrent], remembered: UpNextResume.Choice?, excluded: Set<String> = []) -> [Torrent] {
        guard let remembered, !excluded.contains(remembered.release.sourceKey),
              !listed.contains(where: { isRemembered($0, remembered) }) else { return listed }
        return listed + [remembered.torrent]
    }

    /// Whether `torrent` is the remembered release `releases` added: no
    /// source lists it today, so its swarm is unknown — its row shows no
    /// count (« 0 sources » read as a dead release).
    static func seedsUnknown(_ torrent: Torrent, _ remembered: UpNextResume.Choice?) -> Bool {
        guard let remembered else { return false }
        return torrent.url == remembered.torrent.url && torrent.seeds == 0 && torrent.peers == 0
    }

    /// What a pick in the chooser plays.
    struct Plan: Equatable {
        let url: String
        /// 0…1, where it starts, decided (no « Resume at …? »); 0: the beginning.
        let start: Float
        /// The remembered release picked again: « Resume » itself — its
        /// shorter patience (D5), forgotten if it fails.
        let replaysRemembered: Bool
    }

    /// `picked` in the chooser; `savedProgress`: the title's (0…1).
    static func plan(picked: Torrent, remembered: UpNextResume.Choice?, savedProgress: Float) -> Plan {
        return Plan(url: picked.url, start: ResumePolicy.startPosition(forSavedProgress: savedProgress),
                    replaysRemembered: isRemembered(picked, remembered))
    }

    /// What a pick in « Choose Source » sets up before it plays
    /// (`AppDelegate.playChosen`): its start, decided — asked of the stream
    /// that opens `picked` (`PlaybackStreamContext.requestStart`; nothing
    /// asked from the beginning) —, and its log line.
    @discardableResult
    static func prepare(picked: Torrent, remembered: UpNextResume.Choice?, savedProgress: Float, mediaID: String) -> Plan {
        let plan = plan(picked: picked, remembered: remembered, savedProgress: savedProgress)
        print(logLine(mediaID: mediaID, picked: picked, plan: plan, remembered: remembered))
        if plan.start > 0 { PlaybackStreamContext.requestStart(plan.start, forURL: picked.url) }
        return plan
    }

    /// The chooser's line under its title: where the pick starts, when that
    /// is not the beginning.
    static func hint(savedProgress: Float) -> String? {
        return ResumePolicy.startPosition(forSavedProgress: savedProgress) > 0 ? "Sources.Choose.Hint".localized : nil
    }

    /// "[UpNext] source chosen tt… : 2160p HEVC DD+ (instead of 2160p DV HEVC DD) at 2 % (decided)".
    static func logLine(mediaID: String, picked: Torrent, plan: Plan, remembered: UpNextResume.Choice?) -> String {
        let instead = plan.replaysRemembered ? "the remembered one again"
            : "instead of " + (remembered.map { $0.release.quality ?? "?" } ?? "nothing remembered")
        return "[UpNext] source chosen \(mediaID): \(picked.quality ?? "?") (\(instead)) at \(Int(plan.start * 100)) % "
            + (plan.start > 0 ? "(decided)" : "(from the beginning)")
    }
}

#if DEBUG
/// `-PTDebugRememberedRelease "<movie id>=<fraction>"`, with
/// `-PTDebugLibraryInMemory YES` (nothing is stored): that movie as if it
/// had been played up to `fraction` from a made-up release, remembered as
/// « Resume » replays it — its page then offers « Choose Source »
/// (`SourceChoice`). `-PTDebugRememberedQuality "<label>"`: the release's
/// label. Its info-hash is no real torrent's: the chooser lists it beside
/// the title's own releases. Nothing happens without these arguments.
enum SourceChoiceDebug {
    static let infoHash = "5c0de5c0de5c0de5c0de5c0de5c0de5c0de5c0d"

    static func seedIfAsked(defaults: UserDefaults = .standard) {
        guard let spec = defaults.string(forKey: "PTDebugRememberedRelease") else { return }
        guard defaults.bool(forKey: "PTDebugLibraryInMemory") else {
            return print("[Debug] remembered release: ignored without -PTDebugLibraryInMemory YES")
        }
        let parts = spec.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, let fraction = Float(parts[1]), fraction > 0, fraction < 1 else {
            return print("[Debug] remembered release: \"\(spec)\" is not <movie id>=<fraction>")
        }
        let id = parts[0]
        let quality = defaults.string(forKey: "PTDebugRememberedQuality") ?? "2160p DV HDR HEVC DD — Torrentio"
        let torrent = Torrent(url: "magnet:?xt=urn:btih:\(infoHash)&dn=Debug.Remembered.Release.2160p.mkv",
                              quality: quality, seeds: 12, size: "4.0 GB")
        PlaybackReleaseRegistry.note(torrent, for: id)
        WatchedlistManager<Movie>.movie.setCurrentProgress(fraction, for: id, with: .paused,
                                                           details: PlaybackDetails(media: Movie(title: id, id: id)))
        PlaybackReleaseRegistry.forget(id)
        print("[Debug] remembered release for \(id): \(quality) at \(Int(fraction * 100)) %")
    }
}
#endif
