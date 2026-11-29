// LaunchIntroOverlay.swift — the opening titles on the iPhone, the iPad and
// the Mac: the Apple TV's (`LaunchIntroStage`, the same picture and timing)
// over the content of the first window of a cold launch, edge to edge, not
// in a window of their own. A tap (iPhone, iPad), a click or any key (Mac)
// skips them, and that input never reaches the app under them. Reduce
// Motion: a plain fade.
//
// When they play: `LaunchIntroPolicy`, as on the Apple TV — never over
// What's New or « Vos langues » (these apps have no Terms of Service
// screen), never for a launch that opens a link or brings a scene back,
// never in a second window, never in a UI test or a debug-hook run unless
// asked (`-PTDebugLaunchIntro`, `-PTDebugLaunchIntroAt <s>`). Over « Qui
// regarde ? » and a profile's code, never: they wait for the pick, then
// the picker fades into their black and the content is built under them.
// Settings › « Animation d'ouverture » turns them off.
#if !os(tvOS)
import SwiftUI
import PopcornKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - What the system says about the launch

/// What launched the app, as the system tells it: the iPhone's / iPad's
/// scene connection (`IOSLaunchAppDelegate`), before the first window
/// draws; the Mac's launch event (`MacAppDelegate`), just after the first
/// window is made (it stays black until then). A link that comes later
/// still ends the titles (`LaunchIntroCoordinator.linkArrived`).
@MainActor
enum LaunchIntroLaunchFacts {
    /// The facts below are in.
    #if os(macOS)
    static var isKnown = false
    #else
    static var isKnown = true
    #endif
    /// Launched to open a link (popcorntime://, a web link handed over).
    static var opensLink = false
    /// The system brings a scene back (Handoff, Spotlight, a restored
    /// window state).
    static var restoresState = false
    /// The first scene has connected (iOS): a later one is another window.
    static var sawFirstScene = false
}

// MARK: - The titles' state, for every window

@MainActor
final class LaunchIntroCoordinator: ObservableObject {
    static let shared = LaunchIntroCoordinator()

    enum Phase: Equatable {
        /// Nothing decided: no window has come up yet.
        case undecided
        /// The Mac: the first window is up, the launch's event not handled
        /// yet (a link?): the titles' black, nothing moving yet.
        case pending
        /// « Qui regarde ? » is up: decided again at the pick.
        case waitingForProfile
        /// Playing in `owner`'s content (`fadingIn`: from the picker).
        case playing(fadingIn: Bool)
        /// The app shows through: the input is the app's again.
        case revealing
        /// Over, or never for this launch.
        case done
    }

    /// Not published while a view's body decides it (the first window's
    /// first body, before its first frame); `objectWillChange` is sent
    /// for every later change.
    private(set) var phase = Phase.undecided
    /// The window the titles play in: the first of the launch.
    private(set) var owner: UUID?
    /// `-PTDebugLaunchIntroAt <s>`: a still of that moment (DEBUG).
    private(set) var still: TimeInterval?
    /// The picture has started to leave: the Mac's toolbar is back.
    private(set) var isLeaving = false

    private func set(_ phase: Phase) {
        guard phase != self.phase else { return }
        objectWillChange.send()
        self.phase = phase
    }

    /// True when the titles show in `window` now. The first window to ask
    /// is the launch's: the rule is applied for it then, before it draws.
    func shows(in window: UUID) -> Bool {
        if phase == .undecided {
            owner = window
            switch LaunchIntroPolicy.step(windowFacts(isFirst: true, asksProfile: ProfileLaunchQuestion.shared.isAsking)) {
            case .play: phase = LaunchIntroLaunchFacts.isKnown ? .playing(fadingIn: false) : .pending
            case .waitForProfile: phase = LaunchIntroLaunchFacts.isKnown ? .waitingForProfile : .pending
            case .none: phase = .done
            }
            log("first window: \(phase)")
        }
        guard owner == window else { return false }
        switch phase {
        case .pending, .playing, .revealing: return true
        default: return false
        }
    }

    /// The Mac's launch event is handled (`MacAppDelegate`): the titles
    /// start, wait for « Qui regarde ? », or go (a link, a restored state).
    func launchFactsKnown() {
        LaunchIntroLaunchFacts.isKnown = true
        guard phase == .pending else { return }
        switch LaunchIntroPolicy.step(windowFacts(isFirst: true, asksProfile: ProfileLaunchQuestion.shared.isAsking)) {
        case .play: set(.playing(fadingIn: false))
        case .waitForProfile: set(.waitingForProfile)
        case .none: set(.done)
        }
        log("the launch's event: \(phase)")
    }

    /// The titles move (not the Mac's black before its launch event).
    var isStarted: Bool {
        switch phase {
        case .playing, .revealing: return true
        default: return false
        }
    }

