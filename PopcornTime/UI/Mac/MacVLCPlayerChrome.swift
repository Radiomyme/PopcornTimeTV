import Foundation
import AppKit
import SwiftUI
import MediaPlayer
import AVKit
import VLCKit
import PopcornKit

// The Mac VLC player's frame around the picture: full screen, controls that
// get out of the way, the system's Now Playing and media keys, and the
// display kept awake while the film plays. The player itself (VLC, tracks,
// progress) is `MacVLCController`.

// MARK: - Chrome state

/// What the VLC player shows around the picture: the controls (hidden 3 s
/// after the last mouse move while the film plays), full screen and the
/// stats. Published only when a value changes.
@MainActor
final class MacVLCChrome: ObservableObject {
    @Published private(set) var controlsVisible = true
    @Published private(set) var isFullScreen = false
    @Published var showsStats = false

    /// The film plays (the controls may hide).
    private var isPlaying = false
    /// The pointer is on the controls, a drag or a resume is under way: the
    /// controls stay.
    private var isPointerOnControls = false
    private var isInteracting = false
    private var idle = MacVLCControlsIdle(now: MacVLCChrome.clock)
    private var hideTimer: Timer?
    /// The player closed: no timer any more.
    private var isTornDown = false
    /// Whether VLC's picture may change window, from the controller's
    /// refreshes (`MacVLCVideoMobility`).
    private(set) var videoMobility: MacVLCVideoMobility = .pending

    /// The host view's full-screen toggle (`MacVLCHostView`).
    var toggleFullScreenAction: (() -> Void)?
    /// The host view leaves full screen at once (the player closes).
    var tearDownAction: (() -> Void)?
    /// The host view leaves full screen the way its button does, then
    /// calls back (at once when it is not in it).
    var exitFullScreenAction: ((@escaping () -> Void) -> Void)?
    /// Full screen came or went (the Playback menu's item).
    var fullScreenChanged: (() -> Void)?
    /// The host view: `videoMobility` changed (a full screen may be waiting
    /// for it).
    var videoMobilityChanged: (() -> Void)?
    /// The sheet's stats switch (« n »), shared with the native player.
    var toggleStatsAction: (() -> Void)?
    /// The pointer is over the picture, in the active app (the host view's):
    /// only then does it hide with the controls.
    var isPointerOverPlayer: (() -> Bool)?
    /// The native player was in full screen when it handed over: VLC comes
    /// up in full screen too (`MacVLCHostView`).
    var startsInFullScreen = false
    /// The full-screen window's title (Mission Control, the Window menu).
    var title = "Popcorn Time"

