// LaunchIntro.swift — the opening titles at a cold launch, as Netflix or
// Disney+ have: the mascot rises out of the dark in a red and blue glow, a
// light runs over it, « POPCORN TIME » writes itself under it, then the
// whole picture dives towards the viewer and the app comes out of it. The
// picture is `LaunchIntroStage` (shared with the iPhone, the iPad and the
// Mac); this is the Apple TV's host.
//
// Shown in a window of its own, over the app's (which is built under it in
// the meantime: Home's lists are asked during the titles). Any button skips
// it, and that press stays here: Menu never leaves the app. Reduce Motion: a
// plain fade. When it plays: `LaunchIntroPolicy` (never over the Terms of
// Service, What's New or « Vos langues », never for a link; after « Qui
// regarde ? » and a profile's code, never over them). Settings >
// « Animation d'ouverture » turns it off.
import UIKit

final class LaunchIntro {

    /// The titles playing now; nil once the app is shown.
    private static var current: LaunchIntro?

    /// Plays the titles over `mainWindow`, which gets the focus back when
    /// they end. `screenBefore`: a still of the screen shown before them
    /// (« Qui regarde ? »), which fades into the black: the app being
    /// built under them never shows through.
    static func play(over mainWindow: UIWindow, screenBefore: UIView? = nil) {
        guard current == nil, let scene = mainWindow.windowScene else { return }
        let intro = LaunchIntro(scene: scene, mainWindow: mainWindow)
        current = intro
        #if DEBUG
        intro.controller.freezeTime = LaunchIntroPolicy.freezeTime(arguments: ProcessInfo.processInfo.arguments)
        #endif
        intro.controller.screenBefore = screenBefore
        intro.start()
    }

    private let window: UIWindow
    private weak var mainWindow: UIWindow?
    private let controller = LaunchIntroViewController()

    private init(scene: UIWindowScene, mainWindow: UIWindow) {
        self.mainWindow = mainWindow
        window = UIWindow(windowScene: scene)
        window.windowLevel = mainWindow.windowLevel + 1
        window.backgroundColor = .clear
        window.rootViewController = controller
    }

    private func start() {
        controller.willReveal = { [weak self] in self?.handFocusBack() }
        controller.didFinish = { [weak self] in self?.finish() }
        // Opaque at once: nothing of the app shows before the titles.
        window.makeKeyAndVisible()
    }

    /// The app takes the remote as soon as it shows through.
    private func handFocusBack() {
        window.isUserInteractionEnabled = false
        mainWindow?.makeKey()
    }

    private func finish() {
        handFocusBack()
        window.isHidden = true
        // The focus goes back to what the app wants focused.
        if let root = mainWindow?.rootViewController {
            root.setNeedsFocusUpdate()
            root.updateFocusIfNeeded()
        }
        window.rootViewController = nil
        LaunchIntro.current = nil
    }
}

/// Takes the remote's presses while the titles play (a view with the focus:
/// without one, the presses would go nowhere).
private final class PressCatcherView: UIView {
    override var canBecomeFocused: Bool { true }
}

final class LaunchIntroViewController: UIViewController {

    /// The dive begins: the app shows through.
    var willReveal: (() -> Void)?
    /// The titles are over.
    var didFinish: (() -> Void)?
    /// The screen shown before the titles (a still): it fades into them.
    var screenBefore: UIView?

    /// The picture (`LaunchIntroStage`, shared with the iPhone, the iPad
    /// and the Mac).
    private let canvas = LaunchIntroCanvasView()
    private let catcher = PressCatcherView()

    private var hasStarted = false
    #if DEBUG
    /// `-PTDebugLaunchIntroAt <seconds>`: the titles stop at that moment
    /// (screenshots, UI tests); a button then skips them as usual.
    var freezeTime: TimeInterval?
    #endif

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [catcher] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.isUserInteractionEnabled = false
        view.addSubview(canvas)

        catcher.frame = view.bounds
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.isAccessibilityElement = true
        catcher.accessibilityLabel = "Popcorn Time"
        catcher.accessibilityIdentifier = "LaunchIntro"
        view.addSubview(catcher)

        canvas.stage.willReveal = { [weak self] in self?.willReveal?() }
        canvas.stage.didFinish = { [weak self] in self?.didFinish?() }

        // On top of everything (a button that skips the titles takes it
        // away with them).
        if let screenBefore {
            screenBefore.frame = view.bounds
            screenBefore.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            screenBefore.isUserInteractionEnabled = false
            view.addSubview(screenBefore)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        view.layoutIfNeeded()
        if let screenBefore {
            UIView.animate(withDuration: LaunchIntroTimeline.fadeIn, delay: 0, options: .curveEaseOut) {
                screenBefore.alpha = 0
            } completion: { _ in
                screenBefore.removeFromSuperview()
            }
        }
        var still: TimeInterval?
        #if DEBUG
        still = freezeTime
        #endif
        canvas.stage.play(calm: UIAccessibility.isReduceMotionEnabled, frozenAt: still)
    }

    /// Any button: straight to the app (also from a still).
    private func skip() {
        let wasFrozen = canvas.stage.isFrozen
        if let screenBefore, screenBefore.superview != nil {
            UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) { screenBefore.alpha = 0 }
        }
        canvas.stage.skip()
        // A still taken while the app showed through: the window gave the
        // remote back; the button that ends it came here again.
        if wasFrozen, let window = view.window, !window.isKeyWindow {
            window.isUserInteractionEnabled = true
            window.makeKey()
        }
    }

    // MARK: - The remote

    // All the presses stay here: Menu would leave the app, and the app under
    // the titles must not get the press that skips them.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        skip()
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
}