    /// The input goes to the titles (not to the app under them).
    var takesInput: Bool {
        switch phase {
        case .pending, .playing: return true
        default: return false
        }
    }

    var fadesIn: Bool { phase == .playing(fadingIn: true) }

    /// « Qui regarde ? » answered (`ProfileGate`). nil: no titles, the
    /// picker goes as usual. A delay: the titles come in over the picker,
    /// which is to give way to the content after that long, without its own
    /// animation (under the titles' black).
    func titlesAfterPick(reduceMotion: Bool) -> TimeInterval? {
        guard phase == .waitingForProfile else { return nil }
        // A link held while it asked, the picked profile's « Vos langues »,
        // the notes: asked again now.
        var facts = windowFacts(isFirst: true, asksProfile: false)
        if ProfileLaunchQuestion.shared.heldLink != nil { facts.launch.opensLink = true }
        guard LaunchIntroPolicy.step(facts) == .play else {
            set(.done)
            log("after the pick: none")
            return nil
        }
        set(.playing(fadingIn: !reduceMotion))
        log("after the pick: play")
        return reduceMotion ? 0 : LaunchIntroTimeline.fadeIn
    }

    /// A link: the titles go at once (never for a link), and none come.
    func linkArrived() {
        switch phase {
        case .undecided, .pending, .waitingForProfile, .playing:
            log("a link: no titles")
            set(.done)
        case .revealing, .done:
            break
        }
    }

    /// The Mac's window toolbar (the sidebar's button, Refresh) would sit
    /// on the titles: hidden in `window` while they show, back before the
    /// black goes.
    func hidesToolbar(in window: UUID) -> Bool {
        guard owner == window, !isLeaving else { return false }
        switch phase {
        case .pending, .playing: return true
        default: return false
        }
    }

    func leaving() {
        guard !isLeaving else { return }
        objectWillChange.send()
        isLeaving = true
    }

    func revealed() {
        if case .playing = phase { set(.revealing) }
    }

    func finished() {
        if phase != .done { log("over") }
        set(.done)
    }

    /// The window closed (the Mac): its titles end with it.
    func windowClosed(_ window: UUID) {
        if owner == window { set(.done) }
    }

    // MARK: The facts

    private func windowFacts(isFirst: Bool, asksProfile: Bool) -> LaunchIntroPolicy.Window {
        var launch = LaunchIntroPolicy.Launch()
        launch.isEnabled = LaunchIntroPolicy.isEnabled()
        var hooksActive = false
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        #if os(iOS)
        hooksActive = IOSDebugHooks.isActive
        #else
        hooksActive = MacDebugHooks.isActive || BoundedStorageDebugHooks.isActive
        #endif
        launch.isHarness = LaunchIntroPolicy.isHarness(arguments: arguments, hooksActive: hooksActive)
        launch.isForced = LaunchIntroPolicy.isForced(arguments: arguments)
        still = LaunchIntroPolicy.freezeTime(arguments: arguments)
        #endif
        launch.opensLink = LaunchIntroLaunchFacts.opensLink
        launch.restoresState = LaunchIntroLaunchFacts.restoresState
        // What the root asks at launch (`RootTabView`, `MacRootView`): the
        // notes, then « Vos langues » for the profile in use. Asked only
        // when the titles could play: the answers say nothing else.
        if !asksProfile && (launch.isForced || (launch.isEnabled && !launch.isHarness))
            && !launch.opensLink && !launch.restoresState {
            launch.asksSomething = WhatsNewGate.wouldPresentAtLaunch(isFreshInstall: WhatsNewGate.looksLikeFreshInstall(),
                                                                     launchedFromURL: false)
                || LanguagesScreenGate.wouldPresent(launchedFromURL: false, harness: hooksActive)
        }
        return LaunchIntroPolicy.Window(launch: launch, isFirst: isFirst, asksProfile: asksProfile)
    }

    private func log(_ text: String) {
        print("[LaunchIntro] \(text)")
        fflush(stdout)
    }
}

// MARK: - Over a window's content

extension View {
    /// The opening titles over this window's content (the app's root, in
    /// every window of its main scene: only the first of a launch plays
    /// them).
    func launchIntro() -> some View {
        modifier(LaunchIntroOverlay())
    }
}

