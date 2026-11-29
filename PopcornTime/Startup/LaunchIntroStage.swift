// LaunchIntroStage.swift — the opening titles' picture, the same on the
// Apple TV, the iPhone / iPad and the Mac: the mascot rises out of the dark
// in a red and blue glow, a light runs over it, « POPCORN TIME » writes
// itself under it, then the whole picture dives towards the viewer and the
// app comes out of the black (~3.3 s). Reduce Motion: a plain fade.
//
// Core Animation layers only (no UIKit or AppKit view): each app puts
// `layer` in a view of its own and handles the input (`LaunchIntro` on
// tvOS, `LaunchIntroOverlay` on iOS and macOS). The whole film is laid on
// one timeline when it starts, so a still at any moment
// (`-PTDebugLaunchIntroAt`) is exactly that moment. Sizes:
// `LaunchIntroLayout`, the Apple TV's at full size, smaller on a phone.
import Foundation
import QuartzCore
import CoreText
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Where everything goes (pure)

/// The picture's sizes and places for a canvas: the Apple TV's (a mascot
/// 440 pt tall, « POPCORN TIME » in 76 pt) scaled down to fit a phone, a
/// tablet or a window, never up. Centred in the safe area.
struct LaunchIntroLayout: Equatable {
    /// The Apple TV's sizes (scale 1).
    static let mascotSide: CGFloat = 440
    static let fontSize: CGFloat = 76
    static let letterSpacing: CGFloat = 10
    static let spaceWidth: CGFloat = 22
    /// How far above the middle the mascot's centre is.
    static let lift: CGFloat = 70
    /// Between the mascot and the name.
    static let gap: CGFloat = 30
    /// The share of the safe area's width the name may take, and of its
    /// half height the picture may take above the middle.
    static let widthShare: CGFloat = 0.84
    static let heightShare: CGFloat = 0.72

    /// 1 on the Apple TV; less where the picture would not fit.
    let scale: CGFloat
    let mascotFrame: CGRect
    let glowFrame: CGRect
    let secondGlowFrame: CGRect
    /// The name's frame; its letters are laid out from its left edge.
    let wordmarkFrame: CGRect

    /// - Parameters:
    ///   - bounds: the canvas (the window's content).
    ///   - safeArea: the part of it nothing covers (bars, the notch, the
    ///     home indicator, a window's toolbar).
    ///   - wordmark: the name's size at scale 1 (`LaunchIntroStage.measureWordmark`).
    init(bounds: CGRect, safeArea: CGRect, wordmark: CGSize) {
        let area = safeArea.isEmpty ? bounds : safeArea
        // The picture spans from the mascot's top (`lift` + half the mascot
        // above the middle) to the name's bottom.
        let above = Self.lift + Self.mascotSide / 2
        let byWidth = wordmark.width > 0 ? area.width * Self.widthShare / wordmark.width : 1
        let byHeight = area.height / 2 * Self.heightShare / above
        let scale = max(0.1, min(1, byWidth, byHeight))
        self.scale = scale

        let side = Self.mascotSide * scale
        let center = CGPoint(x: area.midX, y: area.midY - Self.lift * scale)
        mascotFrame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let glowSide = side * 3
        glowFrame = CGRect(x: center.x - glowSide / 2, y: center.y - glowSide / 2, width: glowSide, height: glowSide)
        secondGlowFrame = glowFrame.offsetBy(dx: side * 0.35, dy: -side * 0.15)
        let word = CGSize(width: wordmark.width * scale, height: wordmark.height * scale)
        wordmarkFrame = CGRect(x: center.x - word.width / 2, y: mascotFrame.maxY + Self.gap * scale,
                               width: word.width, height: word.height)
    }
}

