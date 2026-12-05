//
//  LaunchIntroPolicyTests.swift
//  PopcornTimeTests
//
//  When the opening titles play (`PopcornTime/Startup/LaunchIntroPolicy.swift`, compiled into
//  this bundle): never over what a launch asks first, never for a link, never in the UI tests
//  unless asked; the setting, on by default, read from the command line too. On the iPhone, the
//  iPad and the Mac: only in the first window, after « Qui regarde ? ». And where the picture
//  goes on each screen (`LaunchIntroStage.swift`, compiled into this bundle too).
//

import XCTest
import ImageIO

final class LaunchIntroPolicyTests: CheckedTestCase {

    private typealias Policy = LaunchIntroPolicy

    private func launch(enabled: Bool = true, harness: Bool = false, forced: Bool = false, link: Bool = false,
                        restores: Bool = false, asks: Bool = false) -> Policy.Launch {
        var launch = Policy.Launch()
        launch.isEnabled = enabled
        launch.isHarness = harness
        launch.isForced = forced
        launch.opensLink = link
        launch.restoresState = restores
        launch.asksSomething = asks
        return launch
    }

    func testAnOrdinaryLaunchPlaysTheTitles() {
        check(Policy.shouldPlay(launch()), "a cold launch with nothing to ask")
    }

    func testTheTitlesNeverHideWhatTheLaunchAsks() {
        check(!Policy.shouldPlay(launch(asks: true)), "the Terms of Service, What's New or « Vos langues » come first")
    }

    func testALinkOrARestoredSceneGoesStraightToTheApp() {
        check(!Policy.shouldPlay(launch(link: true)), "the Top Shelf, a deep link")
        check(!Policy.shouldPlay(launch(restores: true)), "a scene the system brings back")
        check(!Policy.shouldPlay(launch(forced: true, link: true)), "not even when asked for")
    }

    func testTheSettingTurnsThemOff() {
        check(!Policy.shouldPlay(launch(enabled: false)), "Settings > Opening Animation off")
    }

    func testTheTestRunsSeeThemOnlyWhenAsked() {
        check(!Policy.shouldPlay(launch(harness: true)), "a UI test or debug-hook run")
        check(Policy.shouldPlay(launch(harness: true, forced: true)), "-PTDebugLaunchIntro YES")
        check(Policy.shouldPlay(launch(enabled: false, forced: true, asks: true)), "asked for: the screenshots of the titles")
    }

    func testTheLaunchArguments() {
        check(Policy.isHarness(arguments: ["app", "-tosAccepted", "YES"]), "the UI tests' -tosAccepted")
        check(Policy.isHarness(arguments: ["app", "-PTDebugTab", "movies"]), "a debug hook")
        check(!Policy.isHarness(arguments: ["app", "-PTDebugLaunchIntro", "YES"]), "the titles' own argument is no harness")
        check(!Policy.isHarness(arguments: ["app", "-PTDebugLaunchIntroAt", "1.2"]), "nor the still's")
        check(!Policy.isHarness(arguments: ["app"]), "a plain launch")

        check(Policy.isForced(arguments: ["app", "-PTDebugLaunchIntro", "YES"]), "YES")
        check(!Policy.isForced(arguments: ["app", "-PTDebugLaunchIntro", "NO"]), "NO")
        check(!Policy.isForced(arguments: ["app", "-PTDebugLaunchIntro"]), "no value")
        check(Policy.isForced(arguments: ["app", "-PTDebugLaunchIntroAt", "2.5"]), "a still asks for the titles")
        eq(Policy.freezeTime(arguments: ["app", "-PTDebugLaunchIntroAt", "2.5"]), 2.5, "the still's moment")
        eq(Policy.freezeTime(arguments: ["app", "-PTDebugLaunchIntroAt", "soon"]), nil, "not a number")
        eq(Policy.freezeTime(arguments: ["app", "-PTDebugLaunchIntroAt", "-1"]), nil, "before the start")
        eq(Policy.freezeTime(arguments: ["app"]), nil, "none")
    }

    /// `-PTDebugLaunchIntro launch`: the UI tests see the rule of a real launch.
    func testALaunchLikeARealOneForTheUITests() {
        let real = ["app", "-tosAccepted", "YES", "-PTDebugTab", "home", "-PTDebugLaunchIntro", "launch"]
        check(Policy.followsTheLaunch(arguments: real), "the argument")
        check(!Policy.isHarness(arguments: real), "the UI tests' arguments are no harness then")
        check(!Policy.isForced(arguments: real), "nothing forces the titles")
        let still = real + ["-PTDebugLaunchIntroAt", "0.5"]
        check(!Policy.isForced(arguments: still), "a still forces nothing either")
        eq(Policy.freezeTime(arguments: still), 0.5, "the still's moment is kept")
        check(!Policy.followsTheLaunch(arguments: ["app", "-PTDebugLaunchIntro", "YES"]), "YES forces them")
        check(!Policy.followsTheLaunch(arguments: ["app", "-PTDebugLaunchIntro"]), "no value")
    }