struct LaunchIntroOverlay: ViewModifier {
    @ObservedObject private var coordinator = LaunchIntroCoordinator.shared
    @State private var window = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if coordinator.shows(in: window) {
                    LaunchIntroCanvas(calm: reduceMotion, fadingIn: coordinator.fadesIn, still: coordinator.still,
                                      isStarted: coordinator.isStarted, takesInput: coordinator.takesInput,
                                      onLeave: { coordinator.leaving() },
                                      onReveal: { coordinator.revealed() },
                                      onFinish: { coordinator.finished() })
                        .ignoresSafeArea()
                        .transition(.identity)
                }
            }
            #if os(macOS)
            .toolbar(coordinator.hidesToolbar(in: window) ? .hidden : .automatic, for: .windowToolbar)
            #endif
            // A link that launched the app and came after its first frame:
            // straight to its page.
            .onOpenURL { _ in coordinator.linkArrived() }
            .onDisappear { coordinator.windowClosed(window) }
    }
}

// MARK: - iPhone and iPad

#if os(iOS)
private struct LaunchIntroCanvas: UIViewRepresentable {
    let calm: Bool
    let fadingIn: Bool
    let still: TimeInterval?
    let isStarted: Bool
    let takesInput: Bool
    let onLeave: () -> Void
    let onReveal: () -> Void
    let onFinish: () -> Void

    func makeUIView(context: Context) -> LaunchIntroTouchView {
        let view = LaunchIntroTouchView()
        view.mayStart = isStarted
        view.start = { [calm, fadingIn, still] stage in stage.play(calm: calm, fadingIn: fadingIn, frozenAt: still) }
        view.stage.willLeave = onLeave
        view.stage.willReveal = onReveal
        view.stage.didFinish = onFinish
        return view
    }

    func updateUIView(_ view: LaunchIntroTouchView, context: Context) {
        view.takesInput = takesInput
        view.mayStart = isStarted
    }

    static func dismantleUIView(_ view: LaunchIntroTouchView, coordinator: ()) {
        view.stage.stop()
    }
}

/// Takes every touch and key press while the titles play: the first one
/// skips them, none reaches the app. Lets them through once it shows.
final class LaunchIntroTouchView: LaunchIntroCanvasView {
    var start: ((LaunchIntroStage) -> Void)?
    var takesInput = true
    /// False while the titles wait in the black (they start once true).
    var mayStart = true {
        didSet { if mayStart { setNeedsLayout() } }
    }
    private var started = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = "Popcorn Time"
        accessibilityIdentifier = "LaunchIntro"
        accessibilityTraits = .allowsDirectInteraction
        accessibilityViewIsModal = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !started, mayStart, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        started = true
        start?(stage)
        // A keyboard's keys (an iPad's) come here too.
        becomeFirstResponder()
    }

    override var canBecomeFirstResponder: Bool { true }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        takesInput && super.point(inside: point, with: event)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { skip() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { skip() }

    override func accessibilityActivate() -> Bool {
        skip()
        return true
    }

    private func skip() {
        guard takesInput else { return }
        stage.skip()
    }
}

// MARK: - Mac

#else
private struct LaunchIntroCanvas: NSViewRepresentable {
    let calm: Bool
    let fadingIn: Bool
    let still: TimeInterval?
    let isStarted: Bool
    let takesInput: Bool
    let onLeave: () -> Void
    let onReveal: () -> Void
    let onFinish: () -> Void

    func makeNSView(context: Context) -> LaunchIntroInputView {
        let view = LaunchIntroInputView()
        view.mayStart = isStarted
        view.start = { [calm, fadingIn, still] stage in stage.play(calm: calm, fadingIn: fadingIn, frozenAt: still) }
        view.stage.willLeave = onLeave
        view.stage.willReveal = onReveal
        view.stage.didFinish = onFinish
        return view
    }

    func updateNSView(_ view: LaunchIntroInputView, context: Context) {
        view.takesInput = takesInput
        view.mayStart = isStarted
    }

    static func dismantleNSView(_ view: LaunchIntroInputView, coordinator: ()) {
        view.stage.stop()
        view.stopTakingKeys()
    }
}

