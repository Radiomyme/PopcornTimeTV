// LaunchIntroStage.swift — the opening titles' picture, the same on the
// Apple TV, the iPhone / iPad and the Mac.
//
// The mascot's picture (« Intro Mascot », 2048 px, cut out) brought to
// life by Core Animation, sharp up to a 4K screen: the cup rises out of the
// dark, the mascot pops out of it (gold sparks fly), a light runs over the
// glass, it winks (« Intro Mascot Wink », the eye only), its ▶ lights up,
// then the picture dives into the ▶ and the app opens through it, a
// ▶-shaped hole that grows over the screen (~2.75 s). Reduce Motion: the
// mascot still, winking, faded in and out.
//
// Core Animation layers only (no UIKit or AppKit view): each app puts
// `layer` in a view of its own and handles the input (`LaunchIntro` on
// tvOS, `LaunchIntroOverlay` on iOS and macOS). The whole film is laid on
// one timeline when it starts, so a still at any moment
// (`-PTDebugLaunchIntroAt`) is exactly that moment. Where things go:
// `LaunchIntroLayout`; where things are in the picture: `LaunchIntroArt`.
import Foundation
import QuartzCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - The picture (pure)

/// Where things are in the mascot's picture (a square, 0…1, y downwards),
/// traced on the 2048 px picture: the cup's top edge that splits the cup
/// from the mascot, the ▶ on the cup, the winking eye.
enum LaunchIntroArt {
    /// The traced picture's side, in pixels.
    static let traced: CGFloat = 2048

    /// The cup's top edge, left to right: the stripes' rounded tops and
    /// the notches between them.
    static let rimOutline: [CGPoint] = [
        (318, 1290), (330, 1275), (347, 1267), (368, 1272), (380, 1285), (383, 1293),
        (387, 1318), (400, 1305), (437, 1299), (474, 1305), (488, 1320), (492, 1340),
        (497, 1325), (515, 1312), (560, 1307), (603, 1312), (620, 1330), (628, 1360),
        (632, 1345), (650, 1327), (707, 1318), (757, 1326), (774, 1345), (781, 1373),
        (785, 1352), (800, 1335), (840, 1325), (905, 1332), (933, 1350), (941, 1387),
        (945, 1360), (962, 1338), (1020, 1326), (1072, 1335), (1088, 1355), (1097, 1387),
        (1102, 1355), (1120, 1333), (1187, 1322), (1240, 1330), (1262, 1350), (1270, 1380),
        (1274, 1352), (1290, 1330), (1343, 1317), (1400, 1324), (1425, 1342), (1430, 1360),
        (1434, 1335), (1450, 1314), (1490, 1305), (1530, 1310), (1552, 1328), (1558, 1350),
        (1562, 1320), (1580, 1302), (1610, 1293), (1645, 1297), (1663, 1307), (1670, 1317),
        (1673, 1300), (1685, 1287), (1700, 1282), (1715, 1286), (1723, 1295),
    ].map { CGPoint(x: $0.0 / traced, y: $0.1 / traced) }

    /// The mascot is never drawn under this line (inside the cup, under
    /// the deepest notch): it rises from below it.
    static let clipBottom: CGFloat = 0.7
    /// It pops out of the cup around this point (on the rim).
    static let popAnchor = CGPoint(x: 0.5, y: 0.655)
    /// The ▶ on the cup: its corners (top, tip, bottom), how round they
    /// are, and the centre and size `triangle(around:size:)` draws it at.
    static let playCorners = [CGPoint(x: 902 / traced, y: 1510 / traced),
                              CGPoint(x: 1222 / traced, y: 1682 / traced),
                              CGPoint(x: 902 / traced, y: 1855 / traced)]
    static let playRadius: CGFloat = 40 / traced
    static let play = CGPoint(x: 0.507, y: 0.821)
    static let playSize: CGFloat = 0.112
    /// The wink picture is this square of the mascot's (the eye on the
    /// left, as in the drawn wink); it shows through a soft round window.
    static let winkSquare = CGRect(x: 383 / traced, y: 600 / traced, width: 560 / traced, height: 560 / traced)
    /// The mascot's head (the light and the sparks go around it).
    static let headCenter = CGPoint(x: 0.5, y: 0.37)