/// When things happen (seconds from the start).
enum LaunchIntroTimeline {
    /// The dive begins.
    static let dive: CFTimeInterval = 2.45
    /// The black starts to go: the app shows through and takes the input.
    static let reveal: CFTimeInterval = 2.75
    /// The titles are over.
    static let end: CFTimeInterval = 3.3
    /// Reduce Motion: the picture fades out, then the black.
    static let calmFadeOut: CFTimeInterval = 1.5
    static let calmReveal: CFTimeInterval = 1.6
    static let calmEnd: CFTimeInterval = 2.0
    /// After a « Qui regarde ? » pick: the picker fades into the black.
    static let fadeIn: CFTimeInterval = 0.3
    /// A skip: the picture goes, then the black.
    static let skipReveal: CFTimeInterval = 0.05
    static let skipEnd: CFTimeInterval = 0.35
}

// MARK: - The picture

final class LaunchIntroStage {

    /// Everything; the host puts it in its view and sizes it (`layout`).
    let layer = CALayer()
    /// The picture starts to leave (the dive, the fade, a skip), the black
    /// still whole: what the host hid for the titles can come back unseen
    /// (the Mac's toolbar).
    var willLeave: (() -> Void)?
    /// The dive begins: the app shows through (the host hands it the input).
    var willReveal: (() -> Void)?
    /// The titles are over (the host removes them).
    var didFinish: (() -> Void)?

    private let backdrop = CALayer()
    /// Everything that dives at the end.
    private let stage = CALayer()
    private let glow = CAGradientLayer()
    private let secondGlow = CAGradientLayer()
    private let mascot = CALayer()
    private let mascotFade = CAGradientLayer()
    private let shineHolder = CALayer()
    private let shineMask = CALayer()
    private let shine = CAGradientLayer()
    private let wordmark = CALayer()
    private var letters: [CATextLayer] = []
    private let letterWidths: [CGFloat]
    private let lineHeight: CGFloat

    private var layout: LaunchIntroLayout?
    /// The timeline's start, in `layer`'s time.
    private var start: CFTimeInterval = 0
    private var hasStarted = false
    private(set) var isRevealing = false
    private(set) var isFinished = false
    /// Stopped at a moment (DEBUG still): nothing moves until a skip.
    private(set) var isFrozen = false
    private var pending: [DispatchWorkItem] = []