    static var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A mouse move, a click or a key press: the controls come back.
    func noteActivity() {
        idle.noteActivity(now: Self.clock)
        if !controlsVisible { controlsVisible = true }
        // A pending timer re-reads the last activity when it fires: no new
        // one at every mouse move.
        if hideTimer == nil { scheduleHide() }
    }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        // Paused: the controls come back and stay, with the time.
        noteActivity()
    }

    func setPointerOnControls(_ on: Bool) {
        guard on != isPointerOnControls else { return }
        isPointerOnControls = on
        noteActivity()
    }

    /// A drag of the slider, or a resume on its way.
    func setInteracting(_ interacting: Bool) {
        guard interacting != isInteracting else { return }
        isInteracting = interacting
        noteActivity()
    }

    func setFullScreen(_ fullScreen: Bool) {
        if fullScreen != isFullScreen {
            isFullScreen = fullScreen
            // The bar moved to another window under a resting pointer: its
            // « pointer left » may never come, and the bar would stay.
            isPointerOnControls = false
            fullScreenChanged?()
        }
        noteActivity()
    }

    func toggleFullScreen() {
        toggleFullScreenAction?()
    }

    /// `done` once VLC's full-screen window is gone (animated, as its
    /// button does) — at once when it is not in full screen.
    func exitFullScreen(then done: @escaping () -> Void) {
        guard let exitFullScreenAction else { return done() }
        exitFullScreenAction(done)
    }

    func setVideoMobility(_ mobility: MacVLCVideoMobility) {
        guard mobility != videoMobility else { return }
        videoMobility = mobility
        videoMobilityChanged?()
    }

    func toggleStats() {
        if let toggleStatsAction { toggleStatsAction() } else { showsStats.toggle() }
    }

    /// The player closes: full screen left, no timer.
    func tearDown() {
        // First: leaving full screen notes an activity (a new timer).
        tearDownAction?()
        tearDownAction = nil
        isTornDown = true
        hideTimer?.invalidate()
        hideTimer = nil
        toggleFullScreenAction = nil
        exitFullScreenAction = nil
        fullScreenChanged = nil
        videoMobilityChanged = nil
        isPointerOverPlayer = nil
    }

    /// One timer, at the moment the controls may hide. In the default run
    /// loop mode on purpose: it does not fire while a menu of the controls
    /// is open or the slider is dragged (event tracking).
    private func scheduleHide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard isPlaying, controlsVisible, !isTornDown else { return }
        let timer = Timer(timeInterval: max(0.1, idle.remaining(now: Self.clock)), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideIfIdle() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .default)
        hideTimer = timer
    }

    private func hideIfIdle() {
        hideTimer = nil
        switch idle.next(now: Self.clock, isPlaying: isPlaying, isPointerOnControls: isPointerOnControls,
                         isInteracting: isInteracting) {
        case .stay:
            // No polling: the pause's end, the pointer leaving the controls
            // or the drag's end is an activity, which schedules again.
            return
        case .wait:
            scheduleHide()
        case .hide:
            controlsVisible = false
            // The pointer goes with the controls, back at its next move.
            if isPointerOverPlayer?() == true { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }
}

/// What changes at every refresh of the VLC player: the slider, the time
/// labels and the stats. Its own object, so a tick redraws only the views
/// that show it (the transport bar while it is up), never the player.
@MainActor
final class MacVLCClock: ObservableObject {
    @Published private(set) var position: Double = 0
    @Published private(set) var timeLabel = "--:--"
    @Published private(set) var remainingLabel = "--:--"
    @Published private(set) var statsText = ""

    func update(position: Double? = nil, timeLabel: String? = nil, remainingLabel: String? = nil) {
        if let position, position != self.position { self.position = position }
        if let timeLabel, timeLabel != self.timeLabel { self.timeLabel = timeLabel }
        if let remainingLabel, remainingLabel != self.remainingLabel { self.remainingLabel = remainingLabel }
    }

    func setStats(_ text: String) {
        if text != statsText { statsText = text }
    }
}

// MARK: - Host view and full screen

/// The VLC player's AppKit side: the picture (VLC's drawable) and the
/// SwiftUI controls over it, in one container that goes into its own window
/// for full screen — controls included — and comes back after.
struct MacVLCPlayerHost<Overlay: View>: NSViewRepresentable {
    let controller: MacVLCController
    let overlay: Overlay

    func makeNSView(context: Context) -> MacVLCHostView {
        // Before the host view is in a window (it enters full screen then).
        controller.chrome.startsInFullScreen = MacVLCFullScreen.takeHandOff()
        let videoView = MacVLCVideoView()
        let host = MacVLCHostView(videoView: videoView, overlay: AnyView(overlay), chrome: controller.chrome)
        controller.attachVideoView(videoView)
        return host
    }

    func updateNSView(_ view: MacVLCHostView, context: Context) {}

    static func dismantleNSView(_ view: MacVLCHostView, coordinator: ()) {
        view.leaveFullScreenNow()
    }

    /// Never laid out at zero size (sheet appearing, the native player's swap).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacVLCHostView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1024, height: 576))
    }
}

/// The sheet's placeholder: holds the container while windowed, shows black
/// while the container is in the full-screen window.
final class MacVLCHostView: NSView, NSWindowDelegate {
    let container: NSView
    let videoView: MacVLCVideoView
    private weak var chrome: MacVLCChrome?
    private var fullScreenWindow: NSWindow?
    /// A full screen asked before it could go: the view not in a window
    /// yet, the native player's full screen still on its way out, or VLC's
    /// video not known yet (`MacVLCVideoMobility`).
    private var pendingFullScreen = false
    /// The pending full screen is the user's (a refusal beeps).
    private var pendingIsUsers = false
    /// Waiting for the full-screen window to go (`exitFullScreen`).
    private var exitWaiters: [() -> Void] = []
    /// The longest a close waits for the full screen's way out.
    private static let exitWait: TimeInterval = 2