    /// The cup in a square of `side`: under its top edge, down past the
    /// picture's bottom. Its sides go wide: nothing else is drawn there.
    static func cup(side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 1.2 * side))
        path.addLine(to: CGPoint(x: 0, y: clipBottom * side))
        for point in rimOutline {
            path.addLine(to: CGPoint(x: point.x * side, y: point.y * side))
        }
        path.addLine(to: CGPoint(x: side, y: clipBottom * side))
        path.addLine(to: CGPoint(x: side, y: 1.2 * side))
        path.closeSubpath()
        return path
    }

    /// Everything but the cup (even-odd): the mascot's own mask.
    static func mascot(side: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(CGRect(x: -side, y: -side, width: 3 * side, height: 3 * side))
        path.addPath(cup(side: side))
        return path
    }

    /// The ▶ on the cup with its round corners, in a square of `side`.
    static func playShape(side: CGFloat) -> CGPath {
        let corners = playCorners.map { CGPoint(x: $0.x * side, y: $0.y * side) }
        let path = CGMutablePath()
        let last = corners[corners.count - 1], first = corners[0]
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for index in corners.indices {
            path.addArc(tangent1End: corners[index], tangent2End: corners[(index + 1) % corners.count],
                        radius: playRadius * side)
        }
        path.closeSubpath()
        return path
    }

    /// A ▶ (pointing right) of size `size` around `center`; size 0 is a point.
    static func triangle(around center: CGPoint, size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x - 0.6 * size, y: center.y - 0.7 * size))
        path.addLine(to: CGPoint(x: center.x + 0.8 * size, y: center.y))
        path.addLine(to: CGPoint(x: center.x - 0.6 * size, y: center.y + 0.7 * size))
        path.closeSubpath()
        return path
    }

    /// The black with a ▶-shaped hole: what stays drawn of the titles.
    static func hole(in bounds: CGRect, around center: CGPoint, size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addPath(triangle(around: center, size: size))
        return path
    }

    /// A four-pointed spark of `radius` around (0, 0).
    static func spark(radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let inner = radius * 0.22
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4 - .pi / 2
            let length = index.isMultiple(of: 2) ? radius : inner
            let point = CGPoint(x: cos(angle) * length, y: sin(angle) * length)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Where everything goes (pure)

/// The mascot's size and place for a canvas: as large as the safe area
/// allows (`heightShare` of its height, `widthShare` of its width), never
/// larger than its picture can be drawn sharp (`sharpSide`: its pixels at
/// the screen's scale), centred.
struct LaunchIntroLayout: Equatable {
    static let heightShare: CGFloat = 0.72
    static let widthShare: CGFloat = 0.86
    /// Its centre this far under the middle (in sides): the cup fades out
    /// at the bottom, the head is what weighs.
    static let drop: CGFloat = 0.03

    let side: CGFloat
    let mascotFrame: CGRect
    /// The ▶ on the cup, where the picture dives (in the canvas).
    let playCenter: CGPoint
    let playSize: CGFloat

    /// - Parameters:
    ///   - bounds: the canvas (the window's content).
    ///   - safeArea: the part of it nothing covers (bars, the notch, the
    ///     home indicator, a window's toolbar).
    ///   - sharpSide: the largest side the picture is drawn sharp at.
    init(bounds: CGRect, safeArea: CGRect, sharpSide: CGFloat) {
        let area = safeArea.isEmpty ? bounds : safeArea
        let side = max(1, min(area.height * Self.heightShare, area.width * Self.widthShare, sharpSide))
        self.side = side
        let center = CGPoint(x: area.midX, y: area.midY + Self.drop * side)
        mascotFrame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        playCenter = CGPoint(x: mascotFrame.minX + LaunchIntroArt.play.x * side,
                             y: mascotFrame.minY + LaunchIntroArt.play.y * side)
        playSize = LaunchIntroArt.playSize * side
    }
}

/// When things happen (seconds from the start).
enum LaunchIntroTimeline {
    /// The cup rises out of the dark.
    static let rise: CFTimeInterval = 0.06
    /// The mascot pops out of it.
    static let pop: CFTimeInterval = 0.5
    /// A light runs over the glass.
    static let sweep: CFTimeInterval = 1.0
    /// It winks.
    static let wink: CFTimeInterval = 1.2
    /// Its ▶ lights up, then flares.
    static let light: CFTimeInterval = 1.4
    static let flare: CFTimeInterval = 1.95
    /// The dive into the ▶ begins.
    static let dive: CFTimeInterval = 2.1
    /// The ▶-shaped hole opens: the app shows through and takes the input.
    static let reveal: CFTimeInterval = 2.3
    /// The titles are over.
    static let end: CFTimeInterval = 2.75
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

// MARK: - The stage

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
    /// The dark red light under the cup, and the soft light behind the head.
    private let ambience = CAGradientLayer()
    private let halo = CAGradientLayer()
    /// The picture: the cup and the mascot, cut along the cup's top edge
    /// so the mascot can pop out of it. The cup's bottom fades out.
    private let mascot = CALayer()
    private let mascotFade = CAGradientLayer()
    /// The cup's dark inside, seen when the mascot leaps.
    private let inside = CAShapeLayer()
    /// Clips the mascot under the rim; it bobs on its own.
    private let headHolder = CALayer()
    private let headBob = CALayer()
    private let head = CALayer()
    private let headMask = CAShapeLayer()
    /// The winking eye, over the open one.
    private let wink = CALayer()
    private let winkWindow = CAGradientLayer()
    private let cup = CALayer()
    private let cupMask = CAShapeLayer()
    /// The ▶ lit from inside: its glow, then its body.
    private let playLight = CALayer()
    private let playHalo = CAShapeLayer()
    private let playFill = CAGradientLayer()
    private let playFillMask = CAShapeLayer()
    /// A band of light, drawn only on the picture (its own shape as mask).
    private let shineHolder = CALayer()
    private let shineMask = CALayer()
    private let shine = CAGradientLayer()
    /// The sparks: a burst as it pops out, twinkles, a gold ring.
    private let sparks = CALayer()
    private var bursts: [CAShapeLayer] = []
    private var twinkles: [CAShapeLayer] = []
    private var ring: [CAShapeLayer] = []
    /// The ▶'s flare.
    private let bloom = CAGradientLayer()
    /// The titles' mask while the app opens through the ▶.
    private let hole = CAShapeLayer()
    /// The ▶ hole's lit edge (half of it shows, outside the hole).
    private let rim = CAShapeLayer()

    private let mascotImage: CGImage?
    private let winkImage: CGImage?
    private var screenScale: CGFloat
    private var layout: LaunchIntroLayout?
    private var laidOut: (bounds: CGRect, safeArea: CGRect)?
    /// The timeline's start, in `layer`'s time.
    private var start: CFTimeInterval = 0
    private var hasStarted = false
    /// Reduce Motion's fade, not the scene.
    private var isCalm = false
    /// A skip took over the timeline.
    private var hasSkipped = false
    /// `willLeave` was sent (a rebuild after it doesn't send it again).
    private var hasLeft = false
    private(set) var isRevealing = false
    private(set) var isFinished = false
    /// Stopped at a moment (DEBUG still): nothing moves until a skip.
    private(set) var isFrozen = false
    private var pending: [DispatchWorkItem] = []

    private static let red = CGColor(srgbRed: 0.89, green: 0.11, blue: 0.16, alpha: 1)
    private static let gold = CGColor(srgbRed: 1, green: 0.83, blue: 0.45, alpha: 1)
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    private static let clear = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)

    /// A picture of the app's assets (« Intro Mascot », « Intro Mascot Wink »).
    static func picture(named name: String) -> CGImage? {
        #if canImport(UIKit)
        return UIImage(named: name)?.cgImage
        #else
        return NSImage(named: name)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    /// `contentsScale`: the screen's (the shapes are drawn at it, and the
    /// picture is never drawn larger than its pixels at it). The pictures:
    /// the app's; without the wink, no wink; without the mascot, a dark
    /// screen that opens the same way.
    init(contentsScale: CGFloat,
         mascotImage: CGImage? = LaunchIntroStage.picture(named: "Intro Mascot"),
         winkImage: CGImage? = LaunchIntroStage.picture(named: "Intro Mascot Wink")) {
        self.mascotImage = mascotImage
        self.winkImage = winkImage
        screenScale = contentsScale

        layer.masksToBounds = true
        backdrop.backgroundColor = Self.black
        layer.addSublayer(backdrop)
        layer.addSublayer(stage)

        ambience.type = .radial
        ambience.colors = [CGColor(srgbRed: 0.42, green: 0.02, blue: 0.05, alpha: 0.6),
                           CGColor(srgbRed: 0.2, green: 0.01, blue: 0.03, alpha: 0.3), Self.clear]
        ambience.locations = [0, 0.45, 1]
        ambience.startPoint = CGPoint(x: 0.5, y: 0.5)
        ambience.endPoint = CGPoint(x: 1, y: 1)
        stage.addSublayer(ambience)
        halo.type = .radial
        halo.colors = [CGColor(srgbRed: 1, green: 0.92, blue: 0.85, alpha: 0.14),
                       CGColor(srgbRed: 0.55, green: 0.65, blue: 1, alpha: 0.05), Self.clear]
        halo.locations = [0, 0.5, 1]
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        stage.addSublayer(halo)

        // The picture. Its cup is cut at the bottom edge: it fades out there.
        mascotFade.colors = [Self.black, Self.black, Self.clear]
        mascotFade.locations = [0, 0.84, 1]
        mascot.mask = mascotFade
        stage.addSublayer(mascot)
        inside.fillColor = CGColor(srgbRed: 0.03, green: 0, blue: 0.01, alpha: 1)
        mascot.addSublayer(inside)
        headHolder.masksToBounds = true
        mascot.addSublayer(headHolder)
        headHolder.addSublayer(headBob)
        head.contents = mascotImage
        head.contentsGravity = .resize
        headMask.fillRule = .evenOdd
        head.mask = headMask
        headBob.addSublayer(head)
        wink.contents = winkImage
        wink.contentsGravity = .resize
        wink.opacity = 0
        // Only the eye: a soft round window on the wink picture.
        winkWindow.type = .radial
        winkWindow.colors = [Self.black, Self.black, Self.clear]
        winkWindow.locations = [0, 0.62, 1]
        winkWindow.startPoint = CGPoint(x: 0.5, y: 0.5)
        winkWindow.endPoint = CGPoint(x: 1, y: 1)
        wink.mask = winkWindow
        head.addSublayer(wink)
        cup.contents = mascotImage
        cup.contentsGravity = .resize
        cup.mask = cupMask
        mascot.addSublayer(cup)

        playLight.opacity = 0
        playHalo.fillColor = CGColor(srgbRed: 1, green: 0.42, blue: 0.12, alpha: 1)
        playHalo.shadowColor = CGColor(srgbRed: 1, green: 0.45, blue: 0.1, alpha: 1)
        playHalo.shadowOpacity = 1
        playHalo.shadowOffset = .zero
        playLight.addSublayer(playHalo)
        playFill.type = .radial
        playFill.colors = [CGColor(srgbRed: 1, green: 0.98, blue: 0.86, alpha: 1),
                           CGColor(srgbRed: 1, green: 0.76, blue: 0.32, alpha: 1),
                           CGColor(srgbRed: 1, green: 0.36, blue: 0.1, alpha: 1)]
        playFill.locations = [0, 0.5, 1]
        playFill.opacity = 0.88
        playFill.mask = playFillMask
        playLight.addSublayer(playFill)
        mascot.addSublayer(playLight)

        shine.colors = [Self.clear, Self.white.copy(alpha: 0.32)!, Self.clear]
        shine.locations = [0.43, 0.5, 0.57]
        shine.startPoint = CGPoint(x: 0, y: 0.25)
        shine.endPoint = CGPoint(x: 1, y: 0.75)
        shineMask.contents = mascotImage
        shineMask.contentsGravity = .resize
        shineHolder.mask = shineMask
        shineHolder.addSublayer(shine)
        // On the mascot itself: it follows its leaps.
        head.addSublayer(shineHolder)

        stage.addSublayer(sparks)
        for _ in 0..<14 { bursts.append(Self.sparkLayer()) }
        for _ in 0..<7 { twinkles.append(Self.sparkLayer()) }
        for _ in 0..<18 { ring.append(Self.sparkLayer()) }
        for spark in bursts + twinkles + ring { sparks.addSublayer(spark) }

        bloom.type = .radial
        bloom.colors = [CGColor(srgbRed: 1, green: 0.62, blue: 0.35, alpha: 0.95), Self.red.copy(alpha: 0.5)!, Self.clear]
        bloom.locations = [0, 0.35, 1]
        bloom.startPoint = CGPoint(x: 0.5, y: 0.5)
        bloom.endPoint = CGPoint(x: 1, y: 1)
        bloom.opacity = 0
        stage.addSublayer(bloom)
        hole.fillRule = .evenOdd
        hole.fillColor = Self.black
        rim.fillColor = nil
        rim.strokeColor = CGColor(srgbRed: 1, green: 0.93, blue: 0.9, alpha: 1)
        rim.lineJoin = .round
        rim.shadowColor = Self.red
        rim.shadowOpacity = 1
        rim.shadowRadius = 14
        rim.shadowOffset = .zero
        rim.opacity = 0
        layer.addSublayer(rim)

        setContentsScale(contentsScale)
        // Nothing moves by itself: every change below is animated on purpose.
        disableImplicitAnimations()
    }

    private static func sparkLayer() -> CAShapeLayer {
        let spark = CAShapeLayer()
        spark.fillColor = gold
        spark.shadowColor = gold
        spark.shadowOpacity = 0.9
        spark.shadowOffset = .zero
        spark.opacity = 0
        return spark
    }

    private var allLayers: [CALayer] {
        [layer, backdrop, stage, ambience, halo, mascot, mascotFade, inside, headHolder, headBob, head, headMask,
         wink, winkWindow, cup, cupMask, playLight, playHalo, playFill, playFillMask, shineHolder, shineMask, shine,
         sparks, bloom, hole, rim] + bursts + twinkles + ring
    }

    func setContentsScale(_ scale: CGFloat) {
        let changed = scale != screenScale
        screenScale = scale
        for sublayer in allLayers {
            sublayer.contentsScale = scale
        }
        // The sharp size depends on it: laid out again before playing.
        if changed, !hasStarted, let laidOut {
            layout(bounds: laidOut.bounds, safeArea: laidOut.safeArea)
        }
    }

    private func disableImplicitAnimations() {
        let none: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(),
                                        "opacity": NSNull(), "transform": NSNull(), "contents": NSNull(),
                                        "path": NSNull(), "sublayers": NSNull(), "anchorPoint": NSNull(),
                                        "shadowPath": NSNull(), "shadowRadius": NSNull()]
        for sublayer in allLayers {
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
        let resized = hasStarted && layout != nil
        laidOut = (bounds, safeArea)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.bounds = CGRect(origin: .zero, size: bounds.size)
        layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        backdrop.frame = layer.bounds
        stage.bounds = layer.bounds
        stage.position = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        sparks.frame = layer.bounds

        let sharpSide = mascotImage.map { CGFloat($0.width) / max(1, screenScale) } ?? .greatestFiniteMagnitude
        let layout = LaunchIntroLayout(bounds: layer.bounds, safeArea: safeArea, sharpSide: sharpSide)
        self.layout = layout
        let side = layout.side
        let frame = layout.mascotFrame
        let square = CGRect(x: 0, y: 0, width: side, height: side)

        ambience.bounds = CGRect(x: 0, y: 0, width: side * 2.6, height: side * 1.5)
        ambience.position = CGPoint(x: frame.midX, y: frame.maxY - side * 0.05)
        halo.bounds = CGRect(x: 0, y: 0, width: side * 1.9, height: side * 1.9)
        halo.position = CGPoint(x: frame.minX + LaunchIntroArt.headCenter.x * side,
                                y: frame.minY + LaunchIntroArt.headCenter.y * side)

        // The frame of a transformed layer is not its size: bounds and position.
        mascot.bounds = square
        mascot.position = CGPoint(x: frame.midX, y: frame.midY)
        mascotFade.frame = square
        let anchor = LaunchIntroArt.popAnchor
        inside.frame = square
        inside.path = CGPath(ellipseIn: CGRect(x: 0.17 * side, y: 0.6 * side, width: 0.66 * side, height: 0.12 * side),
                             transform: nil)
        // The mascot's holder clips it under the rim; it reaches far above
        // (the leap) and to the sides.
        headHolder.frame = CGRect(x: -side, y: -side, width: 3 * side, height: (1 + LaunchIntroArt.clipBottom) * side)
        for bobbing in [headBob, head] {
            bobbing.bounds = square
            bobbing.anchorPoint = anchor
        }
        headBob.position = CGPoint(x: side + anchor.x * side, y: side + anchor.y * side)
        head.position = CGPoint(x: anchor.x * side, y: anchor.y * side)
        headMask.frame = square
        headMask.path = LaunchIntroArt.mascot(side: side)
        let eye = LaunchIntroArt.winkSquare
        wink.frame = CGRect(x: eye.minX * side, y: eye.minY * side, width: eye.width * side, height: eye.height * side)
        winkWindow.frame = wink.bounds
        cup.frame = square
        cupMask.frame = square
        cupMask.path = LaunchIntroArt.cup(side: side)

        let play = LaunchIntroArt.playShape(side: side)
        let playBox = play.boundingBoxOfPath
        playLight.frame = square
        playHalo.frame = square
        playHalo.path = play
        playHalo.shadowPath = play
        playHalo.shadowRadius = side * 0.045
        playFill.frame = playBox
        var toBox = CGAffineTransform(translationX: -playBox.minX, y: -playBox.minY)
        playFillMask.frame = CGRect(origin: .zero, size: playBox.size)
        playFillMask.path = play.copy(using: &toBox)
        // The light's heart where the ▶'s body is thickest.
        playFill.startPoint = CGPoint(x: 0.36, y: 0.5)
        playFill.endPoint = CGPoint(x: 1.05, y: 1.05)

        shineHolder.frame = square
        shineMask.frame = square
        shine.frame = CGRect(x: -side * 1.5, y: 0, width: side * 1.5, height: side)

        bloom.bounds = CGRect(x: 0, y: 0, width: side * 1.1, height: side * 1.1)
        bloom.position = layout.playCenter
        hole.frame = layer.bounds
        hole.path = LaunchIntroArt.hole(in: layer.bounds, around: layout.playCenter, size: 0)
        rim.frame = layer.bounds
        rim.path = LaunchIntroArt.triangle(around: layout.playCenter, size: 0)
        rim.lineWidth = max(5, side / 90)

        // The sparks' shapes (where they fly is laid on the timeline).
        var dice = Dice(seed: 7)
        for spark in bursts {
            let radius = side * (0.014 + 0.012 * dice.next())
            shape(spark, radius: radius, white: dice.next() < 0.3)
        }
        for spark in twinkles {
            shape(spark, radius: side * (0.024 + 0.014 * dice.next()), white: true)
        }
        for spark in ring {
            let radius = side * (0.007 + 0.006 * dice.next())
            spark.bounds = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
            spark.path = CGPath(ellipseIn: spark.bounds, transform: nil)
            spark.shadowPath = spark.path
            spark.shadowRadius = radius * 1.6
        }

        // A new size while playing (a rotation, a window resized): the
        // timeline again for it, on the same clock (it goes on where it was).
        if resized, !isFrozen, !isFinished, !isRevealing, !hasSkipped {
            cancelPending()
            layer.mask = nil
            if isCalm { playCalm() } else { playScene() }
        }
    }

    private func shape(_ spark: CAShapeLayer, radius: CGFloat, white: Bool) {
        spark.bounds = CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)
        spark.path = LaunchIntroArt.spark(radius: radius)
        spark.shadowPath = spark.path
        spark.shadowRadius = radius * 0.6
        spark.fillColor = white ? Self.white : Self.gold
    }

    // MARK: Playing

    /// Starts the titles. `calm`: Reduce Motion (a fade). `fadingIn`: the
    /// black comes in first, over what was on screen (« Qui regarde ? »).
    /// `frozenAt`: a still of that moment (DEBUG: screenshots, UI tests)
    /// until `skip()`.
    func play(calm: Bool, fadingIn: Bool = false, frozenAt still: CFTimeInterval? = nil) {
        guard !hasStarted, layout != nil else { return }
        hasStarted = true
        isCalm = calm
        if let still {
            // A stopped clock: `start + still` for good.
            layer.speed = 0
            start = 1
            layer.timeOffset = start + still
            isFrozen = true
        } else {
            start = layer.convertTime(CACurrentMediaTime(), from: nil)
        }
        if fadingIn {
            add(basic("opacity", from: 0, to: 1, at: 0, duration: LaunchIntroTimeline.fadeIn, .easeOut), to: backdrop, key: "fadeIn")
        }
        if calm { playCalm() } else { playScene() }
    }

    /// The whole scene, then the dive into the ▶ and the app through it.
    private func playScene() {
        guard let layout else { return }
        typealias Time = LaunchIntroTimeline
        let elapsed = timelineNow
        let side = layout.side
        let bounds = layer.bounds

        // The light comes up.
        add(basic("opacity", from: 0, to: 1, at: 0, duration: 0.6, .easeOut), to: ambience, key: "show")
        add(basic("opacity", from: 0, to: 1, at: 0.3, duration: 0.7, .easeOut), to: halo, key: "show")
        add(basic("transform.scale", from: 0.6, to: 1, at: 0.3, duration: 1.2, .easeOut), to: halo, key: "open")

        // The cup rises out of the dark (its bottom stays in the fade).
        let risen = keyframes("transform", [
            CATransform3DMakeTranslation(0, 0.55 * side, 0), CATransform3DMakeTranslation(0, -0.018 * side, 0),
            CATransform3DMakeTranslation(0, 0.005 * side, 0), CATransform3DIdentity,
        ], times: [0, 0.62, 0.84, 1], at: Time.rise, duration: 0.5)
        for part in [cup, inside] {
            add(risen, to: part, key: "rise")
            add(basic("opacity", from: 0, to: 1, at: Time.rise, duration: 0.25, .easeOut), to: part, key: "show")
        }

        // The mascot pops out of it: up from inside, stretched, then
        // squashed as it lands, then still.
        func leap(_ lift: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CATransform3D {
            CATransform3DScale(CATransform3DMakeTranslation(0, lift * side, 0), width, height, 1)
        }
        let pop = keyframes("transform", [
            leap(0.8, 0.7, 0.85), leap(-0.02, 0.88, 1.1), leap(0.004, 1.05, 0.95), leap(0, 0.985, 1.015), CATransform3DIdentity,
        ], times: [0, 0.42, 0.64, 0.82, 1], at: Time.pop, duration: 0.62)
        pop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                               CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        add(pop, to: head, key: "pop")

        // Sparks fly from the rim as it comes out.
        var dice = Dice(seed: 11)
        let rimY = mascot.position.y - side / 2 + 0.64 * side
        for spark in bursts {
            let from = CGPoint(x: mascot.position.x + (dice.next() - 0.5) * 0.55 * side, y: rimY)
            let outward: CGFloat = from.x < mascot.position.x ? -1 : 1
            let dx = outward * (0.45 + 0.45 * dice.next()) * side, dy = -(0.15 + 0.45 * dice.next()) * side
            let begin = Time.pop + 0.2 + 0.16 * Double(dice.next())
            let length = 0.75 + 0.3 * Double(dice.next())
            fly(spark, through: [from, CGPoint(x: from.x + 0.55 * dx, y: from.y + 0.8 * dy),
                                 CGPoint(x: from.x + dx, y: from.y + dy + 0.15 * side)],
                at: begin, duration: length, turn: (dice.next() < 0.5 ? -1 : 1) * .pi)
        }

        // A light runs over the glass, sparks twinkle around the head.
        add(basic("position.x", from: -side * 0.75, to: side * 1.75, at: Time.sweep, duration: 0.65, .easeInEaseOut),
            to: shine, key: "sweep")
        let headPoint = CGPoint(x: mascot.position.x - side / 2 + LaunchIntroArt.headCenter.x * side,
                                y: mascot.position.y - side / 2 + LaunchIntroArt.headCenter.y * side)
        for (index, spark) in twinkles.enumerated() {
            // Around the head, above it and on its sides, never on its face.
            let angle = -CGFloat.pi * (0.02 + 0.96 * CGFloat(index) / CGFloat(twinkles.count - 1)) + (dice.next() - 0.5) * 0.2
            let reach = (0.56 + 0.1 * dice.next()) * side
            spark.position = CGPoint(x: headPoint.x + cos(angle) * reach, y: headPoint.y + sin(angle) * reach * 0.85)
            let begin = Time.sweep + 0.05 + 0.85 * Double(dice.next())
            add(keyframes("opacity", [0, 1, 0], times: [0, 0.4, 1], at: begin, duration: 0.42), to: spark, key: "twinkle")
            add(keyframes("transform", [CATransform3DMakeScale(0.1, 0.1, 1), CATransform3DMakeRotation(.pi / 4, 0, 0, 1),
                                        CATransform3DScale(CATransform3DMakeRotation(.pi / 2, 0, 0, 1), 0.1, 0.1, 1)],
                          times: [0, 0.4, 1], at: begin, duration: 0.42), to: spark, key: "turn")
        }

        // It winks (and bobs a little with it).
        if winkImage != nil {
            add(keyframes("opacity", [0, 1, 1, 0], times: [0, 0.16, 0.8, 1], at: Time.wink, duration: 0.42), to: wink, key: "wink")
        }
        add(keyframes("transform", [CATransform3DIdentity, CATransform3DMakeScale(1.02, 0.97, 1),
                                    CATransform3DMakeScale(0.99, 1.025, 1), CATransform3DIdentity],
                      times: [0, 0.3, 0.65, 1], at: Time.wink - 0.04, duration: 0.45), to: headBob, key: "bob")

        // Its ▶ lights up like a neon, a gold ring turns around the cup…
        add(keyframes("opacity", [0, 0.75, 0.15, 0.9, 0.55, 1], times: [0, 0.14, 0.26, 0.46, 0.58, 1],
                      at: Time.light, duration: 0.45), to: playLight, key: "light")
        add(keyframes("opacity", [0, 0.35, 0.35, 1], times: [0, 0.4, 0.75, 1], at: Time.light,
                      duration: Time.reveal + 0.2 - Time.light), to: bloom, key: "flare")
        add(keyframes("transform.scale", [0.35, 0.55, 0.6, 1.4], times: [0, 0.4, 0.62, 1], at: Time.light,
                      duration: Time.reveal + 0.2 - Time.light), to: bloom, key: "grow")
        let center = CGPoint(x: mascot.position.x, y: mascot.position.y - side / 2 + 0.8 * side)
        for (index, spark) in ring.enumerated() {
            orbit(spark, around: center, radii: CGSize(width: 0.56 * side, height: 0.085 * side),
                  rise: 0.15 * side, phase: 2 * .pi * CGFloat(index) / CGFloat(ring.count),
                  at: Time.light + 0.04 * Double(index % 3), duration: 0.8)
        }

        // …then the picture dives into the ▶…
        let point = layout.playCenter
        let d = CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
        let dived = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(d.x, d.y, 0), 9, 9, 1), -d.x, -d.y, 0)
        add(basic("transform", from: CATransform3DIdentity, to: dived, at: Time.dive, duration: Time.end - Time.dive, .easeIn),
            to: stage, key: "dive")
        add(basic("opacity", from: 1, to: 0, at: Time.reveal + 0.2, duration: Time.end - Time.reveal - 0.2, .easeIn),
            to: stage, key: "out")

        // …and the app opens through it: a ▶-shaped hole in the black.
        let size = max(bounds.width, bounds.height) * 5
        let curve = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.9, 0.5)
        let opening = basic("path", from: LaunchIntroArt.hole(in: bounds, around: point, size: 0),
                            to: LaunchIntroArt.hole(in: bounds, around: point, size: size),
                            at: Time.dive + 0.08, duration: Time.end - Time.dive - 0.13, .easeIn)
        opening.timingFunction = curve
        add(opening, to: hole, key: "open")
        let edge = basic("path", from: LaunchIntroArt.triangle(around: point, size: 0),
                         to: LaunchIntroArt.triangle(around: point, size: size),
                         at: Time.dive + 0.08, duration: Time.end - Time.dive - 0.13, .easeIn)
        edge.timingFunction = curve
        add(edge, to: rim, key: "open")
        add(keyframes("opacity", [0, 1, 1, 0], times: [0, 0.1, 0.75, 1], at: Time.dive + 0.08,
                      duration: Time.end - Time.dive - 0.08), to: rim, key: "lit")
        add(basic("opacity", from: 1, to: 0, at: Time.end - 0.15, duration: 0.15, .easeIn), to: backdrop, key: "reveal",
            fill: .forwards)

        schedule(leave: Time.dive, reveal: Time.reveal, end: Time.end, from: elapsed)
        if isFrozen {
            // A stopped clock draws nothing that moves under a mask: as
            // live, the mask only from the dive (a still after it shows the
            // hole over the picture at rest).
            if layer.timeOffset - start >= Time.dive - 0.1 { layer.mask = hole }
        } else {
            // The mask only from the dive: none over the picture before.
            let masking = DispatchWorkItem { [weak self] in
                guard let self, !self.isFinished else { return }
                self.layer.mask = self.hole
            }
            pending.append(masking)
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, start + Time.dive - 0.1 - now), execute: masking)
        }
    }

    /// Reduce Motion: the mascot still, winking, its ▶ lit, faded in and out.
    private func playCalm() {
        typealias Time = LaunchIntroTimeline
        // In and out in one animation (two on one property: the later one
        // would hold its first value over the earlier).
        let length = Time.calmFadeOut + 0.3
        add(keyframes("opacity", [0, 1, 1, 0], times: [0, 0.5 / length, Time.calmFadeOut / length, 1], at: 0,
                      duration: length), to: stage, key: "out")
        add(basic("opacity", from: 0, to: 1, at: 0.3, duration: 0.4, .easeInEaseOut), to: playLight, key: "light")
        if winkImage != nil {
            add(basic("opacity", from: 0, to: 1, at: 0.6, duration: 0.15, .easeInEaseOut), to: wink, key: "wink")
        }
        add(basic("opacity", from: 1, to: 0, at: Time.calmReveal, duration: Time.calmEnd - Time.calmReveal, .easeInEaseOut),
            to: backdrop, key: "reveal", fill: .forwards)
        schedule(leave: Time.calmFadeOut, reveal: Time.calmReveal, end: Time.calmEnd, from: timelineNow)
    }

    /// Where the timeline is now (0 at its start; a still: its moment).
    private var timelineNow: CFTimeInterval {
        isFrozen ? layer.timeOffset - start : max(0, layer.convertTime(CACurrentMediaTime(), from: nil) - start)
    }

    /// A spark along `points` (an arc), growing then going, turning by `turn`.
    private func fly(_ spark: CALayer, through points: [CGPoint], at begin: CFTimeInterval,
                     duration: CFTimeInterval, turn: CGFloat) {
        let path = keyframes("position", points.map { NSValue(point: $0) }, times: [0, 0.45, 1], at: begin, duration: duration)
        path.calculationMode = .cubic
        path.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        add(path, to: spark, key: "fly")
        add(keyframes("opacity", [0, 1, 1, 0], times: [0, 0.12, 0.6, 1], at: begin, duration: duration), to: spark, key: "show")
        add(keyframes("transform", [CATransform3DMakeScale(0.2, 0.2, 1), CATransform3DMakeRotation(turn / 2, 0, 0, 1),
                                    CATransform3DScale(CATransform3DMakeRotation(turn, 0, 0, 1), 0.3, 0.3, 1)],
                      times: [0, 0.35, 1], at: begin, duration: duration), to: spark, key: "turn")
    }

    /// A gold dot turning around the cup on a flat ellipse (bright in
    /// front, dim behind), rising as it turns.
    private func orbit(_ spark: CALayer, around center: CGPoint, radii: CGSize, rise: CGFloat, phase: CGFloat,
                       at begin: CFTimeInterval, duration: CFTimeInterval) {
        let steps = 28
        var points: [NSValue] = []
        var glow: [CGFloat] = []
        var times: [NSNumber] = []
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let angle = phase + 2 * .pi * 1.25 * t
            let shrink = 1 - 0.12 * t
            points.append(NSValue(point: CGPoint(x: center.x + cos(angle) * radii.width * shrink,
                                                 y: center.y - rise * t + sin(angle) * radii.height * shrink)))
            let front = (sin(angle) + 1) / 2
            let envelope = min(1, t / 0.18) * min(1, (1 - t) / 0.25)
            glow.append(envelope * (0.2 + 0.8 * front))
            times.append(NSNumber(value: Double(t)))
        }
        let path = CAKeyframeAnimation(keyPath: "position")
        path.values = points
        path.keyTimes = times
        path.beginTime = start + begin
        path.duration = duration
        add(path, to: spark, key: "orbit")
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = glow.map { NSNumber(value: Double($0)) }
        opacity.keyTimes = times
        opacity.beginTime = start + begin
        opacity.duration = duration
        add(opacity, to: spark, key: "glow")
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
        hasSkipped = true
        cancelPending()
        // The ▶ hole's edge would still light up over the app.
        rim.removeAllAnimations()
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
        for sublayer in allLayers {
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
            guard let self, !self.isFrozen, !self.isFinished, !self.hasLeft else { return }
            self.hasLeft = true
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
        pending.append(contentsOf: [leaving, revealing, ending])
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, leave - now), execute: leaving)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, reveal - now), execute: revealing)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, end - now), execute: ending)
    }

    private func cancelPending() {
        pending.forEach { $0.cancel() }
        pending = []
    }

    private func add(_ animation: CAAnimation, to target: CALayer, key: String, fill: CAMediaTimingFillMode = .both) {
        animation.fillMode = fill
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

    private func keyframes(_ keyPath: String, _ values: [Any], times: [Double], at delay: CFTimeInterval,
                           duration: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values.map(value)
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.beginTime = start + delay
        animation.duration = duration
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

/// The same « random » sparks at every launch (and in every still).
private struct Dice {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// 0…1.
    mutating func next() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
    }
}

#if canImport(UIKit)
private extension NSValue {
    convenience init(point: CGPoint) { self.init(cgPoint: point) }
}
#endif

// MARK: - A view to show it in

#if canImport(UIKit)
/// The picture in a UIKit view (Apple TV, iPhone, iPad), laid out in its
/// safe area. Input is the host's.
class LaunchIntroCanvasView: UIView {
    let stage = LaunchIntroStage(contentsScale: 2)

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
    let stage = LaunchIntroStage(contentsScale: 2)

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