    static let name = "POPCORN TIME"
    private static let red = CGColor(srgbRed: 0.89, green: 0.11, blue: 0.16, alpha: 1)
    private static let blue = CGColor(srgbRed: 0.24, green: 0.48, blue: 0.95, alpha: 1)
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    private static let clear = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)

    /// The system font, heaviest weight, as UILabel / NSTextField draw it.
    static func font(size: CGFloat) -> CTFont {
        #if canImport(UIKit)
        return UIFont.systemFont(ofSize: size, weight: .black) as CTFont
        #else
        return NSFont.systemFont(ofSize: size, weight: .black) as CTFont
        #endif
    }

    /// One letter's width and the line's height in `font`.
    private static func measure(_ text: String, font: CTFont) -> (width: CGFloat, height: CGFloat) {
        let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(string)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return (ceil(CGFloat(width)), ceil(ascent + descent + leading))
    }

    /// The name's size at scale 1: its letters, `letterSpacing` apart, the
    /// space `spaceWidth` wide.
    static func measureWordmark() -> CGSize {
        let font = font(size: LaunchIntroLayout.fontSize)
        var width: CGFloat = 0
        var height: CGFloat = 0
        for character in name {
            let size = measure(String(character), font: font)
            width += character == " " ? LaunchIntroLayout.spaceWidth : size.width
            height = max(height, size.height)
        }
        width += LaunchIntroLayout.letterSpacing * CGFloat(name.count - 1)
        return CGSize(width: width, height: height)
    }

    /// `mascotImage`: the « Intro Mascot » asset. `contentsScale`: the
    /// screen's (the letters are drawn at it).
    init(mascotImage: CGImage?, contentsScale: CGFloat) {
        let font = Self.font(size: LaunchIntroLayout.fontSize)
        letterWidths = Self.name.map { $0 == " " ? LaunchIntroLayout.spaceWidth : Self.measure(String($0), font: font).width }
        lineHeight = Self.measureWordmark().height

        layer.masksToBounds = true
        backdrop.backgroundColor = Self.black
        layer.addSublayer(backdrop)
        layer.addSublayer(stage)

        for (gradient, color) in [(glow, Self.red), (secondGlow, Self.blue)] {
            gradient.type = .radial
            gradient.colors = [color.copy(alpha: 0.55)!, color.copy(alpha: 0.18)!, Self.clear]
            gradient.locations = [0, 0.45, 1]
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.opacity = 0
            stage.addSublayer(gradient)
        }

        mascot.contents = mascotImage
        mascot.contentsGravity = .resizeAspect
        mascot.opacity = 0
        // The cup is cut at the image's bottom edge: it fades out there.
        mascotFade.colors = [Self.black, Self.black, Self.clear]
        mascotFade.locations = [0, 0.82, 1]
        mascot.mask = mascotFade
        stage.addSublayer(mascot)

        // A band of light, drawn only on the mascot (its own shape as mask).
        shine.colors = [Self.clear, Self.white.copy(alpha: 0.55)!, Self.clear]
        shine.locations = [0.35, 0.5, 0.65]
        shine.startPoint = CGPoint(x: 0, y: 0.3)
        shine.endPoint = CGPoint(x: 1, y: 0.7)
        shineMask.contents = mascotImage
        shineMask.contentsGravity = .resizeAspect
        shineHolder.mask = shineMask
        shineHolder.addSublayer(shine)
        mascot.addSublayer(shineHolder)

        // « POPCORN TIME », one layer per letter, « TIME » in red. Left to
        // right in every language (a name in Latin letters).
        for (index, character) in Self.name.enumerated() {
            let letter = CATextLayer()
            letter.string = String(character)
            letter.foregroundColor = index >= 8 ? Self.red : Self.white
            letter.alignmentMode = .left
            letter.opacity = 0
            letters.append(letter)
            wordmark.addSublayer(letter)
        }
        stage.addSublayer(wordmark)

        setContentsScale(contentsScale)
        // Nothing moves by itself: every change below is animated on purpose.
        disableImplicitAnimations()
    }

    func setContentsScale(_ scale: CGFloat) {
        for sublayer in [layer, backdrop, stage, glow, secondGlow, mascot, mascotFade, shineHolder, shineMask,
                         shine, wordmark] + letters {
            sublayer.contentsScale = scale
        }
    }

    private func disableImplicitAnimations() {
        let none: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(),
                                        "opacity": NSNull(), "transform": NSNull(), "contents": NSNull(),
                                        "fontSize": NSNull(), "font": NSNull(), "sublayers": NSNull(),
                                        "anchorPoint": NSNull()]
        for sublayer in [layer, backdrop, stage, glow, secondGlow, mascot, mascotFade, shineHolder, shineMask,
                         shine, wordmark] + letters {
            sublayer.actions = none
        }
    }

    // MARK: Layout

    /// Lays the picture out for `bounds`, centred in `safeArea` (in
    /// `layer`'s coordinates, y downwards). Again on a rotation.
    func layout(bounds: CGRect, safeArea: CGRect) {
        // Once playing, only a new size (a rotation) moves the picture: not
        // a bar that comes back over it.
        if hasStarted, layout != nil, bounds.size == layer.bounds.size { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.bounds = CGRect(origin: .zero, size: bounds.size)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        backdrop.frame = layer.bounds
        stage.bounds = layer.bounds
        stage.position = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)

        let layout = LaunchIntroLayout(bounds: layer.bounds, safeArea: safeArea,
                                       wordmark: CGSize(width: letterWidths.reduce(0, +)
                                                            + LaunchIntroLayout.letterSpacing * CGFloat(letterWidths.count - 1),
                                                        height: lineHeight))
        self.layout = layout
        let scale = layout.scale

        glow.frame = layout.glowFrame
        secondGlow.frame = layout.secondGlowFrame
        // The frame of a transformed layer is not its size: bounds and
        // position.
        mascot.bounds = CGRect(origin: .zero, size: layout.mascotFrame.size)
        mascot.position = CGPoint(x: layout.mascotFrame.midX, y: layout.mascotFrame.midY)
        mascotFade.frame = mascot.bounds
        shineHolder.frame = mascot.bounds
        shineMask.frame = mascot.bounds
        let side = layout.mascotFrame.width
        shine.frame = CGRect(x: -side * 1.5, y: 0, width: side * 1.5, height: side)

        wordmark.bounds = CGRect(origin: .zero, size: layout.wordmarkFrame.size)
        wordmark.position = CGPoint(x: layout.wordmarkFrame.midX, y: layout.wordmarkFrame.midY)
        let font = Self.font(size: LaunchIntroLayout.fontSize * scale)
        var x: CGFloat = 0
        for (index, letter) in letters.enumerated() {
            let width = letterWidths[index] * scale
            letter.font = font
            letter.fontSize = LaunchIntroLayout.fontSize * scale
            letter.bounds = CGRect(x: 0, y: 0, width: width + 2, height: lineHeight * scale)
            letter.position = CGPoint(x: x + width / 2 + 1, y: lineHeight * scale / 2)
            x += width + LaunchIntroLayout.letterSpacing * scale
        }
    }

    // MARK: Playing

    /// Starts the titles. `calm`: Reduce Motion (a fade). `fadingIn`: the
    /// black comes in first, over what was on screen (« Qui regarde ? »).
    /// `frozenAt`: a still of that moment (DEBUG: screenshots, UI tests)
    /// until `skip()`.
    func play(calm: Bool, fadingIn: Bool = false, frozenAt still: CFTimeInterval? = nil) {
        guard !hasStarted, let layout else { return }
        hasStarted = true
        if let still {
            // A stopped clock: `start + still` for good.
            layer.speed = 0
            start = 1
            layer.timeOffset = start + still
            isFrozen = true
        } else {
            start = layer.convertTime(CACurrentMediaTime(), from: nil)
        }
        let scale = layout.scale

        if fadingIn {
            add(basic("opacity", from: 0, to: 1, at: 0, duration: LaunchIntroTimeline.fadeIn, .easeOut), to: backdrop, key: "fadeIn")
        }

        if calm {
            for layer in [mascot, glow] + letters {
                add(basic("opacity", from: 0, to: 1, at: 0, duration: 0.5, .easeInEaseOut), to: layer, key: "calmIn")
            }
            add(basic("opacity", from: 1, to: 0, at: LaunchIntroTimeline.calmFadeOut, duration: 0.3, .easeInEaseOut),
                to: stage, key: "out")
            add(basic("opacity", from: 1, to: 0, at: LaunchIntroTimeline.calmReveal,
                      duration: LaunchIntroTimeline.calmEnd - LaunchIntroTimeline.calmReveal, .easeInEaseOut),
                to: backdrop, key: "reveal")
            schedule(leave: LaunchIntroTimeline.calmFadeOut, reveal: LaunchIntroTimeline.calmReveal,
                     end: LaunchIntroTimeline.calmEnd)
            return
        }

        // The mascot rises out of the dark.
        let risen = CATransform3DIdentity
        let low = CATransform3DTranslate(CATransform3DMakeScale(0.35, 0.35, 1), 0, 60 * scale, 0)
        add(spring("transform", from: low, to: risen, at: 0.15, duration: 1.0, damping: 0.62, velocity: 0.4),
            to: mascot, key: "rise")
        add(basic("opacity", from: 0, to: 1, at: 0.15, duration: 0.5, .easeOut), to: mascot, key: "show")

        // The glows open behind it, then breathe.
        for (glowLayer, delay) in [(glow, 0.1), (secondGlow, 0.35)] {
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = [0, 1, 0.75, 1]
            opacity.keyTimes = [0, 0.35, 0.7, 1]
            opacity.duration = 2.2
            opacity.beginTime = start + delay
            add(opacity, to: glowLayer, key: "breathe")
            add(basic("transform.scale", from: 0.3, to: 1.05, at: delay, duration: 1.4, .easeOut), to: glowLayer, key: "open")
        }

        // The light runs over it.
        let side = layout.mascotFrame.width
        add(basic("position.x", from: -side * 0.75, to: side * 1.75, at: 1.05, duration: 0.7, .easeInEaseOut),
            to: shine, key: "sweep")

        // « POPCORN TIME », one letter after the other.
        let fallen = CATransform3DScale(CATransform3DMakeTranslation(0, 34 * scale, 0), 1.3, 1.3, 1)
        for (index, letter) in letters.enumerated() {
            let delay = 0.85 + Double(index) * 0.045
            add(spring("transform", from: fallen, to: CATransform3DIdentity, at: delay, duration: 0.45,
                       damping: 0.75, velocity: 0.3), to: letter, key: "write")
            add(spring("opacity", from: 0, to: 1, at: delay, duration: 0.45, damping: 0.75, velocity: 0.3),
                to: letter, key: "show")
        }

        // The dive: the picture comes at the viewer, then goes; the black
        // goes with it and the app comes out of it.
        let dived = CATransform3DTranslate(CATransform3DMakeScale(9, 9, 1), 0, 8 * scale, 0)
        add(basic("transform", from: CATransform3DIdentity, to: dived, at: LaunchIntroTimeline.dive, duration: 0.75, .easeIn),
            to: stage, key: "dive")
        add(basic("opacity", from: 1, to: 0, at: LaunchIntroTimeline.dive + 0.4, duration: 0.35, .easeIn), to: stage, key: "out")
        add(basic("opacity", from: 1, to: 0, at: LaunchIntroTimeline.reveal,
                  duration: LaunchIntroTimeline.end - LaunchIntroTimeline.reveal, .easeInEaseOut),
            to: backdrop, key: "reveal")
        schedule(leave: LaunchIntroTimeline.dive, reveal: LaunchIntroTimeline.reveal, end: LaunchIntroTimeline.end)
    }

    /// Any input: straight to the app (the picture, then the black, go).
    /// From a still too. Nothing once the app shows through.
    func skip() {
        guard hasStarted, !isFinished else { return }
        if isFrozen {
            // The clock runs again from the still.
            let paused = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
            isFrozen = false
            isRevealing = false
        }
        guard !isRevealing else { return }
        cancelPending()
        let now = layer.convertTime(CACurrentMediaTime(), from: nil) - start
        // From what is on screen now: the picture fades, then the black.
        let stageOpacity = stage.presentation()?.opacity ?? stage.opacity
        let backdropOpacity = backdrop.presentation()?.opacity ?? backdrop.opacity
        stage.removeAnimation(forKey: "out")
        backdrop.removeAnimation(forKey: "reveal")
        backdrop.removeAnimation(forKey: "fadeIn")
        add(basic("opacity", from: stageOpacity, to: 0, at: now, duration: 0.25, .easeOut), to: stage, key: "out")
        add(basic("opacity", from: backdropOpacity, to: 0, at: now + LaunchIntroTimeline.skipReveal,
                  duration: LaunchIntroTimeline.skipEnd - LaunchIntroTimeline.skipReveal, .easeInEaseOut),
            to: backdrop, key: "reveal")
        schedule(leave: now, reveal: now + LaunchIntroTimeline.skipReveal, end: now + LaunchIntroTimeline.skipEnd, from: now)
    }

    /// Stops everything at once (the host goes: a link, the window closed).
    func stop() {
        cancelPending()
        isFinished = true
        layer.removeAllAnimations()
        for sublayer in [backdrop, stage, glow, secondGlow, mascot, shine, wordmark] + letters {
            sublayer.removeAllAnimations()
        }
    }

    // MARK: The clock

    /// `willLeave` at `leave`, `willReveal` at `reveal`, `didFinish` at
    /// `end` (seconds from the start; `from`: the timeline's time now). Not
    /// while still.
    private func schedule(leave: CFTimeInterval, reveal: CFTimeInterval, end: CFTimeInterval, from now: CFTimeInterval = 0) {
        guard !isFrozen else { return }
        let leaving = DispatchWorkItem { [weak self] in
            guard let self, !self.isFrozen, !self.isFinished else { return }
            self.willLeave?()
        }
        let revealing = DispatchWorkItem { [weak self] in
            guard let self, !self.isFrozen, !self.isFinished else { return }
            self.isRevealing = true
            self.willReveal?()
        }
        let ending = DispatchWorkItem { [weak self] in
            guard let self, !self.isFrozen, !self.isFinished else { return }
            self.isRevealing = true
            self.isFinished = true
            self.didFinish?()
        }
        pending = [leaving, revealing, ending]
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, leave - now), execute: leaving)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, reveal - now), execute: revealing)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, end - now), execute: ending)
    }

    private func cancelPending() {
        pending.forEach { $0.cancel() }
        pending = []
    }

    private func add(_ animation: CAAnimation, to target: CALayer, key: String) {
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        target.add(animation, forKey: key)
    }

    private func basic(_ keyPath: String, from: Any, to: Any, at delay: CFTimeInterval, duration: CFTimeInterval,
                       _ timing: CAMediaTimingFunctionName) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = value(from)
        animation.toValue = value(to)
        animation.beginTime = start + delay
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        return animation
    }

    /// A spring as UIKit's `usingSpringWithDamping` draws one over
    /// `duration`: that response, that damping ratio.
    private func spring(_ keyPath: String, from: Any, to: Any, at delay: CFTimeInterval, duration: CFTimeInterval,
                        damping ratio: CGFloat, velocity: CGFloat) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        let omega = 2 * CGFloat.pi / CGFloat(duration)
        animation.mass = 1
        animation.stiffness = omega * omega
        animation.damping = 2 * ratio * omega
        animation.initialVelocity = velocity
        animation.fromValue = value(from)
        animation.toValue = value(to)
        animation.beginTime = start + delay
        animation.duration = animation.settlingDuration
        return animation
    }

    private func value(_ any: Any) -> Any {
        if let transform = any as? CATransform3D { return NSValue(caTransform3D: transform) }
        if let float = any as? Float { return NSNumber(value: float) }
        if let double = any as? Double { return NSNumber(value: double) }
        if let cgFloat = any as? CGFloat { return NSNumber(value: Double(cgFloat)) }
        if let int = any as? Int { return NSNumber(value: int) }
        return any
    }
}