    func testTheSettingIsOnByDefault() {
        let name = "LaunchIntroPolicyTests"
        guard let defaults = UserDefaults(suiteName: name) else { return XCTFail("no defaults") }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        check(Policy.isEnabled(defaults), "never set: on")
        defaults.set(false, forKey: Policy.enabledKey)
        check(!Policy.isEnabled(defaults), "turned off in Settings")
        defaults.set(true, forKey: Policy.enabledKey)
        check(Policy.isEnabled(defaults), "turned on again")
        // `-launchIntroEnabled NO` on the command line is a string.
        defaults.set("NO", forKey: Policy.enabledKey)
        check(!Policy.isEnabled(defaults), "NO as a string, from the command line")
    }

    // MARK: - iPhone, iPad and Mac

    private func window(first: Bool = true, asksProfile: Bool = false, _ launch: Policy.Launch = Policy.Launch()) -> Policy.Window {
        return Policy.Window(launch: launch, isFirst: first, asksProfile: asksProfile)
    }

    func testTheFirstWindowOfALaunchPlaysThem() {
        eq(Policy.step(window()), .play, "a cold launch's first window")
        eq(Policy.step(window(first: false)), .none, "a second window (⌘N, a Dock click, another iPad scene)")
        eq(Policy.step(window(first: false, launch(forced: true))), .none, "not even when asked for")
    }

    func testAWindowFollowsTheAppleTVRule() {
        eq(Policy.step(window(launch(asks: true))), .none, "What's New or « Vos langues » come first")
        eq(Policy.step(window(launch(link: true))), .none, "a link (onOpenURL, a web link handed over)")
        eq(Policy.step(window(launch(restores: true))), .none, "Handoff, a restored scene")
        eq(Policy.step(window(launch(enabled: false))), .none, "Settings › Opening Animation off")
        eq(Policy.step(window(launch(harness: true))), .none, "a UI test or a debug-hook run")
        eq(Policy.step(window(launch(harness: true, forced: true))), .play, "-PTDebugLaunchIntro YES")
    }

    func testTheyWaitForWhoIsWatching() {
        eq(Policy.step(window(asksProfile: true)), .waitForProfile, "« Qui regarde ? » first, then the titles")
        eq(Policy.step(window(asksProfile: true, launch(asks: true))), .waitForProfile,
           "what the launch asks is asked again for the picked profile")
        eq(Policy.step(window(asksProfile: true, launch(link: true))), .none, "a launch by link: no titles after the pick")
        eq(Policy.step(window(asksProfile: true, launch(restores: true))), .none, "a scene brought back")
        eq(Policy.step(window(asksProfile: true, launch(enabled: false))), .none, "off: nothing to wait for")
        eq(Policy.step(window(asksProfile: true, launch(harness: true))), .none, "a test run: nothing to wait for")
        // After the pick (`LaunchIntroCoordinator.titlesAfterPick`): the same rule without the question.
        eq(Policy.step(window(launch(asks: true))), .none, "the picked profile's « Vos langues »")
        eq(Policy.step(window(launch(link: true))), .none, "a link held while it asked")
    }

    /// What the iPhone's / iPad's scene connection says.
    func testTheSceneConnection() {
        check(!Policy.opensLink(urls: 0, activities: []), "a tap on the icon")
        check(Policy.opensLink(urls: 1, activities: []), "popcorntime://…")
        check(Policy.opensLink(urls: 0, activities: [NSUserActivityTypeBrowsingWeb]), "a web link handed over")
        check(!Policy.restoresScene(activities: [], restoration: nil), "nothing brought back")
        check(!Policy.restoresScene(activities: [], restoration: "com.apple.SwiftUI.stateRestoration"),
              "SwiftUI's own record, at every launch after the first: no scene brought back")
        check(Policy.restoresScene(activities: [], restoration: "com.popcorntime.ios.page"), "a restored state")
        check(Policy.restoresScene(activities: ["com.apple.corespotlightitem"], restoration: nil), "Spotlight, Handoff")
        check(!Policy.restoresScene(activities: [NSUserActivityTypeBrowsingWeb], restoration: nil), "a web link is a link")
    }

