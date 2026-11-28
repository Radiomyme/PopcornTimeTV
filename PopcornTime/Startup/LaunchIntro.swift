// LaunchIntro.swift — the opening titles at a cold launch, as Netflix or
// Disney+ have: the mascot rises out of the dark in a red and blue glow, a
// light runs over it, « POPCORN TIME » writes itself under it, then the
// whole picture dives towards the viewer and the app comes out of it.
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

    private let backdrop = UIView()
    /// Everything that dives at the end.
    private let stage = UIView()
    private let glow = CAGradientLayer()
    private let secondGlow = CAGradientLayer()
    private let mascot = UIImageView(image: UIImage(named: "Intro Mascot"))
    private let shine = CAGradientLayer()
    private let wordmark = UIStackView()
    private var letters: [UILabel] = []
    private let catcher = PressCatcherView()

    private var hasStarted = false
    private var isRevealing = false
    private var isFinished = false
    /// Stopped at `freezeTime` (DEBUG): nothing moves until a button.
    private var isFrozen = false
    /// A button ended the titles (no still after it).
    private var isSkipped = false
    #if DEBUG
    /// `-PTDebugLaunchIntroAt <seconds>`: the titles stop at that moment
    /// (screenshots, UI tests); a button then skips them as usual.
    var freezeTime: TimeInterval?
    #endif

    private static let red = UIColor(red: 0.89, green: 0.11, blue: 0.16, alpha: 1)
    private static let blue = UIColor(red: 0.24, green: 0.48, blue: 0.95, alpha: 1)
    private static let mascotSize: CGFloat = 440

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [catcher] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        backdrop.backgroundColor = .black
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)

        catcher.frame = view.bounds
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.isAccessibilityElement = true
        catcher.accessibilityLabel = "Popcorn Time"
        catcher.accessibilityIdentifier = "LaunchIntro"
        view.addSubview(catcher)

        stage.frame = view.bounds
        stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.isUserInteractionEnabled = false
        view.addSubview(stage)

        for (layer, color) in [(glow, Self.red), (secondGlow, Self.blue)] {
            layer.type = .radial
            layer.colors = [color.withAlphaComponent(0.55).cgColor, color.withAlphaComponent(0.18).cgColor, UIColor.clear.cgColor]
            layer.locations = [0, 0.45, 1]
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            layer.opacity = 0
            stage.layer.addSublayer(layer)
        }

        mascot.contentMode = .scaleAspectFit
        mascot.alpha = 0
        stage.addSubview(mascot)
        // The cup is cut at the image's bottom edge: it fades out there.
        let fade = CAGradientLayer()
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.locations = [0, 0.82, 1]
        mascot.layer.mask = fade

        // A band of light, drawn only on the mascot (its own shape as mask).
        shine.colors = [UIColor.clear.cgColor, UIColor.white.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor]
        shine.locations = [0.35, 0.5, 0.65]
        shine.startPoint = CGPoint(x: 0, y: 0.3)
        shine.endPoint = CGPoint(x: 1, y: 0.7)
        let shineMask = CALayer()
        shineMask.contents = mascot.image?.cgImage
        shineMask.contentsGravity = .resizeAspect
        let shineHolder = CALayer()
        shineHolder.mask = shineMask
        shineHolder.addSublayer(shine)
        shineHolder.name = "shineHolder"
        mascot.layer.addSublayer(shineHolder)

        wordmark.axis = .horizontal
        wordmark.alignment = .center
        wordmark.spacing = 10
        // A name in Latin letters: left to right in Arabic too (a stack
        // view lays its letters out from the right there).
        wordmark.semanticContentAttribute = .forceLeftToRight
        let font = UIFont.systemFont(ofSize: 76, weight: .black)
        for (index, character) in "POPCORN TIME".enumerated() {
            let label = UILabel()
            label.text = String(character)
            label.font = font
            label.textColor = index >= 8 ? Self.red : .white
            label.alpha = 0
            label.semanticContentAttribute = .forceLeftToRight
            if character == " " { label.widthAnchor.constraint(equalToConstant: 22).isActive = true }
            letters.append(label)
            wordmark.addArrangedSubview(label)
        }
        stage.addSubview(wordmark)

        // On top of everything, in the stage (a button that skips the
        // titles takes it away with them).
        if let screenBefore {
            screenBefore.frame = view.bounds
            screenBefore.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            stage.addSubview(screenBefore)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !hasStarted else { return }
        let bounds = view.bounds
        let size = Self.mascotSize
        let center = CGPoint(x: bounds.midX, y: bounds.midY - 70)
        mascot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        mascot.center = center
        mascot.layer.mask?.frame = mascot.bounds
        if let holder = mascot.layer.sublayers?.first(where: { $0.name == "shineHolder" }) {
            holder.frame = mascot.bounds
            holder.mask?.frame = mascot.bounds
            shine.frame = CGRect(x: -size * 1.5, y: 0, width: size * 1.5, height: size)
        }
        let glowSize = size * 3
        glow.frame = CGRect(x: center.x - glowSize / 2, y: center.y - glowSize / 2, width: glowSize, height: glowSize)
        secondGlow.frame = glow.frame.offsetBy(dx: size * 0.35, dy: -size * 0.15)
        let wordSize = wordmark.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        wordmark.bounds = CGRect(origin: .zero, size: wordSize)
        wordmark.center = CGPoint(x: bounds.midX, y: center.y + size / 2 + 30 + wordSize.height / 2)
        wordmark.layoutIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        if let screenBefore {
            UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseOut) {
                screenBefore.alpha = 0
            } completion: { _ in
                screenBefore.removeFromSuperview()
            }
        }
        if UIAccessibility.isReduceMotionEnabled {
            playCalm()
        } else {
            play()
        }
        #if DEBUG
        if let freezeTime {
            DispatchQueue.main.asyncAfter(deadline: .now() + freezeTime) { [weak self] in self?.freeze() }
        }
        #endif
    }

    #if DEBUG
    /// Every layer stays as it is shown now, without its animations (a
    /// still picture: the UI tests' wait for the app to settle ends).
    private func freeze() {
        guard !isFinished, !isSkipped else { return }
        isFrozen = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        func still(_ layer: CALayer) {
            if let shown = layer.presentation() {
                layer.opacity = shown.opacity
                layer.transform = shown.transform
                layer.position = shown.position
                layer.bounds = shown.bounds
            }
            layer.removeAllAnimations()
            layer.sublayers?.forEach(still)
        }
        still(view.layer)
        CATransaction.commit()
        // Stopped while the app was showing through: the button that ends
        // the still comes here again.
        if let window = view.window, !window.isKeyWindow {
            window.isUserInteractionEnabled = true
            window.makeKey()
        }
    }
    #endif

    // MARK: - The titles

    private func play() {
        // The mascot rises out of the dark.
        mascot.transform = CGAffineTransform(scaleX: 0.35, y: 0.35).translatedBy(x: 0, y: 60)
        UIView.animate(withDuration: 1.0, delay: 0.15, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.4) {
            self.mascot.transform = .identity
        }
        UIView.animate(withDuration: 0.5, delay: 0.15, options: .curveEaseOut) { self.mascot.alpha = 1 }

        // The glows open behind it, then breathe.
        animateGlow(glow, delay: 0.1)
        animateGlow(secondGlow, delay: 0.35)

        // The light runs over it.
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -Self.mascotSize * 0.75
        sweep.toValue = Self.mascotSize * 1.75
        sweep.beginTime = CACurrentMediaTime() + 1.05
        sweep.duration = 0.7
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.fillMode = .both
        shine.add(sweep, forKey: "sweep")

        // « POPCORN TIME », one letter after the other.
        for (index, letter) in letters.enumerated() {
            letter.transform = CGAffineTransform(translationX: 0, y: 34).scaledBy(x: 1.3, y: 1.3)
            UIView.animate(withDuration: 0.45, delay: 0.85 + Double(index) * 0.045,
                           usingSpringWithDamping: 0.75, initialSpringVelocity: 0.3) {
                letter.alpha = 1
                letter.transform = .identity
            }
        }

        // The dive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.45) { [weak self] in self?.dive() }
    }

    private func animateGlow(_ layer: CAGradientLayer, delay: CFTimeInterval) {
        let now = CACurrentMediaTime()
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 0.75, 1]
        opacity.keyTimes = [0, 0.35, 0.7, 1]
        opacity.duration = 2.2
        opacity.beginTime = now + delay
        opacity.fillMode = .forwards
        opacity.isRemovedOnCompletion = false
        layer.add(opacity, forKey: "opacity")
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.3
        scale.toValue = 1.05
        scale.duration = 1.4
        scale.beginTime = now + delay
        scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
        scale.fillMode = .both
        scale.isRemovedOnCompletion = false
        layer.add(scale, forKey: "scale")
    }

    /// The picture dives towards the viewer, the app comes out of the dark.
    private func dive() {
        guard !isRevealing, !isFrozen else { return }
        isRevealing = true
        UIView.animate(withDuration: 0.75, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
            self.stage.transform = CGAffineTransform(scaleX: 9, y: 9).translatedBy(x: 0, y: 8)
        }
        UIView.animate(withDuration: 0.35, delay: 0.4, options: .curveEaseIn) {
            self.stage.alpha = 0
        }
        reveal(after: 0.3, duration: 0.55)
    }

    /// Reduce Motion: the mascot and the name fade in, then out.
    private func playCalm() {
        UIView.animate(withDuration: 0.5) {
            self.mascot.alpha = 1
            self.letters.forEach { $0.alpha = 1 }
            self.glow.opacity = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.isRevealing, !self.isFrozen else { return }
            self.isRevealing = true
            UIView.animate(withDuration: 0.3) { self.stage.alpha = 0 }
            self.reveal(after: 0.1, duration: 0.4)
        }
    }

    /// The black goes, the app shows through and takes the remote.
    private func reveal(after delay: TimeInterval, duration: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isFrozen else { return }
            self.willReveal?()
        }
        UIView.animate(withDuration: duration, delay: delay, options: .curveEaseInOut) {
            self.backdrop.alpha = 0
        } completion: { [weak self] _ in
            // (Stopped by `freeze`: the titles stay until a button.)
            guard let self, !self.isFinished, !self.isFrozen else { return }
            self.isFinished = true
            self.didFinish?()
        }
    }

    /// Any button: straight to the app.
    private func skip() {
        if isFrozen {
            isFrozen = false
            isRevealing = false
        }
        guard !isRevealing else { return }
        isRevealing = true
        isSkipped = true
        UIView.animate(withDuration: 0.25, delay: 0, options: .beginFromCurrentState) { self.stage.alpha = 0 }
        reveal(after: 0.05, duration: 0.3)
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