    @MainActor
    init(videoView: MacVLCVideoView, overlay: AnyView, chrome: MacVLCChrome) {
        self.videoView = videoView
        self.chrome = chrome
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1024, height: 576))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        videoView.frame = container.bounds
        videoView.autoresizingMask = [.width, .height]
        container.addSubview(videoView)
        let overlayView = NSHostingView(rootView: overlay)
        // Its size is the picture's, never the other way round.
        overlayView.sizingOptions = []
        overlayView.appearance = NSAppearance(named: .darkAqua)
        overlayView.frame = container.bounds
        overlayView.autoresizingMask = [.width, .height]
        container.addSubview(overlayView)
        self.container = container
        super.init(frame: container.frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        container.frame = bounds
        container.autoresizingMask = [.width, .height]
        addSubview(container)
        chrome.toggleFullScreenAction = { [weak self] in self?.toggleFullScreen() }
        chrome.tearDownAction = { [weak self] in self?.leaveFullScreenNow() }
        chrome.exitFullScreenAction = { [weak self] done in
            if let self { self.exitFullScreen(then: done) } else { done() }
        }
        chrome.isPointerOverPlayer = { [weak self] in self?.isPointerOverContainer ?? false }
        chrome.videoMobilityChanged = { [weak self] in self?.enterPendingFullScreen(attempts: 20) }
    }

    private var isPointerOverContainer: Bool {
        guard NSApp.isActive, let window = container.window, window.isKeyWindow else { return false }
        let point = container.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return container.bounds.contains(point)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let chrome, chrome.startsInFullScreen else { return }
        chrome.startsInFullScreen = false
        requestFullScreen(byUser: false)
    }

    func toggleFullScreen() {
        if let fullScreenWindow {
            // VLC's OpenGL output must not change window (see `enterFullScreen`).
            guard !MacVLCOutput.isOpenGL(in: videoView) else {
                refuseFullScreen(byUser: true)
                return
            }
            fullScreenWindow.toggleFullScreen(nil)
        } else if pendingFullScreen {
            // A second press while it waits: never mind.
            pendingFullScreen = false
        } else {
            requestFullScreen(byUser: true)
        }
    }

    /// `done` once the full-screen window is gone, through its own way
    /// out (the next stream, the sheet closing) — at once when not in it.
    func exitFullScreen(then done: @escaping () -> Void) {
        pendingFullScreen = false
        // VLC's OpenGL output never changes window: it goes with the view.
        guard let fullScreenWindow, !MacVLCOutput.isOpenGL(in: videoView) else { return done() }
        exitWaiters.append(done)
        guard exitWaiters.count == 1 else { return }
        print("[MacVLC] leaving full screen first")
        fullScreenWindow.toggleFullScreen(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.exitWait) { [weak self] in
            self?.finishExit()
        }
    }

    private func finishExit() {
        let waiters = exitWaiters
        exitWaiters = []
        waiters.forEach { $0() }
    }

    private func requestFullScreen(byUser: Bool) {
        pendingFullScreen = true
        pendingIsUsers = byUser
        enterPendingFullScreen(attempts: 20)
    }

    /// The pending full screen, once nothing stands in its way.
    private func enterPendingFullScreen(attempts: Int) {
        guard pendingFullScreen, window != nil, let chrome else { return }
        switch chrome.videoMobility {
        case .pending:
            // VLC's video not known yet: `videoMobilityChanged` comes back.
            return
        case .fixed:
            pendingFullScreen = false
            refuseFullScreen(byUser: pendingIsUsers)
            return
        case .movable:
            break
        }
        // The native player's full-screen window leaves first (two Spaces
        // transitions at once would fight); at most 2 s.
        if attempts > 0, MacVLCFullScreen.nativeFullScreenWindow() != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.enterPendingFullScreen(attempts: attempts - 1)
            }
            return
        }
        pendingFullScreen = false
        enterFullScreen()
    }

    private func refuseFullScreen(byUser: Bool) {
        print("[MacVLC] full screen unavailable: VLC draws with its OpenGL output (360° video)")
        if byUser { NSSound.beep() }
    }

    /// The container into a window of its own, which goes full screen from
    /// where the picture is in the sheet.
    private func enterFullScreen() {
        guard fullScreenWindow == nil, let sheetWindow = window else { return }
        // VLC's OpenGL output (360° video only) must never change window:
        // it aborts the app (see `MacVLCController.library`). Checked here
        // again: the mobility is a refresh old.
        guard !MacVLCOutput.isOpenGL(in: videoView) else {
            refuseFullScreen(byUser: pendingIsUsers)
            return
        }
        let frame = sheetWindow.convertToScreen(convert(bounds, to: nil))
        let fullScreen = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false, screen: sheetWindow.screen)
        fullScreen.isReleasedWhenClosed = false
        fullScreen.collectionBehavior = [.fullScreenPrimary, .managed]
        fullScreen.titleVisibility = .hidden
        fullScreen.titlebarAppearsTransparent = true
        fullScreen.backgroundColor = .black
        fullScreen.title = chrome?.title ?? ""
        fullScreen.delegate = self
        fullScreen.contentView = container
        fullScreenWindow = fullScreen
        fullScreen.makeKeyAndOrderFront(nil)
        fullScreen.toggleFullScreen(nil)
        chrome?.setFullScreen(true)
    }

    /// The container back in the sheet; the full-screen window goes.
    private func restoreContainer() {
        defer { finishExit() }
        guard let fullScreen = fullScreenWindow else { return }
        fullScreenWindow = nil
        fullScreen.delegate = nil
        container.frame = bounds
        addSubview(container)
        fullScreen.orderOut(nil)
        fullScreen.close()
        MacPlaybackCommandCenter.shared.setKeyboard(false, session: self)
        chrome?.setFullScreen(false)
        window?.makeKey()
    }

    /// The player closes: no animation, no window left behind.
    func leaveFullScreenNow() {
        pendingFullScreen = false
        restoreContainer()
    }

    // NSWindowDelegate (the full-screen window)

    func windowDidExitFullScreen(_ notification: Notification) { restoreContainer() }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { restoreContainer() }

    func windowWillClose(_ notification: Notification) { restoreContainer() }

    /// The Playback menu's bare keys (Space, the arrows) while the
    /// full-screen window has the keyboard, as in the sheet.
    func windowDidBecomeKey(_ notification: Notification) {
        MacPlaybackCommandCenter.shared.setKeyboard(true, session: self)
    }

    func windowDidResignKey(_ notification: Notification) {
        MacPlaybackCommandCenter.shared.setKeyboard(false, session: self)
    }
}