// MARK: - A view to show it in

#if canImport(UIKit)
/// The picture in a UIKit view (Apple TV, iPhone, iPad), laid out in its
/// safe area. Input is the host's.
class LaunchIntroCanvasView: UIView {
    let stage = LaunchIntroStage(mascotImage: UIImage(named: "Intro Mascot")?.cgImage, contentsScale: 2)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.addSublayer(stage.layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        stage.layout(bounds: bounds, safeArea: bounds.inset(by: safeAreaInsets))
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { stage.setContentsScale(traitCollection.displayScale) }
    }
}
#elseif canImport(AppKit)
/// The picture in an AppKit view (the Mac), laid out in its safe area (under
/// the window's toolbar). Input is the host's.
class LaunchIntroCanvasNSView: NSView {
    let stage = LaunchIntroStage(mascotImage: NSImage(named: "Intro Mascot")?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                                 contentsScale: 2)

    /// y downwards, as the stage lays itself out.
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(stage.layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        let insets = safeAreaInsets
        let safe = NSRect(x: insets.left, y: insets.top, width: max(0, bounds.width - insets.left - insets.right),
                          height: max(0, bounds.height - insets.top - insets.bottom))
        stage.layout(bounds: bounds, safeArea: safe)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        stage.setContentsScale(window?.backingScaleFactor ?? 2)
    }
}
#endif