/// Takes the clicks and the keys while the titles play: the first one skips
/// them, none reaches the app (the app's menus keep ⌘Q, ⌘H, ⌘M and ⌘W).
/// Lets them through once the app shows. The keys are the window's, whatever
/// has its keyboard (SwiftUI keeps that for its own views): read before
/// they are sent anywhere (a local event monitor).
final class LaunchIntroInputView: LaunchIntroCanvasNSView {
    var start: ((LaunchIntroStage) -> Void)?
    var takesInput = true {
        didSet { if !takesInput && oldValue { stopTakingKeys() } }
    }
    /// False while the titles wait in the black for the launch's event.
    var mayStart = true {
        didSet { if mayStart { needsLayout = true } }
    }
    private var started = false
    private var keyMonitor: Any?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Popcorn Time")
        setAccessibilityIdentifier("LaunchIntro")
    }

    override func layout() {
        super.layout()
        guard let window, bounds.width > 0, bounds.height > 0 else { return }
        if keyMonitor == nil, takesInput { startTakingKeys() }
        guard !started, mayStart else { return }
        started = true
        stage.setContentsScale(window.backingScaleFactor)
        start?(stage)
    }

    private func startTakingKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, self.takesInput, let window = self.window, event.window === window else { return event }
            // The app's and the window's own: quit, hide, minimise, close.
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if modifiers.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(),
               ["q", "h", "m", "w"].contains(key) {
                return event
            }
            if event.type == .keyDown { self.skip() }
            return nil
        }
    }

    func stopTakingKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        takesInput ? super.hitTest(point) : nil
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { skip() }
    override func rightMouseDown(with event: NSEvent) { skip() }
    override func otherMouseDown(with event: NSEvent) { skip() }
    override func scrollWheel(with event: NSEvent) {}

    #if DEBUG
    /// `-PTDebugLaunchIntroRender <directory>`: the titles at 0.6, 1.6 and
    /// 2.9 s, drawn off screen by Core Animation's own renderer at this
    /// view's size and safe area (a locked session's window server gives no
    /// image of a window), into `<directory>/titles-<s>.png`; 2.9 s over an
    /// in-process drawing of the window (the app showing through).
    private var rendered = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !rendered, window != nil, let directory = UserDefaults.standard.string(forKey: "PTDebugLaunchIntroRender") else { return }
        rendered = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.renderStills(into: URL(fileURLWithPath: directory))
        }
    }

    private func renderStills(into directory: URL) {
        guard let window else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scale = window.backingScaleFactor
        let insets = safeAreaInsets
        let safe = NSRect(x: insets.left, y: insets.top, width: bounds.width - insets.left - insets.right,
                          height: bounds.height - insets.top - insets.bottom)
        let under = windowDrawing(scale: scale)
        for moment in [0.6, 1.6, 2.9] {
            let still = LaunchIntroStage(mascotImage: NSImage(named: "Intro Mascot")?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                                         contentsScale: scale)
            still.layout(bounds: bounds, safeArea: safe)
            still.play(calm: false, frozenAt: moment)
            guard let picture = LaunchIntroOffscreen.render(still.layer, size: bounds.size, scale: scale) else {
                print("[LaunchIntro] render \(moment): no Metal renderer")
                continue
            }
            let width = picture.width, height = picture.height
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            let full = CGRect(x: 0, y: 0, width: width, height: height)
            if moment > LaunchIntroTimeline.reveal, let under { context.draw(under, in: full) }
            // The texture's rows run from the bottom up.
            context.saveGState()
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.draw(picture, in: full)
            context.restoreGState()
            guard let image = context.makeImage(),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            let url = directory.appendingPathComponent(String(format: "titles-%.1f.png", moment))
            try? data.write(to: url)
            print("[LaunchIntro] render \(moment) s (\(width)×\(height)) → \(url.path)")
            fflush(stdout)
        }
    }

    /// The window's content as drawn in process, without the titles.
    private func windowDrawing(scale: CGFloat) -> CGImage? {
        guard let content = superview, let layer = content.window?.contentView?.layer else { return nil }
        let size = bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        isHidden = true
        defer { isHidden = false }
        context.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped == false {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        layer.render(in: context)
        return context.makeImage()
    }
    #endif

    override func accessibilityPerformPress() -> Bool {
        skip()
        return true
    }

    private func skip() {
        guard takesInput else { return }
        stage.skip()
    }
}
#if DEBUG
import Metal

/// A layer tree drawn by Core Animation's renderer into a Metal texture: the
/// masks, gradients and text as on screen (`CALayer.render(in:)` leaves the
/// masks out). DEBUG stills only.
enum LaunchIntroOffscreen {
    static func render(_ layer: CALayer, size: CGSize, scale: CGFloat) -> CGImage? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard width > 0, height > 0, let device = MTLCreateSystemDefaultDevice() else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: descriptor), let queue = device.makeCommandQueue() else { return nil }
        // The picture in pixels, y downwards as it is laid out.
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        root.position = CGPoint(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        // y downwards, as the picture is laid out (and as the Mac's flipped
        // view shows it).
        root.isGeometryFlipped = true
        layer.position = root.position
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        root.addSublayer(layer)
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace as String: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                 kCARendererMetalCommandQueue as String: queue])
        renderer.layer = root
        renderer.bounds = root.bounds
        // The renderer draws what is committed.
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // The renderer's work is on `queue`: done once a later buffer is.
        guard let fence = queue.makeCommandBuffer(), let blit = fence.makeBlitCommandEncoder() else { return nil }
        blit.synchronize(resource: texture)
        blit.endEncoding()
        fence.commit()
        fence.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                                                    | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
#endif
#endif
#endif