/// VLC's drawable: says when SwiftUI has put it in a window
/// (`MacVLCController.startWhenDrawn`).
final class MacVLCVideoView: VLCVideoView {
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
}

/// The native player's full screen at the hand-off to VLC.
@MainActor
enum MacVLCFullScreen {
    /// Read by the next VLC player (`takeHandOff`).
    private static var handOffWasFullScreen = false

    /// The native player hands over to VLC (`MacPlayerController.fallBackToVLC`,
    /// before its player view goes): was it in full screen? `pending`: it
    /// was about to go back to it (the next episode of a series watched in
    /// full screen, played straight by VLC).
    static func noteHandOff(pending: Bool = false) {
        handOffWasFullScreen = pending || nativeFullScreenWindow() != nil
        if handOffWasFullScreen { print("[MacVLC] the native player was in full screen: VLC starts in full screen") }
    }

    /// Once: the VLC player that takes over.
    static func takeHandOff() -> Bool {
        defer { handOffWasFullScreen = false }
        return handOffWasFullScreen
    }

    /// AVKit's full-screen window: a window in full screen that shows an
    /// AVPlayerView or an AVPlayerLayer (never the app's main window, whose
    /// player is a sheet: another window).
    static func nativeFullScreenWindow() -> NSWindow? {
        NSApp.windows.first { window in
            window.isVisible && window.styleMask.contains(.fullScreen)
                && window.contentView.map(showsNativePlayer) == true
        }
    }

    private static func showsNativePlayer(_ view: NSView) -> Bool {
        if view is AVPlayerView || containsPlayerLayer(view.layer) { return true }
        return view.subviews.contains(where: showsNativePlayer)
    }

    private static func containsPlayerLayer(_ layer: CALayer?, depth: Int = 0) -> Bool {
        guard let layer, depth < 12 else { return false }
        if layer is AVPlayerLayer { return true }
        return layer.sublayers?.contains { containsPlayerLayer($0, depth: depth + 1) } ?? false
    }
}

/// Which of VLC's video outputs draws into the drawable. VLC puts its views
/// in a content view of its own inside the drawable: searched a few levels
/// deep.
enum MacVLCOutput {
    /// VLC's AVSampleBufferDisplayLayer output (its usual one).
    static func isSampleBuffer(in drawable: NSView) -> Bool {
        contains(drawable) { NSStringFromClass(type(of: $0)).contains("SampleBufferDisplay") }
    }

    /// VLC's OpenGL output (an NSOpenGLView of its own).
    static func isOpenGL(in drawable: NSView) -> Bool {
        guard let glView = NSClassFromString("NSOpenGLView") else { return false }
        return contains(drawable) { $0.isKind(of: glView) }
    }

    private static func contains(_ view: NSView, depth: Int = 0, where match: (NSView) -> Bool) -> Bool {
        guard depth < 4 else { return false }
        return view.subviews.contains { match($0) || contains($0, depth: depth + 1, where: match) }
    }

    static func name(in drawable: NSView) -> String {
        if isSampleBuffer(in: drawable) { return "AVSampleBufferDisplayLayer" }
        if isOpenGL(in: drawable) { return "OpenGL" }
        return "none yet"
    }
}

