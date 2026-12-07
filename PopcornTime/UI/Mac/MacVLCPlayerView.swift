

import Foundation
import SwiftUI
import VLCKit
import PopcornKit
import PopcornTorrent

/// VLC fallback for payloads the remux/AVPlayer path can't handle (DTS audio,
/// exotic containers…). Same VLCKit the iOS/tvOS apps bundle — the macOS
/// slice ships in the same xcframework. Played like the native player: full
/// screen (button, F, double click; Escape leaves it), controls that hide
/// while the film plays, the system's Now Playing and media keys
/// (`MacVLCPlayerChrome.swift`). The controls offer the file's audio tracks
/// and its text tracks plus OpenSubtitles subtitles, with their delays; the
/// preferred languages (Settings → Langues) are selected automatically.
struct MacVLCPlayerView: View {
    let url: URL
    let subtitles: [Subtitle]
    let media: Media?
    /// Resume point (fraction 0…1) when taking over from a failed AVPlayer.
    let startPosition: Float
    /// The audio track and subtitles the native player played when it
    /// handed over (nil: VLC's own rules).
    let nativeTracks: NativeTrackChoice?
    /// The point the session protects (MacPlayerController, read when it
    /// opened); nil = what `media` has saved now.
    let resumePoint: Float?
    /// The furthest position the native player reached before handing over.
    let nativeHighWater: Float
    /// The stream's bounded storage (nil: none): VLC's playhead tells the
    /// torrent what it may delete behind it.
    let boundedStorage: BoundedStorageSession?
    /// The stream (nil: unknown): its file's Matroska tracks and what is on
    /// disk pick VLC's demuxer, in full and bounded storage alike
    /// (`BoundedStorageUX.vlcMediaOptions`).
    let streamer: PTTorrentStreamer?
    /// The stream's deficit watch (nil: none): VLC's position and state feed
    /// it once VLC plays (the sheet shows the offer).
    let deficitMonitor: BandwidthDeficitMonitor?
    /// Episode chaining: the episode's session (nil: a movie, or none) —
    /// VLC's position every refresh and the file's end.
    let upNext: UpNextSession?
    /// The sheet's stats switch (« n »), the native player's too.
    let showsStats: Binding<Bool>
    /// The sheet's controller learns VLC's full screen (it leaves it before
    /// the next stream, and carries it over to the next episode).
    let onChrome: ((MacVLCChrome) -> Void)?
    @StateObject private var controller = MacVLCController()

    init(url: URL, subtitles: [Subtitle] = [], media: Media? = nil, startPosition: Float = 0,
         nativeTracks: NativeTrackChoice? = nil, resumePoint: Float? = nil, nativeHighWater: Float = 0, boundedStorage: BoundedStorageSession? = nil,
         streamer: PTTorrentStreamer? = nil, deficitMonitor: BandwidthDeficitMonitor? = nil,
         upNext: UpNextSession? = nil, showsStats: Binding<Bool> = .constant(false),
         onChrome: ((MacVLCChrome) -> Void)? = nil) {
        self.onChrome = onChrome
        self.upNext = upNext
        self.streamer = streamer
        self.deficitMonitor = deficitMonitor
        self.url = url
        self.subtitles = subtitles
        self.media = media
        // « Vos langues »: the title's type decides its languages.
        if let media { PlaybackLanguagePreferences.beginTitle(media) }
        self.startPosition = startPosition
        self.nativeTracks = nativeTracks
        self.resumePoint = resumePoint
        self.nativeHighWater = nativeHighWater
        self.boundedStorage = boundedStorage
        self.showsStats = showsStats
    }

    var body: some View {
        // The picture and its controls live in AppKit (`MacVLCPlayerHost`):
        // they go into full screen together.
        MacVLCPlayerHost(controller: controller,
                         overlay: MacVLCOverlay(controller: controller, chrome: controller.chrome, clock: controller.clock,
                                                deficitMonitor: deficitMonitor, upNext: upNext))
        .onAppear {
            onChrome?(controller.chrome)
            controller.onFirstPlaying = { [streamer] in streamer?.noteStartFirstFrame(detail: "VLC") }
            controller.lifecycleStream = streamer
            // The demuxer a start at a position gets — this one, and 0:00
            // for « Start from the beginning » (`restartFromBeginning`).
            let options: (Float) -> [String] = { [url, boundedStorage, streamer] position in
                BoundedStorageUX.vlcMediaOptions(url: url, session: boundedStorage, startPosition: position,
                                                 streamer: streamer)
            }
            controller.mediaOptions = options
            controller.upNext = upNext
            controller.canRestartFromBeginning = { [boundedStorage, streamer] in
                // Always in full storage; in bounded storage only while
                // nothing was released (the head is still there to read).
                boundedStorage?.isBounded != true || streamer?.lowestAvailableOffset == 0
            }
            // Off at the start: the native player shows its stats for its
            // first 10 s (a glance at the Atmos verdict), and VLC may take
            // over before it hid them, or without it ever playing.
            if showsStats.wrappedValue { showsStats.wrappedValue = false }
            controller.chrome.showsStats = false
            controller.chrome.toggleStatsAction = { [showsStats] in showsStats.wrappedValue.toggle() }
            controller.nativeTracks = nativeTracks
            controller.play(url, subtitles: subtitles, media: media, startPosition: startPosition,
                            resumePoint: resumePoint, nativeHighWater: nativeHighWater,
                            extraOptions: options(startPosition))
            controller.attachBoundedStorage(boundedStorage)
            controller.attachDeficitMonitor(deficitMonitor)
        }
        .onChange(of: showsStats.wrappedValue) { _, shown in
            controller.chrome.showsStats = shown
            controller.refreshStats()
        }
        .onDisappear {
            // VLC stops before its picture leaves the full-screen window.
            controller.stop()
            controller.chrome.tearDown()
        }
    }
}

/// Over the picture: the resume state, the stats, the controls — and, in
/// full screen, what the sheet shows around the player (its own overlays stay
/// behind the full-screen window).
private struct MacVLCOverlay: View {
    @ObservedObject var controller: MacVLCController
    @ObservedObject var chrome: MacVLCChrome
    let clock: MacVLCClock
    let deficitMonitor: BandwidthDeficitMonitor?
    let upNext: UpNextSession?

    var body: some View {
        ZStack(alignment: .bottom) {
            // The picture: a double click toggles full screen, a click
            // brings the controls back.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { chrome.toggleFullScreen() }
                .onTapGesture { chrome.noteActivity() }

            // A resume on its way: the picture dimmed, a spinner and
            // « Resuming at … » until playback runs there; the offer 30 s in.
            if let resume = controller.resume {
                MacVLCResumeOverlay(state: resume,
                                    keepWaiting: { controller.keepWaitingForResume() },
                                    fromStart: { controller.restartFromBeginning() })
            }

            if chrome.showsStats {
                MacVLCStatsView(clock: clock)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            }

            if chrome.isFullScreen {
                MacVLCFullScreenExtras(chrome: chrome, deficitMonitor: deficitMonitor, upNext: upNext)
            }

            if chrome.controlsVisible {
                MacVLCTransportBar(controller: controller, chrome: chrome, clock: clock)
                    .transition(.opacity)
            }

            shortcuts
        }
        .onContinuousHover { phase in
            if case .active = phase { chrome.noteActivity() }
        }
        // Bounded storage: a rewind stopped at the earliest point still on disk.
        .boundedStorageToast(controller.boundedToast)
        .animation(.easeInOut(duration: 0.25), value: controller.resume == nil)
        .animation(.easeInOut(duration: 0.3), value: chrome.controlsVisible)
    }