    /// The iPhone's and the Mac's own hooks (`IOSDebugHooks`, `MacDebugHooks`) read arguments
    /// of their own: a run with them is a harness, unless it asks for a real launch's rule.
    func testTheAppsOwnHooksAreAHarnessToo() {
        check(Policy.isHarness(arguments: ["app"], hooksActive: true), "a hook on")
        check(!Policy.isHarness(arguments: ["app"], hooksActive: false), "a plain launch")
        check(Policy.isHarness(arguments: ["app", "-PTDebugTab", "home"], hooksActive: false), "a -PTDebug argument")
        check(!Policy.isHarness(arguments: ["app", "-PTDebugLaunchIntro", "launch"], hooksActive: true),
              "-PTDebugLaunchIntro launch: a real launch's rule")
        check(!Policy.isHarness(arguments: ["app", "-PTDebugLaunchIntroAt", "1.2"], hooksActive: false), "the still is no harness")
    }
}

/// Where the mascot goes (`LaunchIntroLayout`): as large as the safe area allows, never larger than
/// its picture is sharp at, centred.
final class LaunchIntroLayoutTests: CheckedTestCase {

    private typealias Layout = LaunchIntroLayout

    private func layout(_ width: CGFloat, _ height: CGFloat, top: CGFloat = 0, left: CGFloat = 0,
                        bottom: CGFloat = 0, right: CGFloat = 0, sharp: CGFloat = 1024) -> (Layout, CGRect) {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let safe = CGRect(x: left, y: top, width: width - left - right, height: height - top - bottom)
        return (Layout(bounds: bounds, safeArea: safe, sharpSide: sharp), safe)
    }

    /// Inside the safe area, centred across it, the ▶ on its cup.
    private func checkFits(_ layout: Layout, in safe: CGRect, _ label: String) {
        check(safe.contains(layout.mascotFrame), "\(label): the mascot inside the safe area")
        check(abs(layout.mascotFrame.midX - safe.midX) < 0.5, "\(label): centred")
        check(layout.mascotFrame.contains(layout.playCenter), "\(label): the ▶ on the cup")
        check(layout.playCenter.y > layout.mascotFrame.midY, "\(label): the ▶ low on it")
    }

    func testTheAppleTV() {
        // A 4K television: 1920 × 1080 points at 2x, the picture 2048 px (1024 pt sharp).
        let (tv, safe) = layout(1920, 1080, top: 60, left: 80, bottom: 60, right: 80)
        eq(tv.side, 960 * Layout.heightShare, "72 % of the safe height")
        checkFits(tv, in: safe, "Apple TV")
        check(tv.side * 2 <= 2048, "drawn at most at its pixels on a 4K screen (\(tv.side * 2) px)")
        eq(Layout(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeArea: .zero, sharpSide: 1024).mascotFrame.midX,
           960, "no safe area: the whole screen")
    }

    func testNeverLargerThanItsPictureIsSharp() {
        let (small, _) = layout(1920, 1080, sharp: 440)
        eq(small.side, 440, "a smaller picture: smaller on screen, never blurred")
        let (large, _) = layout(3008, 1692, sharp: 1024)
        eq(large.side, 1024, "a large window: the picture's own size")
    }

    func testAPhoneInBothOrientations() {
        let (portrait, portraitSafe) = layout(393, 852, top: 59, bottom: 34, sharp: 2048 / 3)
        eq(portrait.side, 393 * Layout.widthShare, "upright: as wide as the phone allows")
        checkFits(portrait, in: portraitSafe, "iPhone portrait")
        let (landscape, landscapeSafe) = layout(852, 393, left: 59, bottom: 21, right: 59, sharp: 2048 / 3)
        eq(landscape.side, 372 * Layout.heightShare, "on its side: as tall as the phone allows")
        checkFits(landscape, in: landscapeSafe, "iPhone landscape")
    }

    func testATabletAndAMacWindow() {
        let (iPad, iPadSafe) = layout(1194, 834, top: 24, bottom: 20)
        checkFits(iPad, in: iPadSafe, "iPad landscape")
        let (iPadPortrait, iPadPortraitSafe) = layout(834, 1194, top: 24, bottom: 20)
        checkFits(iPadPortrait, in: iPadPortraitSafe, "iPad portrait")
        // The Mac's window at its default size, under its toolbar.
        let (mac, macSafe) = layout(1280, 800, top: 52)
        checkFits(mac, in: macSafe, "Mac window")
        check(mac.side < 960 * Layout.heightShare, "a window: smaller than on a television (\(mac.side))")
    }