// MARK: - Now Playing and media keys

/// The system's Now Playing (Control Center, the menu bar's widget, the
/// lock screen) and its commands — the keyboard's Play/Pause key, AirPods,
/// the widget's buttons — for the VLC player, from its start to its stop.
/// Without it, the Play/Pause key starts Music.
@MainActor
final class MacVLCNowPlaying {
    struct Commands {
        var play: () -> Void
        var pause: () -> Void
        var togglePlay: () -> Void
        /// Seconds forward (negative: back).
        var skip: (Double) -> Void
        /// To this time, in seconds.
        var seek: (Double) -> Void
    }

    private let title: String
    private let artist: String?
    private var artwork: MPMediaItemArtwork?
    private var targets: [(command: MPRemoteCommand, target: Any)] = []
    private var published: MacVLCNowPlayingSnapshot?
    private var isActive = true

    init(media: Media?, commands: Commands) {
        if let episode = media as? Episode {
            title = episode.title
            artist = episode.show?.title
        } else {
            title = media?.title ?? ""
            artist = nil
        }
        register(commands)
        // A YTS image is out of reach on some networks: metahub's of the same title then.
        loadArtwork(media.flatMap { media in
            (ArtworkAlternates.reachable(media.mediumCoverImage.flatMap(URL.init(string:)), imdbID: media.id, kind: "poster/medium")
                ?? ArtworkAlternates.reachable(media.mediumBackgroundImage.flatMap(URL.init(string:)), imdbID: media.id, kind: "background/medium"))?
                .absoluteString
        })
    }

    private func register(_ commands: Commands) {
        let center = MPRemoteCommandCenter.shared()
        // Handlers run on the main thread; hopped anyway, never assumed.
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { event in
                DispatchQueue.main.async { MainActor.assumeIsolated { action(event) } }
                return .success
            }
            targets.append((command, target))
        }
        add(center.playCommand) { _ in commands.play() }
        add(center.pauseCommand) { _ in commands.pause() }
        add(center.togglePlayPauseCommand) { _ in commands.togglePlay() }
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: MacPlaybackCommands.skipSeconds)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: MacPlaybackCommands.skipSeconds)]
        add(center.skipForwardCommand) { event in
            commands.skip((event as? MPSkipIntervalCommandEvent)?.interval ?? MacPlaybackCommands.skipSeconds)
        }
        add(center.skipBackwardCommand) { event in
            commands.skip(-((event as? MPSkipIntervalCommandEvent)?.interval ?? MacPlaybackCommands.skipSeconds))
        }
        add(center.changePlaybackPositionCommand) { event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { commands.seek(event.positionTime) }
        }
    }

    private func loadArtwork(_ link: String?) {
        guard let link, let url = URL(string: link) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isActive else { return }
                    self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.published = nil // published again, with it
                }
            }
        }.resume()
    }

    /// The player's state, at its refreshes: published when it changed.
    /// `rate`: 0 while the picture does not move (paused, a resume or a
    /// buffering on its way), so the system's clock does not run ahead.
    func update(duration: Double?, elapsed: Double?, isPlaying: Bool, rate: Double) {
        guard isActive else { return }
        let snapshot = MacVLCNowPlayingSnapshot(title: title, duration: duration ?? 0, elapsed: elapsed ?? 0,
                                                rate: rate, publishedAt: MacVLCChrome.clock)
        let center = MPNowPlayingInfoCenter.default()
        let state: MPNowPlayingPlaybackState = isPlaying ? .playing : .paused
        if center.playbackState != state { center.playbackState = state }
        // Also when the info went (AVKit's own Now Playing, ending with the
        // native player it replaced, may clear it after VLC published).
        if let published, !published.needsUpdate(to: snapshot), center.nowPlayingInfo != nil { return }
        published = snapshot
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: snapshot.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if snapshot.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = snapshot.duration }
        if let artist { info[MPMediaItemPropertyArtist] = artist }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
    }

    /// The player stopped: its commands and its info leave the system.
    func deactivate() {
        guard isActive else { return }
        isActive = false
        for registration in targets { registration.command.removeTarget(registration.target) }
        targets.removeAll()
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }
}

// MARK: - Display sleep

/// Keeps the display awake while VLC plays (released on pause and at
/// close). VLC takes a display assertion of its own while its video output
/// runs; this one does not depend on that, and covers a resume still on its
/// way (no picture yet, the user waiting in front of the screen).
@MainActor
final class MacVLCDisplaySleep {
    private var activity: NSObjectProtocol?

    func set(active: Bool) {
        if active, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                             reason: "Playing a video")
        } else if !active, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