    /// F toggles full screen; in full screen, Escape leaves it and N shows
    /// the stats (in the sheet, Escape closes the player and its own N
    /// switch is the sheet's).
    private var shortcuts: some View {
        ZStack {
            Button("") { chrome.toggleFullScreen() }
                .keyboardShortcut("f", modifiers: [])
            if chrome.isFullScreen {
                if let upNext {
                    MacVLCCardAwareEscapeKey(chrome: chrome, session: upNext)
                } else {
                    MacVLCEscapeKey(chrome: chrome)
                }
                Button("") { chrome.toggleStats() }
                    .keyboardShortcut("n", modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// Escape leaves full screen — unless the next episode's card is up: it is
/// the card's « Cancel » then, as in the sheet.
private struct MacVLCEscapeKey: View {
    let chrome: MacVLCChrome
    var isCardUp = false

    var body: some View {
        Button("") { chrome.toggleFullScreen() }
            .keyboardShortcut(isCardUp ? nil : KeyboardShortcut(.escape, modifiers: []))
    }
}

/// `MacVLCEscapeKey` for an episode: follows its card.
private struct MacVLCCardAwareEscapeKey: View {
    let chrome: MacVLCChrome
    @ObservedObject var session: UpNextSession

    var body: some View {
        MacVLCEscapeKey(chrome: chrome, isCardUp: session.card != nil)
    }
}

/// Play/Pause, the timeline, the audio and subtitle menus and full screen.
private struct MacVLCTransportBar: View {
    @ObservedObject var controller: MacVLCController
    @ObservedObject var chrome: MacVLCChrome
    let clock: MacVLCClock

    var body: some View {
        HStack(spacing: 14) {
            Button {
                controller.togglePlay()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 22)
                    .accessibilityLabel(controller.isPlaying ? Text("Pause") : Text("Play"))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])

            MacVLCTimeline(controller: controller, clock: clock)

            audioMenu
            subtitleMenu

            Button {
                chrome.toggleFullScreen()
            } label: {
                Image(systemName: chrome.isFullScreen ? "arrow.down.right.and.arrow.up.left"
                                                      : "arrow.up.left.and.arrow.down.right")
                    .font(.title3)
                    .accessibilityLabel(fullScreenTitle)
            }
            .buttonStyle(.plain)
            .help(fullScreenTitle)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .environment(\.colorScheme, .dark)
        .padding(16)
        .onHover { chrome.setPointerOnControls($0) }
        .onDisappear { chrome.setPointerOnControls(false) }
    }

    private var fullScreenTitle: Text {
        chrome.isFullScreen ? Text("Exit Full Screen") : Text("Enter Full Screen")
    }

    private var subtitleMenu: some View {
        Menu {
            Toggle("Off", isOn: subtitleBinding(.off))
            if !controller.embeddedSubtitleTracks.isEmpty {
                Section("Tracks in the File") {
                    ForEach(controller.embeddedSubtitleTracks) { track in
                        Toggle(track.name, isOn: subtitleBinding(.embedded(track.id)))
                    }
                }
            }
            if !controller.externalSubtitles.isEmpty {
                Section("OpenSubtitles") {
                    ForEach(controller.externalSubtitles, id: \.link) { subtitle in
                        Toggle("\(ExternalSubtitleLoader.menuTitle(for: subtitle)) (OpenSubtitles)",
                               isOn: subtitleBinding(.external(subtitle.link)))
                    }
                }
            } else if controller.isSearchingSubtitles {
                Text("Searching for subtitles…")
            }
            if controller.subtitleSelection != .off || controller.subtitleDelay != 0 {
                // As the other players' subtitle menus (`SubtitleMenuText`).
                Section(SubtitleMenuText.delay) {
                    Button(SubtitleMenuText.earlier) { controller.stepSubtitleDelay(by: -MacVLCDelay.subtitleStep) }
                    Button(SubtitleMenuText.later) { controller.stepSubtitleDelay(by: MacVLCDelay.subtitleStep) }
                    if controller.subtitleDelay != 0 {
                        Button(SubtitleMenuText.reset(controller.subtitleDelay)) { controller.resetSubtitleDelay() }
                    }
                }
            }
        } label: {
            Image(systemName: controller.subtitleSelection == .off ? "captions.bubble" : "captions.bubble.fill")
                .font(.title3)
                .accessibilityLabel(Text("Subtitles"))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("Subtitles"))
    }

    private var audioMenu: some View {
        Menu {
            if controller.audioTracks.count > 1 {
                Section("Audio") {
                    ForEach(controller.audioTracks) { track in
                        Toggle(track.name, isOn: Binding(
                            get: { controller.selectedAudioTrackId == track.id },
                            set: { isOn in if isOn { controller.selectAudioTrack(id: track.id) } }
                        ))
                    }
                }
            }
            Section("Audio Delay") {
                Button(String(format: "Sound Earlier (%@)".localized, SubtitleMenuFormatting.offsetLabel(-MacVLCDelay.audioStep))) {
                    controller.stepAudioDelay(by: -MacVLCDelay.audioStep)
                }
                Button(String(format: "Sound Later (%@)".localized, SubtitleMenuFormatting.offsetLabel(MacVLCDelay.audioStep))) {
                    controller.stepAudioDelay(by: MacVLCDelay.audioStep)
                }
                if controller.audioDelay != 0 {
                    Button(SubtitleMenuText.reset(controller.audioDelay)) { controller.resetAudioDelay() }
                }
            }
        } label: {
            Image(systemName: "speaker.wave.2")
                .font(.title3)
                .accessibilityLabel(Text("Audio"))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("Audio"))
    }

    /// Radio-style checkmark binding for a subtitle choice.
    private func subtitleBinding(_ choice: MacVLCController.SubtitleChoice) -> Binding<Bool> {
        Binding(
            get: { controller.subtitleSelection == choice },
            set: { isOn in if isOn { controller.selectSubtitle(choice) } }
        )
    }
}

/// The time, the slider and the time left: the only views a refresh of the
/// clock redraws.
private struct MacVLCTimeline: View {
    let controller: MacVLCController
    @ObservedObject var clock: MacVLCClock

    var body: some View {
        Text(clock.timeLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

        Slider(value: Binding(get: { clock.position },
                              set: { controller.scrub(to: $0) }),
               onEditingChanged: { controller.setScrubbing($0) })

        Text(clock.remainingLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

/// The stats (« n »), as the native player's.
private struct MacVLCStatsView: View {
    @ObservedObject var clock: MacVLCClock

    var body: some View {
        Text(clock.statsText.isEmpty ? "…" : clock.statsText)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .padding(8)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            .padding(16)
    }
}

/// In full screen: the next episode's card, « Skip Intro » and the
/// download's offer, which the sheet shows around the windowed player.
private struct MacVLCFullScreenExtras: View {
    let chrome: MacVLCChrome
    let deficitMonitor: BandwidthDeficitMonitor?
    let upNext: UpNextSession?

    var body: some View {
        ZStack {
            if let deficitMonitor {
                BandwidthDeficitBanner(monitor: deficitMonitor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            VStack(alignment: .trailing, spacing: 12) {
                if let upNext {
                    MacVLCUpNextCard(session: upNext, chrome: chrome)
                }
                if let watch = SkipMarkerWatch.current {
                    SkipMarkerButton(watch: watch)
                }
            }
            .padding(.trailing, 24)
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}

/// The next episode's card, as the sheet's (`MacPlayerSheet`).
private struct MacVLCUpNextCard: View {
    @ObservedObject var session: UpNextSession
    let chrome: MacVLCChrome

    var body: some View {
        if let card = session.card {
            UpNextCardView(card: card,
                           playNow: { session.accept() },
                           cancel: { session.cancel() },
                           // The chooser opens in the sheet: out of full screen first.
                           chooseVersion: {
                               chrome.toggleFullScreen()
                               session.chooseVersion()
                           })
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }
}

/// The Mac VLC player's « Resuming at … » state over the video
/// (`MacVLCController.resume`): the picture dimmed — VLC's first frame at
/// 0:00 stays under it —, a spinner and the label; after
/// `VLCResumeWatch.offerDelay` of waiting, the message and its two buttons.
private struct MacVLCResumeOverlay: View {
    let state: MacVLCController.ResumeState
    let keepWaiting: () -> Void
    let fromStart: () -> Void

    var body: some View {
        ZStack {
            // Dimmed, not black: should VLC play under a state that is
            // still up, the picture shows.
            Color.black.opacity(0.7)
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                HStack(spacing: 8) {
                    if state.pausesAtArrival { Image(systemName: "pause.fill") }
                    Text(state.label)
                }
                .font(.title3.weight(.semibold))
                if state.isOfferShown {
                    Text(VLCResumeText.slow)
                        .font(.callout)
                        .padding(.top, 8)
                    HStack(spacing: 12) {
                        Button(VLCResumeText.keepWaiting, action: keepWaiting)
                            .keyboardShortcut(.defaultAction)
                        if state.canRestart {
                            Button(VLCResumeText.fromStart, action: fromStart)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .transition(.opacity)
    }
}

@MainActor
final class MacVLCController: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    /// The profile that started the play: its position goes there, even
    /// once another is in use (`PlaybackRecorder.save`).
    let profileID = ProfileManager.shared.activeID

    struct TrackItem: Identifiable, Equatable {
        let id: String
        let name: String
    }

    enum SubtitleChoice: Hashable {
        case off
        case embedded(String)   // VLC text-track id
        case external(String)   // OpenSubtitles link
    }

    /// Published only when it changes: the clock (`clock`) carries what
    /// moves at every refresh, so a tick never redraws the whole player.
    @Published private(set) var isPlaying = false
    /// The slider, the time labels and the stats.
    let clock = MacVLCClock()
    /// The controls, full screen and the stats switch.
    let chrome = MacVLCChrome()
    /// Subtitle and audio delays (seconds; VLC's own sign: positive = later).
    @Published private(set) var subtitleDelay: Double = 0
    @Published private(set) var audioDelay: Double = 0
    @Published private(set) var audioTracks: [TrackItem] = []
    @Published private(set) var selectedAudioTrackId: String?
    @Published private(set) var embeddedSubtitleTracks: [TrackItem] = []
    @Published private(set) var externalSubtitles: [Subtitle] = []
    @Published private(set) var subtitleSelection: SubtitleChoice = .off
    @Published private(set) var isSearchingSubtitles = false
    /// VLC really plays, with its tracks registered (`isInputReady`), the
    /// first time: the `[Start]` trace's last phase.
    var onFirstPlaying: (() -> Void)?
    /// The torrent streamer VLC reads (`MacPlaybackLifecycle`: another
    /// window's stream stops VLC before the native player deletes it).
    weak var lifecycleStream: AnyObject?
    /// Bounded storage's message over the video (a limited rewind).
    @Published private(set) var boundedToast: BoundedStorageToastMessage?

    /// What the view shows while a resume is on its way.
    struct ResumeState: Equatable {
        /// « Resuming at 1:40:00… »
        var label: String
        /// Play/Pause was pressed during the wait.
        var pausesAtArrival = false
        /// 30 s into the wait: the message and its buttons.
        var isOfferShown = false
        /// The offer has « Start from the beginning ».
        var canRestart = true
    }
    /// A resume on its way (nil: none, or it arrived): from `play()` until
    /// VLC's clock runs at the start position (`resumeWait`).
    @Published private(set) var resume: ResumeState? {
        // The controls stay up while it is.
        didSet { chrome.setInteracting(resume != nil || isScrubbing) }
    }
    private var resumeWait: VLCResumeWait?
    /// The media options of a start at a position (the view's:
    /// `BoundedStorageUX.vlcMediaOptions`), for « Start from the beginning ».
    var mediaOptions: ((Float) -> [String])?
    /// The film can start over (the view's: the stream's storage).
    var canRestartFromBeginning: (() -> Bool)?
    private var url: URL?

    /// VLCKit's macOS default video output (`--vout=macosx`: an NSOpenGLView
    /// it adds to the drawable from the main queue, asynchronously) aborts
    /// the whole app on its first picture when that view is not in a window
    /// yet — the drawable not attached, or the main queue busy (a SwiftUI
    /// swap, the native player's teardown) at that moment: assertion
    /// GL_INVALID_FRAMEBUFFER_OPERATION, vout_helper.c:491, exit 134. Seen
    /// in 3 of 4 hand-offs from AVPlayer (bounded storage, part 2); the same
    /// path in full mode. Reproduced standalone with VLCKit 4.0.0a21: drawable
    /// added to the window 0.15–1.5 s late, or removed just after play():
    /// 100 % abort; main queue busy 60 ms every 61 ms: 6 of 12. VLC 4's
    /// AVSampleBufferDisplayLayer output (no GL context of its own) never
    /// aborted in the same 30 runs, renders subtitles, HDR 10-bit
    /// VideoToolbox frames and software-decoded I420 (converted by VLC):
    /// it goes first; the OpenGL output stays the fallback for what it
    /// refuses (360° projections). One libVLC instance for every Mac VLC
    /// player (the default options plus this one).
    /// Its log: libvlc's errors only — its default output (clock drift,
    /// late pictures, buffering, deferred starts…) printed ~1,500 lines in
    /// two minutes of a stream handed over to VLC.
    static let library: VLCLibrary = {
        let library = VLCLibrary(options: ["--vout=samplebufferdisplay,macosx"])
        let console = VLCConsoleLogger()
        console.level = .error
        library.loggers = [console]
        return library
    }()
    let player = VLCMediaPlayer(library: MacVLCController.library)
    private var timer: Timer?
    /// Hardware decoding, unless this file needs software (`MacVLCDecodeGuard`).
    private let decodeGuard = MacVLCDecodeGuard()
    private var decoding: MacVLCDecodeGuard.Decoding = .hardware
    /// The played file's name (the decode guard's key).
    private var fileName = ""
    /// This start's video was known: its decoding settled (`settleDecodingIfDue`).
    private var didSettleDecoding = false
    /// The delays were applied to this input (VLC's are the input's).
    private var didApplyDelays = false
    /// The system's Now Playing and media keys, from `play()` to `stop()`.
    private var nowPlaying: MacVLCNowPlaying?
    private let displaySleep = MacVLCDisplaySleep()
    /// Refreshes, counted: the stats every other one (1 s).
    private var refreshCount = 0
    /// Episode chaining (`MacVLCPlayerView.upNext`); nil for a movie.
    weak var upNext: UpNextSession?
    /// The input's end was told to `upNext` (once).
    private var toldUpNextTheEnd = false
    /// `stop()` ran (a pending start then does nothing).
    private var isStopped = false
    /// The video view VLC draws into (`MacVLCPlayerHost`); nil
    /// until SwiftUI made it.
    private weak var videoView: MacVLCVideoView?
    /// `play()` waits for the video view to be in a window (`startWhenDrawn`).
    private var pendingStart: (() -> Void)?
    /// The longest `play()` waits for its video view (then starts anyway).
    static let drawableWaitLimit: TimeInterval = 1.5
    private var startPosition: Float = 0
    private var didApplyStartPosition = false
    private var didAutoSelectAudio = false
    private var didAutoSelectSubtitle = false
    private var userChoseSubtitle = false
    /// The native player's tracks at its hand-over (nil: none): applied
    /// once the input is ready, in place of the automatic picks.
    var nativeTracks: NativeTrackChoice?
    private var didApplyNativeTracks = false
    /// Latched by `isInputReady` once VLC played with its tracks registered.
    private var didReachPlayingWithTracks = false
    /// What plays: its progress is saved when the player closes.
    private var media: Media?
    /// Watched progress of this session, under the iOS / tvOS VLC players'
    /// rules (`VLCWatchProgress`): the last position VLC reported while it
    /// played (it reports -1 once the input has ended), and the hand-off
    /// position until the resume seek has landed.
    private var watch = VLCWatchProgress(startPosition: 0, resumePoint: 0)
    /// « Start from the beginning » of the slow-resume offer was chosen and
    /// playback from 0:00 has not yet run long enough for the saved resume
    /// point to stop being protected (`VLCSlowResumeRestart`).
    private var restartAwaitsConfirmation = false
    /// The new input's clock since that restart (`VLCSlowResumeRestart.Confirmation`).
    private var restartConfirmation = VLCSlowResumeRestart.Confirmation()
    /// The session's furthest position before VLC: the native player's.
    private var nativeHighWater: Float = 0

    // External subtitles: downloaded right away, then — once the input is
    // ready (see `isInputReady`) — converted to UTF-8 SRT (frame-based files
    // timed with the video's frame rate, which VLC knows by then), attached
    // as a playback slave and selected by track-id diff (`enforce:` alone is
    // unreliable).
    private let subtitleDirectory = ExternalSubtitleLoader.makeWorkingDirectory()
    private var selectedExternalLink: String?
    /// Raw OpenSubtitles download per link (converted once the input is ready).
    private var downloadedSubtitleFiles: [String: (subtitle: Subtitle, url: URL)] = [:]
    /// Converted UTF-8 SRT per link.
    private var preparedSubtitleFiles: [String: URL] = [:]
    /// Link whose download is being converted (one at a time).
    private var convertingSubtitleLink: String?
    /// OpenSubtitles entry awaiting attachment (downloading, downloaded or converted).
    private var pendingSubtitleLink: String?
    private var textTrackIdsBeforeSlave: Set<String>?
    private var slaveLinkAwaitingTrack: String?
    private var slaveRequestDate: Date?
    /// Link already re-attached once after VLC failed to register its track.
    private var slaveRetryLink: String?
    /// The file's own text track the user (or auto-selection) picked.
    private var selectedEmbeddedTrackId: String?
    private var slaveTrackIds: [String: String] = [:]
    private var slaveTrackIdSet: Set<String> = []

    func play(_ url: URL, subtitles: [Subtitle] = [], media: Media? = nil, startPosition: Float = 0,
              resumePoint: Float? = nil, nativeHighWater: Float = 0, extraOptions: [String] = []) {
        let vlcMedia = VLCMedia(url: url)
        // VideoToolbox, as on the Apple TV — software only for a file whose
        // start the app did not survive, or a 360° one (`MacVLCDecodeGuard`).
        fileName = url.lastPathComponent
        decoding = decodeGuard.decoding(forStartOf: fileName)
        didSettleDecoding = false
        NotificationCenter.default.removeObserver(self, name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillTerminate(_:)),
                                               name: NSApplication.willTerminateNotification, object: nil)
        if decoding == .software { print("[MacVLC] '\(fileName)': software decoding (VLC's OpenGL output, see MacVLCDecodeGuard)") }
        // A stream, full and bounded storage alike: the Matroska demuxer
        // this start needs (`BoundedStorageUX.vlcMediaOptions`).
        addStartOptions(to: vlcMedia, streamOptions: extraOptions)
        player.media = vlcMedia
        didReachPlayingWithTracks = false   // a new input: its tracks aren't known yet
        player.delegate = self
        playheadWatch.noteOwnSeek()   // a start at a position settles like a seek
        startWhenDrawn(vlcMedia)
        setPlaying(true)
        self.startPosition = startPosition
        self.url = url
        beginResumeWaitIfNeeded() // a start at a position: its state, from play() on
        self.media = media
        if let title = media?.title, !title.isEmpty { chrome.title = title }
        // The protected point is the session's — what the title had saved
        // when the player opened (the native player saves nothing when it
        // hands over) —, not `startPosition`.
        watch = VLCWatchProgress(startPosition: startPosition,
                                 resumePoint: resumePoint ?? media.map(MacPlaybackProgress.resumePoint(for:)) ?? 0)
        self.nativeHighWater = nativeHighWater
        externalSubtitles = subtitles
        if subtitles.isEmpty, let media {
            if !media.subtitles.isEmpty {
                externalSubtitles = media.subtitles
            } else {
                isSearchingSubtitles = true
                ExternalSubtitleLoader.search(for: media) { [weak self] found in
                    guard let self else { return }
                    self.isSearchingSubtitles = false
                    if self.externalSubtitles.isEmpty { self.externalSubtitles = found }
                }
            }
        }
        // In the common modes: the time moves on while a menu is open or the
        // slider is dragged.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // VLC answers the Playback menu from now on (the native player left
        // it when it handed the stream over).
        MacPlaybackCommandCenter.shared.register(self, handlers: MacPlaybackCommandHandlers(
            togglePlay: { [weak self] in self?.togglePlay() },
            skip: { [weak self] seconds in self?.skip(by: seconds) },
            selectAudioTrack: { [weak self] id in self?.selectAudioTrack(id: id) },
            selectSubtitleTrack: { [weak self] id in self?.selectSubtitle(commandID: id) },
            toggleFullScreen: { [weak self] in self?.chrome.toggleFullScreen() }))
        // The menu's « Enter / Exit Full Screen » follows VLC's window at once.
        chrome.fullScreenChanged = { [weak self] in self?.publishCommandState() }
        publishCommandState()
        joinPlaybackLifecycle()
        // The system's Now Playing and its keys (Play/Pause, AirPods, the
        // widget) control VLC from now on.
        nowPlaying = MacVLCNowPlaying(media: media, commands: MacVLCNowPlaying.Commands(
            play: { [weak self] in if self?.isPlaying == false { self?.togglePlay() } },
            pause: { [weak self] in if self?.isPlaying == true { self?.togglePlay() } },
            togglePlay: { [weak self] in self?.togglePlay() },
            skip: { [weak self] seconds in self?.skip(by: seconds) },
            seek: { [weak self] seconds in self?.seek(toSeconds: seconds) }))
    }

    /// The options of every start: the stream's own (its demuxer), the
    /// Apple TV's caching, and the decoding (`MacVLCTuning`).
    private func addStartOptions(to vlcMedia: VLCMedia?, streamOptions: [String]) {
        for option in streamOptions { vlcMedia?.addOption(option) }
        let software = decoding == .software
        vlcMedia?.addOptions(MacVLCTuning.dictionaryOptions(softwareDecoding: software).mapValues { NSNumber(value: $0) })
        for option in MacVLCTuning.stringOptions(softwareDecoding: software) { vlcMedia?.addOption(option) }
    }

    /// Play state, published when it changes; the controls, the display's
    /// sleep and Now Playing follow it.
    private func setPlaying(_ playing: Bool) {
        if playing != isPlaying { isPlaying = playing }
        chrome.setPlaying(playing)
        displaySleep.set(active: playing && !isStopped)
    }

    // MARK: - Playback menu

    /// ±10 s from the menu: a seek like the slider's (limited the same way
    /// in bounded storage). Nothing while VLC does not know its length.
    func skip(by seconds: Double) {
        chrome.noteActivity()
        guard resumeWait == nil else { return } // nothing to jump from before the resume point plays
        guard let duration = durationSeconds, duration > 0, let now = playheadSeconds else { return }
        seek(to: min(max((now + seconds) / duration, 0), 0.999))
    }

    /// Now Playing's position bar: a seek like the slider's.
    private func seek(toSeconds seconds: Double) {
        chrome.noteActivity()
        guard resumeWait == nil, let duration = durationSeconds, duration > 0 else { return }
        seek(to: min(max(seconds / duration, 0), 0.999))
    }

    /// The menu's ids for the subtitle choices.
    private static func commandID(for choice: SubtitleChoice) -> String {
        switch choice {
        case .off: return "off"
        case .embedded(let id): return "e:" + id
        case .external(let link): return "x:" + link
        }
    }

    private func selectSubtitle(commandID id: String) {
        let choices: [SubtitleChoice] = [.off] + embeddedSubtitleTracks.map { .embedded($0.id) }
            + externalSubtitles.map { .external($0.link) }
        if let choice = choices.first(where: { Self.commandID(for: $0) == id }) { selectSubtitle(choice) }
    }

    /// What the Playback menu shows: the transport bar's own state and menus.
    private func publishCommandState() {
        guard !isStopped else { return }
        var state = MacPlaybackCommandState(isPlaying: isPlaying, isFullScreen: chrome.isFullScreen)
        if audioTracks.count > 1 {
            state.audioTracks = audioTracks.map {
                MacCommandTrack(id: $0.id, name: $0.name, isSelected: $0.id == selectedAudioTrackId)
            }
        }
        let embedded = embeddedSubtitleTracks.map { (SubtitleChoice.embedded($0.id), $0.name) }
        let external = externalSubtitles.map {
            (SubtitleChoice.external($0.link), "\(ExternalSubtitleLoader.menuTitle(for: $0)) (OpenSubtitles)")
        }
        state.subtitleTracks = ([(SubtitleChoice.off, "Off".localized)] + embedded + external).map { choice, name in
            MacCommandTrack(id: Self.commandID(for: choice), name: name, isSelected: choice == subtitleSelection)
        }
        MacPlaybackCommandCenter.shared.update(self, state)
    }

    /// Plays `vlcMedia` once VLC's video view is in a window: at once when
    /// it already is, else when SwiftUI puts it there (`videoViewDidAppear`),
    /// at most `drawableWaitLimit` later. VLC opens its video output on the
    /// first picture and needs a drawable in a window then (see `library`).
    private func startWhenDrawn(_ vlcMedia: VLCMedia?) {
        var started = false
        let start = { [weak self] in
            guard let self, !started, self.player.media === vlcMedia, !self.isStopped else { return }
            started = true
            self.pendingStart = nil
            self.player.play()
        }
        if let view = videoView, view.window != nil {
            start()
            return
        }
        pendingStart = start
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.drawableWaitLimit) {
            if !started { print("[MacVLC] video view not in a window after \(Self.drawableWaitLimit) s — starting anyway") }
            start()
        }
    }

    /// `MacVLCPlayerHost`: VLC's drawable, made by SwiftUI.
    func attachVideoView(_ view: MacVLCVideoView) {
        videoView = view
        player.drawable = view
        view.onWindow = { [weak self] in self?.videoViewDidAppear() }
        if view.window != nil { videoViewDidAppear() }
    }

    /// The video view is in a window: a start waiting for it goes now.
    private func videoViewDidAppear() {
        guard let start = pendingStart, videoView?.window != nil else { return }
        // The next turn of the main queue: SwiftUI finishes the swap first.
        DispatchQueue.main.async { start() }
    }

    private func refresh() {
        sampleResumeWait()
        if let wait = resumeWait {
            // The resume point, not VLC's clock (0:00 before its seek lands),
            // and the Play/Pause the user asked for at the arrival.
            clock.update(position: Double(startPosition))
            if let duration = durationSeconds {
                let target = Double(startPosition) * duration * 1000
                clock.update(timeLabel: VLCTime(number: NSNumber(value: target)).stringValue,
                             remainingLabel: VLCTime(number: NSNumber(value: target - duration * 1000)).stringValue)
            }
            setPlaying(!wait.pausesAtArrival)
        } else {
            // Not under the user's drag (VLC follows it, or a bounded-storage
            // drag waits for its end); VLC's position is 0…1. Each value is
            // published only when it changed: nothing while paused.
            clock.update(position: isScrubbing ? nil : player.position,
                         timeLabel: player.time.stringValue,
                         remainingLabel: player.remainingTime?.stringValue ?? "--:--")
            setPlaying(player.isPlaying)
        }
        refreshCount += 1
        if chrome.showsStats, refreshCount % 2 == 0 { refreshStats() }
        updateNowPlaying()
        settleDecodingIfDue()
        notePlayerPosition()
        // Every 30 s of playback, as the native player does: a crash or a
        // forced quit loses half a minute, not the session.
        if player.state == .playing, MacPlaybackProgress.isCheckpointDue() { saveProgress(status: .watching) }
        // Not while a resume is on its way: VLC's clock then shows 0:00 or
        // the target without playing there — bounded storage would take a
        // step between them for a rewind (a forced seek and its message,
        // for nothing).
        if resumeWait == nil { checkBoundedPlayhead() }
        tickUpNext()

        if isInputReady {
            applyDelaysIfNeeded()
            applyStartPositionIfNeeded()
            applyNativeTracksIfNeeded()
            autoSelectAudioIfNeeded()
            autoSelectSubtitleIfNeeded()
            applyPendingSubtitle()
            selectSlaveTextTrackIfNeeded()
        }
        refreshTrackLists()
        publishCommandState()
        noteSystemAwake()
    }

    /// True once VLC really plays the input with its tracks registered.
    /// VLCKit 4 reports `isPlaying` from `play()` on — through the whole
    /// `.opening` phase, which can last seconds on a torrent stream — while
    /// the demuxer hasn't registered a single track yet. Deciding then would
    /// pick OpenSubtitles over the file's own subtitle track, give up on the
    /// preferred language for good, or snapshot an empty track list before
    /// attaching a slave (every embedded track then looks like the slave's
    /// and vanishes from the menu). So: wait for the `.playing` state with an
    /// audio or video track listed (the file's own text tracks are registered
    /// by then), latch it, and from then on only require the input to run.
    private var isInputReady: Bool {
        let state = player.state
        if !didReachPlayingWithTracks {
            guard state == .playing, !player.audioTracks.isEmpty || !player.videoTracks.isEmpty else { return false }
            didReachPlayingWithTracks = true
            noteFirstPlayingIfDue()
        }
        return state == .playing || state == .paused
    }

    /// `onFirstPlaying` ran.
    private var didNoteFirstPlaying = false

    /// The `[Start]` trace's last phase: VLC really playing — where the user
    /// asked to: a resume counts once playback runs at its target, not when
    /// VLC decodes the file's first picture before its seek.
    private func noteFirstPlayingIfDue() {
        guard !didNoteFirstPlaying, didReachPlayingWithTracks, resumeWait == nil else { return }
        didNoteFirstPlaying = true
        onFirstPlaying?()
    }

    // MARK: - Resume: a visible state until playback runs at the target

    /// A start at a position (`play`): the state stays up until VLC's
    /// clock runs there (`VLCResumeWatch`), sampled at the refreshes — VLC's
    /// state says nothing (`.playing` from `play()` on, its clock at 0:00
    /// or at the target, frozen, while it waits for the data).
    private func beginResumeWaitIfNeeded() {
        guard resumeWait == nil, VLCWatchProgress.seeksAtStart(startPosition) else { return }
        let wait = VLCResumeWait(fraction: startPosition, durationSeconds: durationSeconds, now: VLCResumeWait.clock)
        resumeWait = wait
        resume = ResumeState(label: wait.label)
        clock.update(position: Double(startPosition))
    }

    /// Every refresh while a resume is on its way.
    private func sampleResumeWait() {
        guard !isStopped, var wait = resumeWait else { return }
        let phase = wait.sample(time: player.time.value.map { $0.doubleValue / 1000 }, isPlaying: player.isPlaying,
                                durationSeconds: durationSeconds, now: VLCResumeWait.clock)
        resumeWait = wait
        switch phase {
        case .waiting:
            publishResumeState(wait, offer: false)
        case .offer:
            let isNew = resume?.isOfferShown != true
            publishResumeState(wait, offer: true)
            #if DEBUG
            if isNew {
                VLCResumeDebugHooks.offerShown(keepWaiting: { [weak self] in self?.keepWaitingForResume() },
                                               fromStart: resume?.canRestart == true ? { [weak self] in self?.restartFromBeginning() } : nil)
            }
            #endif
        case .arrived:
            endResumeWait()
        }
    }

    private func publishResumeState(_ wait: VLCResumeWait, offer: Bool) {
        let state = ResumeState(label: wait.label, pausesAtArrival: wait.pausesAtArrival, isOfferShown: offer,
                                canRestart: canRestartFromBeginning?() ?? true)
        if resume != state { resume = state }
    }

    /// Playback runs: the state goes away, and a Play/Pause pressed during
    /// the wait takes effect.
    private func endResumeWait() {
        guard let wait = resumeWait else { return }
        resumeWait = nil
        resume = nil
        // Bounded storage's check starts from VLC's clock as it runs now,
        // not from what it showed during the wait.
        playheadWatch.noteOwnSeek()
        noteFirstPlayingIfDue()
        if wait.pausesAtArrival { player.pause() }
    }

    /// « Keep waiting »: the offer comes back 30 s later.
    func keepWaitingForResume() {
        guard var wait = resumeWait else { return }
        wait.keepWaiting(now: VLCResumeWait.clock)
        resumeWait = wait
        publishResumeState(wait, offer: false)
    }

    /// « Start from the beginning » of the slow-resume offer: the media is
    /// opened again at 0:00, with the demuxer that start gets
    /// (`mediaOptions`). Not a seek: VLC's demuxer may be reading the file
    /// through to the resume point (no index), and takes no other seek
    /// until it is there. The saved resume point stays protected until
    /// playback from 0:00 has really run (`VLCSlowResumeRestart`): the app
    /// offered this exit after its own resume failed.
    func restartFromBeginning() {
        guard !isStopped, let wait = resumeWait, let url, let vlcMedia = VLCMedia(url: url) else { return }
        wait.logEnded("answer: start from the beginning — the media is opened again at 0:00,", now: VLCResumeWait.clock)
        resumeWait = nil
        resume = nil
        // As `play`: the demuxer of a start at 0:00, the caching, the decoding.
        addStartOptions(to: vlcMedia, streamOptions: mediaOptions?(0) ?? [])
        didApplyStartPosition = true // no resume seek for the new input
        watch = VLCSlowResumeRestart.progress(restartingFrom: watch)
        restartAwaitsConfirmation = true
        restartConfirmation = VLCSlowResumeRestart.Confirmation()
        clock.update(position: 0)
        setPlaying(true)
        didApplyDelays = false // the new input gets them again

        // The new input: its tracks are not known yet. The OpenSubtitles
        // file the user picked is attached again once it plays; an
        // automatic choice is made again (this start's demuxer may show the
        // file's own text tracks, which the resume's did not).
        didReachPlayingWithTracks = false
        didAutoSelectAudio = false
        didAutoSelectSubtitle = userChoseSubtitle
        didApplyNativeTracks = false // the hand-over's tracks again, on the new input's
        textTrackIdsBeforeSlave = nil
        slaveLinkAwaitingTrack = nil
        slaveRequestDate = nil
        slaveRetryLink = nil
        slaveTrackIds = [:]
        slaveTrackIdSet = []
        selectedEmbeddedTrackId = nil
        if !userChoseSubtitle { selectedExternalLink = nil }
        pendingSubtitleLink = selectedExternalLink

        // The video view is in its window by now: no wait for the drawable.
        player.stop()
        player.media = vlcMedia
        playheadWatch.noteOwnSeek()
        player.play()
    }

    // MARK: - VLCMediaPlayerDelegate

    /// `.playing`: the tracks are known — decide now rather than on the next
    /// 0.5 s tick. Nonisolated + hop: safe whatever thread VLCKit calls from.
    nonisolated func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        guard newState == .playing else { return }
        Task { @MainActor [weak self] in
            guard let self, self.timer != nil else { return }
            self.refresh()
        }
    }

    /// A video track: its projection is read at once, before its first
    /// picture if the main queue allows (`settleDecodingIfDue`).
    nonisolated func mediaPlayerTrackAdded(_ trackId: String, with trackType: VLCMedia.TrackType) {
        guard trackType == .video else { return }
        Task { @MainActor [weak self] in
            guard let self, self.timer != nil else { return }
            self.settleDecodingIfDue()
        }
    }

    func togglePlay() {
        // A resume on its way: VLC is not paused while it gets there (the
        // press is kept for the arrival, `VLCResumeWait.pausesAtArrival`).
        chrome.noteActivity()
        if var wait = resumeWait {
            let pauses = wait.togglePauseAtArrival()
            setPlaying(!pauses)
            resumeWait = wait
            // A VLC paused during the wait (by anything) never arrives: it
            // plays again once the user wants it to.
            if !pauses, player.state == .paused { player.play() }
            MacPlaybackLifecycle.shared.setKeepsSystemAwake(!pauses, for: self)
            publishResumeState(wait, offer: resume?.isOfferShown == true)
            publishCommandState()
            updateNowPlaying()
            return
        }
        noteUserPlayback(playing: !isPlaying)
        // What the user sees, not VLC's state of the moment (`isPlaying` is
        // true during `.opening` too): the button and the media key agree.
        if isPlaying { player.pause() } else { player.play() }
        setPlaying(!isPlaying)
        publishCommandState()
        updateNowPlaying()
    }

    /// The user drags the slider (`setScrubbing`).
    private var isScrubbing = false
    /// Bounded storage: where a drag over what is no longer on disk stands;
    /// sent (and limited) once the drag ends.
    private var pendingScrub: Double?

    /// The slider's value while the user moves it: VLC follows the drag as
    /// before — except, bounded storage, over what is no longer on disk:
    /// nothing is sent there, and the drag is limited once, where it ends
    /// (`setScrubbing(false)`), instead of snapping back with the message
    /// at every step (verify-playback 5).
    func scrub(to newPosition: Double) {
        // A resume on its way: VLC is already seeking; the slider stays on
        // the resume point (the next refresh puts it back).
        guard resumeWait == nil else { return }
        guard isScrubbing, boundedStorage?.isBounded == true, let duration = durationSeconds, duration > 0,
              let now = playheadSeconds,
              BoundedStorageUX.limitedRewindTarget(newPosition * duration, from: now, session: boundedStorage) != nil else {
            seek(to: newPosition)
            return
        }
        clock.update(position: newPosition)
        pendingScrub = newPosition
    }

    /// The slider's drag starts (true) or ends (false).
    func setScrubbing(_ editing: Bool) {
        isScrubbing = editing
        chrome.setInteracting(editing || resume != nil)
        guard !editing, let pending = pendingScrub else { return }
        seek(to: pending)
    }

    /// The skip button: VLC to the end of the part (seconds of the file).
    private func skipMarkerSeek(to seconds: Double) {
        guard !isStopped, resumeWait == nil else { return }
        if player.isSeekable { watch.userMovedPlayhead() }
        let target = limitedSeekSeconds(seconds)
        playheadWatch.noteOwnSeek()
        player.time = VLCTime(number: NSNumber(value: Int32(clamping: Int64(target * 1000))))
    }

    func seek(to newPosition: Double) {
        pendingScrub = nil
        guard resumeWait == nil else { return } // as `scrub`
        // The position VLC reports from now on is the user's, even before
        // the hand-off point. (A non-seekable input ignores the slider.)
        if player.isSeekable { watch.userMovedPlayhead() }
        var position = newPosition
        // Bounded storage: a drag further back than what is still on disk
        // stops at the earliest point still available.
        if let duration = durationSeconds, duration > 0 {
            let limited = limitedSeekSeconds(position * duration)
            if limited != position * duration {
                position = min(1, max(0, limited / duration))
                clock.update(position: position)
            }
        }
        playheadWatch.noteOwnSeek()
        player.position = position
    }

    // MARK: Bounded storage: rewinds

    /// VLC's playhead in seconds; nil before its first time point.
    private var playheadSeconds: Double? {
        guard let milliseconds = player.time.value?.doubleValue, milliseconds > 0 else { return nil }
        return milliseconds / 1000
    }

    /// The input's length in seconds, nil while unknown.
    private var durationSeconds: Double? {
        if let length = player.media?.length.value?.doubleValue, length > 0 { return length / 1000 }
        if let remaining = player.remainingTime?.value?.doubleValue, let elapsed = player.time.value?.doubleValue {
            let total = abs(remaining) + elapsed
            return total > 0 ? total / 1000 : nil
        }
        return nil
    }

    /// VLC's time at the refreshes (`checkBoundedPlayhead`).
    private var playheadWatch = VLCPlayheadWatch()

    /// Bounded storage (`boundedStorage`; its `isBounded` is false in full
    /// mode): where a seek to `seconds` goes — the earliest point still
    /// available when it is further back than what is still on disk (the
    /// user's decision: no new download, no rewind into deleted data), with
    /// the message; `seconds` otherwise.
    private func limitedSeekSeconds(_ seconds: Double) -> Double {
        guard let now = playheadSeconds,
              let landing = BoundedStorageUX.limitedRewindTarget(seconds, from: now, session: boundedStorage) else { return seconds }
        BoundedStorageUX.logLimited(player: "VLC", target: seconds, playhead: now, landing: landing, session: boundedStorage)
        showBoundedToast()
        return landing
    }

    /// Bounded storage, every refresh: VLC's time went back past what is
    /// still on disk by a path not limited above — back to the earliest
    /// point still available, with the message.
    private func checkBoundedPlayhead() {
        // Not VLC settling after a start or seek (`VLCPlayheadWatch`).
        guard let now = playheadSeconds, let previous = playheadWatch.rewind(to: now),
              let landing = BoundedStorageUX.limitedRewindTarget(now, from: previous, session: boundedStorage) else { return }
        BoundedStorageUX.logLimited(player: "VLC (refresh)", target: now, playhead: previous, landing: landing,
                                    session: boundedStorage)
        playheadWatch.noteOwnSeek()
        player.time = VLCTime(number: NSNumber(value: landing * 1000))
        showBoundedToast()
    }

    private func showBoundedToast() {
        let toast = BoundedStorageToastMessage(text: BoundedStorageUX.rewindLimitedMessage(for: boundedStorage))
        boundedToast = toast
        DispatchQueue.main.asyncAfter(deadline: .now() + BoundedStorageToastMessage.visibleSeconds) { [weak self] in
            guard let self, self.boundedToast?.id == toast.id else { return }
            self.boundedToast = nil
        }
    }

    /// Episode chaining, every refresh: VLC's position and the input's
    /// length (nil while VLC does not know it: the card then comes after
    /// the file), paused only by the user; then the input's end — VLC
    /// stopped by itself near the end (not an error part-way, not while a
    /// resume is on its way).
    private func tickUpNext() {
        guard !isStopped, didReachPlayingWithTracks else { return }
        // A resume on its way: VLC's clock is not the picture's — no skip button.
        guard resumeWait == nil else { return SkipMarkerWatch.current?.hold() ?? () }
        // « Skip Intro »: the sheet's watch of this file (`MacPlayerController.skipWatch`), jumped by VLC now.
        if let skip = SkipMarkerWatch.current, player.state == .playing || player.state == .paused,
           let position = playheadSeconds {
            skip.attach { [weak self] target in self?.skipMarkerSeek(to: target) }
            skip.tick(position: position, duration: durationSeconds)
        }
        guard let upNext else { return }
        switch player.state {
        case .playing, .paused:
            guard let position = playheadSeconds else { return }
            upNext.tick(position: position, duration: durationSeconds, isPlaying: player.state == .playing)
        case .stopped:
            guard !toldUpNextTheEnd, (watch.current ?? 0) >= 0.9 else { return }
            toldUpNextTheEnd = true
            print("[UpNext] Mac VLC player: the input ended at \(Int((watch.current ?? 0) * 100)) %")
            upNext.itemEnded()
        default:
            break
        }
    }

    /// One position for the watched progress, while VLC plays or is paused
    /// (`VLCWatchProgress.note` ignores the -1 of an input that ended).
    private func notePlayerPosition() {
        guard player.state == .playing || player.state == .paused else { return }
        watch.note(position: player.position)
        if restartAwaitsConfirmation,
           restartConfirmation.note(clockSeconds: player.time.value.map { $0.doubleValue / 1000 }) {
            restartAwaitsConfirmation = false
            watch.restartFromBeginning()
            print("[Resume] VLC: playback from 0:00 got past 3:00 after « Start from the beginning » — the restart is the user's, the resume point is no longer protected")
        }
    }

    /// Saves where playback got (≥ 80 % marks the title watched): the last
    /// position VLC reported while playing — a title played to its end
    /// keeps its last one — or the hand-off position while the resume seek
    /// has not landed. A smaller fraction never replaces the saved one
    /// unless the session — the native player before VLC, or VLC — played
    /// past it (`VLCWatchProgress`, `ResumePolicy`). At close, and at the
    /// 30 s checkpoints.
    private func saveProgress(status: Trakt.WatchedStatus = .finished) {
        if let media, let current = watch.current,
           let value = ResumePolicy.progressToSave(current: current, resumePoint: watch.resumePoint,
                                                   highWater: max(watch.highWater, current, nativeHighWater),
                                                   // « Start from the beginning » of the slow-resume
                                                   // offer, once playback from 0:00 really ran
                                                   // (`VLCSlowResumeRestart`): the user's choice.
                                                   userRestarted: watch.userRestarted) {
            MacPlaybackProgress.store(value, for: media, duration: durationSeconds, status: status, profileID: profileID)
        }
    }

    func stop() {
        // Closing: the last position, saved.
        notePlayerPosition()
        saveProgress()
        // A resume still on its way: abandoned (the save above kept the
        // resume point: VLC never followed it, `VLCWatchProgress`).
        resumeWait?.logEnded("player closed", now: VLCResumeWait.clock)
        resumeWait = nil
        media = nil
        isStopped = true
        MacPlaybackLifecycle.shared.leave(self)
        MacPlaybackCommandCenter.shared.unregister(self)
        nowPlaying?.deactivate()
        nowPlaying = nil
        displaySleep.set(active: false)
        // Closed normally: whatever this start did, the app survived it.
        decodeGuard.startEnded()
        NotificationCenter.default.removeObserver(self, name: NSApplication.willTerminateNotification, object: nil)
        deficitMonitor?.detach(self)
        deficitMonitor = nil
        timer?.invalidate()
        timer = nil
        player.delegate = nil
        player.stop()
        boundedStorage?.detachHTTPPlayer(self)
        boundedStorage = nil
        try? FileManager.default.removeItem(at: subtitleDirectory)
    }

    /// The stream's bounded storage, if any (see `BoundedStorageSession`).
    private var boundedStorage: BoundedStorageSession?

    /// The stream's deficit watch (`BandwidthDeficitMonitor`), if any.
    private var deficitMonitor: BandwidthDeficitMonitor?

    /// VLC reports to the stream's deficit watch from now on (it replaces
    /// the native player there). A stall is inferred from a time that does
    /// not move while VLC plays (VLCKit 4 has no buffering state).
    func attachDeficitMonitor(_ monitor: BandwidthDeficitMonitor?) {
        deficitMonitor = monitor
        monitor?.attach(self) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isStopped else { return nil }
                return BandwidthDeficitMonitor.PlaybackState(playhead: self.playheadSeconds, duration: self.durationSeconds,
                                                             // Not during a resume's wait: a clock that does
                                                             // not move there is no stall of a film that played.
                                                             hasStarted: self.didReachPlayingWithTracks && self.resumeWait == nil,
                                                             wantsPlayback: self.player.state == .playing,
                                                             isStalled: nil)
            }
        }
    }

    /// Reports VLC's playhead to the stream's bounded storage (it reads
    /// through PopcornTorrent's server, which moves the window itself).
    func attachBoundedStorage(_ session: BoundedStorageSession?) {
        #if DEBUG
        // BoundedStorageDebugHooks' scripted seeks and pauses.
        NotificationCenter.default.addObserver(self, selector: #selector(debugScriptSeek(_:)), name: .ptDebugSeek, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(debugScriptPlayback(_:)), name: .ptDebugPlayback, object: nil)
        #endif
        guard let session else { return }
        boundedStorage = session
        session.attachHTTPPlayer(self, readAheadSeconds: 10) { [weak self] in
            // Nothing while a resume is on its way: VLC's clock then shows
            // 0:00 or the target without playing there.
            guard let self, self.resumeWait == nil,
                  let milliseconds = self.player.time.value?.doubleValue, milliseconds > 0 else { return nil }
            return BoundedPlayerSample(time: milliseconds / 1000, isPlaying: self.player.isPlaying)
        }
    }

    #if DEBUG
    /// `-PTDebugSeek` (BoundedStorageDebugHooks): VLC to that time.
    @objc private func debugScriptSeek(_ note: Notification) {
        guard let seconds = note.userInfo?["seconds"] as? Double else { return }
        print("[BoundedDebug] VLC seek → \(Int(seconds)) s")
        // Limited like a user's seek (bounded storage).
        let target = limitedSeekSeconds(seconds)
        playheadWatch.noteOwnSeek()
        player.time = VLCTime(number: NSNumber(value: Int32(clamping: Int64(target * 1000))))
    }

    /// `-PTDebugPause` (BoundedStorageDebugHooks).
    @objc private func debugScriptPlayback(_ note: Notification) {
        guard let playing = note.userInfo?["playing"] as? Bool else { return }
        // A resume on its way: as the Play/Pause button, kept for the arrival.
        if let wait = resumeWait {
            if wait.pausesAtArrival == playing { togglePlay() }
            return
        }
        if playing { player.play() } else { player.pause() }
        setPlaying(playing)
    }
    #endif

    // MARK: - Delays

    /// « Show Earlier / Later » of the subtitle menu (all of VLC's subtitles).
    func stepSubtitleDelay(by seconds: Double) {
        chrome.noteActivity() // a menu's pick: the controls stay a moment
        subtitleDelay = MacVLCDelay.stepped(subtitleDelay, by: seconds)
        player.currentVideoSubTitleDelay = MacVLCDelay.microseconds(subtitleDelay)
    }

    func resetSubtitleDelay() {
        chrome.noteActivity()
        subtitleDelay = 0
        player.currentVideoSubTitleDelay = 0
    }

    /// « Sound Earlier / Later » of the audio menu.
    func stepAudioDelay(by seconds: Double) {
        chrome.noteActivity()
        audioDelay = MacVLCDelay.stepped(audioDelay, by: seconds)
        player.currentAudioPlaybackDelay = MacVLCDelay.microseconds(audioDelay)
    }

    func resetAudioDelay() {
        chrome.noteActivity()
        audioDelay = 0
        player.currentAudioPlaybackDelay = 0
    }

    /// VLC's delays belong to its input: set again on a new one (« Start
    /// from the beginning »), once it runs.
    private func applyDelaysIfNeeded() {
        guard !didApplyDelays else { return }
        didApplyDelays = true
        guard subtitleDelay != 0 || audioDelay != 0 else { return }
        player.currentVideoSubTitleDelay = MacVLCDelay.microseconds(subtitleDelay)
        player.currentAudioPlaybackDelay = MacVLCDelay.microseconds(audioDelay)
    }

    // MARK: - Decoding, Now Playing, stats

    /// The selected video track's projection is flat (nil: no video track
    /// listed yet).
    private var videoIsRectangular: Bool? {
        let tracks = player.videoTracks
        guard let video = (tracks.first(where: { $0.isSelected }) ?? tracks.first)?.video else { return nil }
        return video.projection == .rectangular
    }

    /// Once VLC knows the video: a flat one lets the decode guard go (it
    /// can't reach the OpenGL output), a 360° one is decoded in software
    /// from its next start on (`MacVLCDecodeGuard`). The full screen
    /// follows it (`MacVLCVideoMobility`).
    private func settleDecodingIfDue() {
        guard !isStopped else { return }
        let verdict = MacVLCDecodeGuard.verdict(isRectangular: videoIsRectangular,
                                                hasNoVideo: didReachPlayingWithTracks && player.videoTracks.isEmpty)
        if let videoView {
            chrome.setVideoMobility(.of(hasOpenGLOutput: MacVLCOutput.isOpenGL(in: videoView), verdict: verdict))
        }
        guard !didSettleDecoding, verdict != .undecided else { return }
        didSettleDecoding = true
        switch (verdict, decoding) {
        case (.flat, .hardware):
            decodeGuard.startSucceeded()
        case (.flat, .software):
            // Sent to software by a start the app did not survive, but flat:
            // the app died of something else.
            decodeGuard.forgetSoftware(fileName)
            print("[MacVLC] '\(fileName)': a flat video — VideoToolbox again from its next start")
        case (.projected, .hardware):
            decodeGuard.rememberSoftware(fileName)
            print("[MacVLC] '\(fileName)': a 360° video — software decoding from its next start")
        case (.projected, .software), (.undecided, _):
            break
        }
    }

    /// The app quits (Cmd-Q, a logout): no crash, whatever this start did.
    @objc private func appWillTerminate(_ note: Notification) {
        decodeGuard.startEnded()
    }

    /// Now Playing follows what the controls show.
    private func updateNowPlaying() {
        guard let nowPlaying else { return }
        let waiting = resumeWait != nil
        let elapsed = waiting ? durationSeconds.map { Double(startPosition) * $0 } : playheadSeconds
        let moving = isPlaying && !waiting && player.state == .playing
        nowPlaying.update(duration: durationSeconds, elapsed: elapsed, isPlaying: isPlaying,
                          rate: moving ? Double(player.rate) : 0)
    }

    /// The stats (« n »), as the Apple TV's VLC player shows them.
    func refreshStats() {
        guard chrome.showsStats else { return }
        var lines: [String] = []
        let videoTrack = player.videoTracks.first(where: { $0.isSelected }) ?? player.videoTracks.first
        if let track = videoTrack, let video = track.video {
            let fps = video.frameRateDenominator > 0
                ? Double(video.frameRate) / Double(video.frameRateDenominator) : Double(video.frameRate)
            lines.append(String(format: "Video    %@  %u×%u  %.3f fps", Self.fourCC(track.codec), video.width, video.height, fps))
        }
        lines.append("Decoding " + (decoding == .software ? "software" : "VideoToolbox when the codec allows"))
        if let drawable = videoView {
            lines.append("Output   " + MacVLCOutput.name(in: drawable))
        }
        let audioTrack = player.audioTracks.first(where: { $0.isSelected }) ?? player.audioTracks.first
        if let track = audioTrack, let audio = track.audio {
            lines.append(String(format: "Audio    %@  %u ch  %u Hz", Self.fourCC(track.codec), audio.channelsNumber, audio.rate))
            lines.append("Track    \(track.trackName)")
        }
        lines.append("Subs     " + (player.textTracks.first(where: { $0.isSelected })?.trackName ?? "none"))
        if subtitleDelay != 0 || audioDelay != 0 {
            lines.append("Delays   subtitles \(SubtitleMenuFormatting.offsetLabel(subtitleDelay))"
                         + " · audio \(SubtitleMenuFormatting.offsetLabel(audioDelay))")
        }
        if let stats = player.media?.statistics {
            // input_bitrate is in bytes/ms — ×8000 gives bit/s, then to Mb/s.
            lines.append(String(format: "Input    %.1f Mb/s  ·  demux %.1f Mb/s",
                                Double(stats.inputBitrate) * 8000 / 1_000_000, Double(stats.demuxBitrate) * 8000 / 1_000_000))
            lines.append("Frames   \(stats.displayedPictures) shown · \(stats.latePictures) late · \(stats.lostPictures) lost")
        }
        clock.setStats(lines.joined(separator: "\n"))
    }

    /// libvlc packs fourccs low-byte-first (VLC_FOURCC('h','e','v','c')).
    private static func fourCC(_ code: UInt32) -> String {
        let bytes = [code & 0xff, (code >> 8) & 0xff, (code >> 16) & 0xff, (code >> 24) & 0xff].map { UInt8($0) }
        let printable = bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "?" }
        return String(printable).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Tracks

    /// The user's pick (menu, sheet): the automatic one sets the track
    /// itself. The profile's taste learns it.
    func selectAudioTrack(id: String) {
        chrome.noteActivity()
        didAutoSelectAudio = true // the user's choice wins from now on
        if let track = player.audioTracks.first(where: { $0.trackId == id }) {
            track.isSelectedExclusively = true
            PlaybackLanguagePreferences.noteChosenAudio(
                languageOrName: PlaybackLanguagePreferences.languageOrName(language: track.language, name: track.trackName))
        }
        refreshTrackLists()
    }

    /// The user's pick, as `selectAudioTrack(id:)`.
    func selectSubtitle(_ choice: SubtitleChoice) {
        chrome.noteActivity()
        userChoseSubtitle = true
        switch choice {
        case .off:
            selectedExternalLink = nil
            selectedEmbeddedTrackId = nil
            pendingSubtitleLink = nil
            player.deselectAllTextTracks()
            PlaybackLanguagePreferences.noteChosenSubtitle(languageOrName: nil, isOff: true)
        case .embedded(let id):
            selectedExternalLink = nil
            selectedEmbeddedTrackId = id
            pendingSubtitleLink = nil
            if let track = player.textTracks.first(where: { $0.trackId == id }) {
                track.isSelectedExclusively = true
                PlaybackLanguagePreferences.noteChosenSubtitle(
                    languageOrName: PlaybackLanguagePreferences.languageOrName(language: track.language, name: track.trackName),
                    isOff: false)
            }
        case .external(let link):
            if let subtitle = externalSubtitles.first(where: { $0.link == link }) {
                selectExternalSubtitle(subtitle)
                PlaybackLanguagePreferences.noteChosenSubtitle(languageOrName: subtitle.ISO639.isEmpty ? subtitle.language : subtitle.ISO639,
                                                               isOff: false)
            }
        }
        refreshTrackLists()
    }

    /// The file's own text tracks VLC can show (attached OpenSubtitles
    /// slaves excluded, and the tracks no decoder takes: libavformat's
    /// demuxer lists SRT / ASS / WebVTT tracks with no codec —
    /// `BoundedStorageUX.isUndecodableVLCTrack`).
    private func embeddedTextTracks() -> [VLCMediaPlayer.Track] {
        return player.textTracks.filter {
            !slaveTrackIdSet.contains($0.trackId) && !BoundedStorageUX.isUndecodableVLCTrack(codec: $0.codec)
        }
    }

    private func refreshTrackLists() {
        let audio = player.audioTracks.map { TrackItem(id: $0.trackId, name: $0.trackName) }
        if audio != audioTracks { audioTracks = audio }
        let selectedAudio = player.audioTracks.first(where: { $0.isSelected })?.trackId
        if selectedAudio != selectedAudioTrackId { selectedAudioTrackId = selectedAudio }

        let text = embeddedTextTracks().map { TrackItem(id: $0.trackId, name: $0.trackName) }
        if text != embeddedSubtitleTracks { embeddedSubtitleTracks = text }

        let selection: SubtitleChoice
        if let link = selectedExternalLink {
            selection = .external(link)   // even while downloading / attaching
        } else if let track = player.textTracks.first(where: { $0.isSelected }) {
            if let link = slaveTrackIds.first(where: { $0.value == track.trackId })?.key {
                selection = .external(link)
            } else {
                selection = .embedded(track.trackId)
            }
        } else {
            selection = .off
        }
        if selection != subtitleSelection { subtitleSelection = selection }
    }

    private func selectExternalSubtitle(_ subtitle: Subtitle) {
        selectedExternalLink = subtitle.link
        selectedEmbeddedTrackId = nil
        if let trackId = slaveTrackIds[subtitle.link],
           let track = player.textTracks.first(where: { $0.trackId == trackId }) {
            pendingSubtitleLink = nil
            track.isSelectedExclusively = true
            return
        }
        pendingSubtitleLink = subtitle.link
        if preparedSubtitleFiles[subtitle.link] != nil || downloadedSubtitleFiles[subtitle.link] != nil {
            applyPendingSubtitle()
            return
        }
        ExternalSubtitleLoader.download(subtitle, into: subtitleDirectory) { [weak self] url in
            guard let self, self.timer != nil else { return }
            guard let url else {
                print("[MacVLC] subtitles: download failed for '\(subtitle.language)'")
                if self.selectedExternalLink == subtitle.link { self.selectedExternalLink = nil }
                if self.pendingSubtitleLink == subtitle.link { self.pendingSubtitleLink = nil }
                self.refreshTrackLists()
                return
            }
            self.downloadedSubtitleFiles[subtitle.link] = (subtitle, url)
            self.applyPendingSubtitle()   // if still the wanted one
        }
    }

    /// The playing video's frame rate (selected video track), nil while VLC
    /// doesn't know it.
    private func currentVideoFrameRate() -> Double? {
        guard let video = (player.videoTracks.first(where: { $0.isSelected }) ?? player.videoTracks.first)?.video else { return nil }
        return ExternalSubtitleLoader.videoFrameRate(numerator: video.frameRate, denominator: video.frameRateDenominator)
    }

    /// Converts the downloaded file of `link` to UTF-8 SRT — frame-based
    /// files timed with the video's frame rate (the input is ready, so VLC
    /// knows it) — then attaches whatever is pending.
    private func convertDownloadedSubtitle(link: String) {
        guard convertingSubtitleLink == nil, let download = downloadedSubtitleFiles[link] else { return }
        convertingSubtitleLink = link
        let frameRate = currentVideoFrameRate()
        print("[MacVLC] subtitles: converting '\(download.subtitle.language)' for VLC (video \(frameRate.map { String(format: "%.3f fps", $0) } ?? "frame rate unknown"))")
        ExternalSubtitleLoader.convertForVLC(fileAt: download.url, subtitle: download.subtitle, frameRate: frameRate) { [weak self] file in
            guard let self, self.timer != nil else { return }
            self.convertingSubtitleLink = nil
            self.preparedSubtitleFiles[link] = file
            self.applyPendingSubtitle()
        }
    }

    /// Attach the pending subtitle — only once the input is ready: VLCKit
    /// drops a slave added before the input runs, and the track ids
    /// snapshotted here must already include every track of the file. A
    /// downloaded file is converted first (the video's frame rate is known now).
    private func applyPendingSubtitle() {
        guard let link = pendingSubtitleLink, textTrackIdsBeforeSlave == nil, isInputReady else { return }
        guard let file = preparedSubtitleFiles[link] else {
            convertDownloadedSubtitle(link: link)   // no-op while still downloading
            return
        }
        let priorIds = Set(player.textTracks.map { $0.trackId })
        let result = player.addPlaybackSlave(file, type: .subtitle, enforce: true)
        guard result == 0 else {
            print("[MacVLC] subtitles: addPlaybackSlave refused (\(result)), will retry")
            return
        }
        pendingSubtitleLink = nil
        textTrackIdsBeforeSlave = priorIds
        slaveLinkAwaitingTrack = link
        slaveRequestDate = Date()
    }

    /// Select the slave's text track once VLC registers it. Recognised by its
    /// track id (`ExternalSubtitleLoader.slaveTrackIds`), never "the last new
    /// track": the file's own text tracks — even one registering late — are
    /// never picked (or hidden from the menu) by mistake.
    private func selectSlaveTextTrackIfNeeded() {
        guard let priorIds = textTrackIdsBeforeSlave, let link = slaveLinkAwaitingTrack else { return }
        let tracks = player.textTracks
        let registered = ExternalSubtitleLoader.slaveTrackIds(tracks.map { $0.trackId }, addedAfter: priorIds)
        guard let slaveId = registered.last, let slaveTrack = tracks.first(where: { $0.trackId == slaveId }) else {
            // Not registered yet — keep waiting a few seconds, then re-attach
            // once; after that give up so later selections aren't blocked.
            guard let requested = slaveRequestDate, Date().timeIntervalSince(requested) > 8 else { return }
            textTrackIdsBeforeSlave = nil
            slaveLinkAwaitingTrack = nil
            slaveRequestDate = nil
            if slaveRetryLink != link, selectedExternalLink == link, preparedSubtitleFiles[link] != nil {
                slaveRetryLink = link
                pendingSubtitleLink = link
                applyPendingSubtitle()
            } else {
                print("[MacVLC] subtitles: VLC never registered the OpenSubtitles track — giving up")
                if selectedExternalLink == link { selectedExternalLink = nil }
            }
            return
        }
        slaveTrackIdSet.formUnion(registered)
        slaveTrackIds[link] = slaveTrack.trackId
        textTrackIdsBeforeSlave = nil
        slaveLinkAwaitingTrack = nil
        slaveRequestDate = nil
        if selectedExternalLink == link {
            slaveTrack.isSelectedExclusively = true
            print("[MacVLC] subtitles ON: '\(slaveTrack.trackName)' (\(slaveTrack.trackId))")
        } else {
            applyCurrentSubtitleChoice() // the user moved on while it loaded
        }
    }

    /// Re-applies the current choice — used when a slave the user no longer
    /// wants registers (VLC may select it on its own because of `enforce:`).
    private func applyCurrentSubtitleChoice() {
        if let link = selectedExternalLink {
            if let id = slaveTrackIds[link], let track = player.textTracks.first(where: { $0.trackId == id }) {
                track.isSelectedExclusively = true
            } // else: still downloading / pending — attached and selected later
        } else if let id = selectedEmbeddedTrackId, let track = player.textTracks.first(where: { $0.trackId == id }) {
            track.isSelectedExclusively = true
        } else {
            player.deselectAllTextTracks()
        }
    }

    // MARK: - Preferred languages

    /// A hand-over from the native player: VLC plays the audio track it
    /// played and shows its subtitles (or none) — once the input is ready,
    /// before the automatic picks, which then keep to what is left
    /// (`NativeTrackChoice`). Nothing over the user's own pick.
    private func applyNativeTracksIfNeeded() {
        guard let choice = nativeTracks, !didApplyNativeTracks, isInputReady, !player.audioTracks.isEmpty else { return }
        didApplyNativeTracks = true
        let audioTracks = player.audioTracks
        var audioIndex: Int?
        if !didAutoSelectAudio {
            audioIndex = choice.vlcAudioIndex(in: audioTracks.map(Self.trackInfo))
            if let index = audioIndex {
                didAutoSelectAudio = true
                if !audioTracks[index].isSelected { audioTracks[index].isSelectedExclusively = true }
            }
        }
        let embedded = embeddedTextTracks()
        var pick = NativeTrackChoice.VLCSubtitlePick.automatic
        if !userChoseSubtitle, !didAutoSelectSubtitle {
            pick = choice.vlcSubtitlePick(embedded: embedded.map(Self.trackInfo), externals: externalSubtitles)
            switch pick {
            case .automatic:
                break
            case .off:
                didAutoSelectSubtitle = true
                selectedEmbeddedTrackId = nil
                // A forced-only track VLC turned on stays, as the native
                // player keeps those with « off ».
                if let shown = player.textTracks.first(where: { $0.isSelected }),
                   !PlaybackLanguagePreferences.isForcedSubtitle(shown.trackName) {
                    player.deselectAllTextTracks()
                }
            case .embedded(let index):
                didAutoSelectSubtitle = true
                selectedEmbeddedTrackId = embedded[index].trackId
                if !embedded[index].isSelected { embedded[index].isSelectedExclusively = true }
            case .external(let subtitle):
                didAutoSelectSubtitle = true
                selectExternalSubtitle(subtitle)
            }
        }
        print(choice.logLine(audioIndex: audioIndex, subtitles: pick, embeddedNames: embedded.map(\.trackName)))
        refreshTrackLists()
        // What VLC really plays a moment later (its selection settles
        // asynchronously): the log line above is the intent, this the result.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            let audio = self.player.audioTracks.first(where: { $0.isSelected })?.trackName ?? "none"
            let text = self.player.textTracks.first(where: { $0.isSelected })?.trackName ?? "none"
            print("[Languages] VLC plays: audio \(audio), subtitles \(text)")
        }
    }

    private static func trackInfo(_ track: VLCMediaPlayer.Track) -> NativeTrackChoice.VLCTrack {
        NativeTrackChoice.VLCTrack(name: track.trackName, language: track.language, codec: track.codec)
    }

    private func autoSelectAudioIfNeeded() {
        guard !didAutoSelectAudio, isInputReady else { return }
        let tracks = player.audioTracks
        guard !tracks.isEmpty else { return }
        didAutoSelectAudio = true
        // The preferred language, else — the file lacks it — the title's
        // original version, else the file's own default.
        let pick = PlaybackLanguagePreferences.audioPick(tracks: tracks.map { [$0.language, $0.trackName] })
        PlaybackLanguagePreferences.noteAudioPick(pick)
        guard tracks.count > 1, let code = pick.code else { return }
        let matching = tracks.filter {
            PlaybackLanguagePreferences.matches($0.language, code: code)
                || PlaybackLanguagePreferences.matches($0.trackName, code: code)
        }
        guard !matching.isEmpty else { return }
        func isSecondary(_ track: VLCMediaPlayer.Track) -> Bool {
            return PlaybackLanguagePreferences.isCommentary(track.trackName)
                || PlaybackLanguagePreferences.isAudioDescription(track.trackName)
        }
        if let current = tracks.first(where: { $0.isSelected }),
           matching.contains(where: { $0.trackId == current.trackId }), !isSecondary(current) { return }
        let best = matching.first(where: { !isSecondary($0) }) ?? matching[0]
        print("[MacVLC] auto-selecting audio track '\(best.trackName)' for '\(code)'")
        best.isSelectedExclusively = true
    }

    /// Preferred subtitle language (Settings): the file's own matching text
    /// track first (never a forced-only one), else the OpenSubtitles entry.
    /// Runs only once the input is ready, so the file's tracks are known.
    private func autoSelectSubtitleIfNeeded() {
        guard !didAutoSelectSubtitle, !userChoseSubtitle, isInputReady else { return }
        let heard = player.audioTracks.first { $0.isSelected }
        guard let code = PlaybackLanguagePreferences.preferredSubtitleLanguageCode(
            whileHearing: PlaybackLanguagePreferences.languageOrName(language: heard?.language, name: heard?.trackName)) else {
            didAutoSelectSubtitle = true
            return
        }
        let embedded = embeddedTextTracks().filter {
            (PlaybackLanguagePreferences.matches($0.language, code: code)
                || PlaybackLanguagePreferences.matches($0.trackName, code: code))
                && !PlaybackLanguagePreferences.isForcedSubtitle($0.trackName)
        }
        if let track = embedded.first(where: { !PlaybackLanguagePreferences.isHearingImpaired($0.trackName) }) ?? embedded.first {
            didAutoSelectSubtitle = true
            selectedEmbeddedTrackId = track.trackId
            if !track.isSelected { track.isSelectedExclusively = true }
            print("[MacVLC] auto-selecting subtitle track '\(track.trackName)' for '\(code)'")
            return
        }
        if let subtitle = ExternalSubtitleLoader.preferredSubtitle(in: externalSubtitles, code: code) {
            didAutoSelectSubtitle = true
            print("[MacVLC] auto-selecting OpenSubtitles '\(subtitle.language)' for '\(code)'")
            selectExternalSubtitle(subtitle)
            return
        }
        // No match among the (known) tracks: wait while the OpenSubtitles
        // search runs; otherwise give up.
        if !isSearchingSubtitles { didAutoSelectSubtitle = true }
    }

    private func applyStartPositionIfNeeded() {
        guard !didApplyStartPosition, startPosition > 0, startPosition < 1, player.isSeekable else { return }
        didApplyStartPosition = true
        playheadWatch.noteOwnSeek()
        player.position = Double(startPosition)
        resumeWait?.seekIssued(now: VLCResumeWait.clock)
    }
}

// MARK: - The Mac's sleep and quit

extension MacVLCController {
    /// `MacPlaybackLifecycle`: VLC keeps the Mac awake while it plays (no
    /// App Nap, no idle sleep), pauses and saves when the Mac goes to sleep,
    /// saves and stops when the app quits.
    fileprivate func joinPlaybackLifecycle() {
        MacPlaybackLifecycle.shared.join(self, stream: lifecycleStream, keepsSystemAwake: true,
                                         willSleep: { [weak self] in self?.pauseForSleep() },
                                         willTerminate: { [weak self] in
                                             self?.stop()
                                             return []
                                         })
    }

    /// Every refresh, from VLC's state: playing holds the Mac awake; paused,
    /// failed or ended lets it sleep while the sheet waits (an input that
    /// died would hold it awake for hours otherwise). The user's pause
    /// already let it go (`noteUserPlayback`); this follows VLC once its
    /// pause landed. During a resume wait VLC plays on to reach the
    /// position: the user's pause for the arrival lets the Mac sleep.
    fileprivate func noteSystemAwake() {
        guard !isStopped else { return }
        switch player.state {
        case .playing:
            MacPlaybackLifecycle.shared.setKeepsSystemAwake(!(resumeWait?.pausesAtArrival ?? false), for: self)
        case .paused, .error: MacPlaybackLifecycle.shared.setKeepsSystemAwake(false, for: self)
        // Not stopped before its start (VLC starts once its view is drawn).
        case .stopped where didReachPlayingWithTracks: MacPlaybackLifecycle.shared.setKeepsSystemAwake(false, for: self)
        default: break
        }
    }

    /// The user's Play / Pause (`togglePlay`): a pause saves the position —
    /// a quit, a crash or a restart while paused keeps it — and lets the Mac
    /// sleep again.
    fileprivate func noteUserPlayback(playing: Bool) {
        guard !isStopped else { return }
        MacPlaybackLifecycle.shared.setKeepsSystemAwake(playing, for: self)
        guard !playing else { return }
        notePlayerPosition()
        saveProgress(status: .paused)
    }

    /// The Mac goes to sleep: VLC pauses (Play on wake) and saves.
    private func pauseForSleep() {
        guard !isStopped else { return }
        // A resume on its way: VLC is never paused mid-wait (it could not
        // arrive, and Play only flips the arrival's intent). The pause is
        // kept for the arrival instead, as a press of Play / Pause does.
        if var wait = resumeWait {
            if !wait.pausesAtArrival {
                _ = wait.togglePauseAtArrival()
                resumeWait = wait
                setPlaying(false)
                publishResumeState(wait, offer: resume?.isOfferShown == true)
                publishCommandState()
                updateNowPlaying()
            }
            noteUserPlayback(playing: false)
            return
        }
        if player.isPlaying {
            noteUserPlayback(playing: false)
            player.pause()
            setPlaying(false)
            publishCommandState()
            updateNowPlaying()
        } else {
            notePlayerPosition()
            saveProgress(status: .paused)
        }
    }
}