    func testTheTimeline() {
        typealias Time = LaunchIntroTimeline
        let order = [Time.rise, Time.pop, Time.sweep, Time.wink, Time.light, Time.flare, Time.dive, Time.reveal, Time.end]
        eq(order, order.sorted(), "the cup, the pop, the light, the wink, the ▶, the dive, the app")
        check(Time.end < 3, "under 3 s")
        check(Time.calmFadeOut < Time.calmReveal && Time.calmReveal < Time.calmEnd && Time.calmEnd < Time.end,
              "Reduce Motion: shorter, a fade")
        check(Time.skipReveal < Time.skipEnd && Time.skipEnd < 0.5, "a skip: at once")
    }
}

/// Where things are in the mascot's picture (`LaunchIntroArt`): the cut between the cup and the
/// mascot, the ▶, the wink; and the pictures themselves.
final class LaunchIntroArtTests: CheckedTestCase {

    private typealias Art = LaunchIntroArt
    private let side: CGFloat = 1000

    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }

    func testTheCutFollowsTheCupsTopEdge() {
        let outline = Art.rimOutline
        eq(outline.map(\.x), outline.map(\.x).sorted(), "left to right")
        check(outline.allSatisfy { $0.y > 0.6 && $0.y < Art.clipBottom }, "on the rim, above where the mascot is clipped")
        let cup = Art.cup(side: side), mascot = Art.mascot(side: side)
        for (point, label) in [(at(0.5, 0.95), "the cup's bottom"), (at(Art.play.x, Art.play.y), "the ▶"), (at(0.25, 0.75), "a stripe")] {
            check(cup.contains(point), "\(label): the cup's")
            check(!mascot.contains(point, using: .evenOdd), "\(label): not the mascot's")
        }
        for (point, label) in [(at(0.5, 0.3), "the face"), (at(0.14, 0.45), "a side bubble"), (at(0.5, 0.06), "the top")] {
            check(!cup.contains(point), "\(label): not the cup's")
            check(mascot.contains(point, using: .evenOdd), "\(label): the mascot's")
        }
        check(Art.popAnchor.y > 0.6 && Art.popAnchor.y < Art.clipBottom, "it pops out from the rim")
    }

    func testThePlayAndTheWink() {
        let play = Art.playShape(side: side)
        check(play.contains(at(Art.play.x, Art.play.y)), "the dive goes into the ▶")
        let box = play.boundingBoxOfPath
        let drawn = Art.triangle(around: at(Art.play.x, Art.play.y), size: Art.playSize * side).boundingBoxOfPath
        // Its round corners make it a little smaller than the sharp ▶ the hole grows from.
        check(abs(box.midX - drawn.midX) < 0.02 * side && abs(box.midY - drawn.midY) < 0.02 * side,
              "the hole grows from the ▶'s middle (\(box) / \(drawn))")
        check(box.width < drawn.width && box.width > drawn.width * 0.8, "about the ▶'s width")
        check(CGRect(x: 0, y: 0, width: 1, height: 1).contains(Art.winkSquare), "the wink inside the picture")
        check(Art.winkSquare.midX > 0.5 && Art.winkSquare.midY < 0.5, "the eye on the right, up")
    }

    func testTheHoleStartsAsAPointAndEndsOverTheScreen() {
        let bounds = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let center = CGPoint(x: 971, y: 886)
        check(Art.triangle(around: center, size: 0).boundingBoxOfPath.size == .zero, "a point at first")
        let open = Art.triangle(around: center, size: 1920 * 5)
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: 1920, y: 0), CGPoint(x: 0, y: 1080), CGPoint(x: 1920, y: 1080)] {
            check(open.contains(corner), "covers \(corner)")
        }
        check(Art.hole(in: bounds, around: center, size: 0).contains(center, using: .evenOdd), "closed: all black")
        check(!Art.hole(in: bounds, around: center, size: 400).contains(center, using: .evenOdd), "open: the app shows")
    }

    /// The pictures in the assets: the mascot 2048 px and cut out, the wink the square it covers.
    func testThePictures() throws {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("PopcornTime/Resources/Images.xcassets")
        func picture(_ path: String) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(assets.appendingPathComponent(path) as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        let mascot = try XCTUnwrap(picture("Intro Mascot.imageset/IntroMascot.heic"), "the mascot")
        eq(mascot.width, Int(Art.traced), "2048 px wide: sharp on a 4K screen")
        eq(mascot.height, mascot.width, "square")
        check(![.none, .noneSkipLast, .noneSkipFirst].contains(mascot.alphaInfo), "cut out")
        let wink = try XCTUnwrap(picture("Intro Mascot Wink.imageset/IntroMascotWink.heic"), "the wink")
        eq(CGFloat(wink.width), (Art.winkSquare.width * Art.traced).rounded(), "the wink: its square of the mascot")
    }
}
