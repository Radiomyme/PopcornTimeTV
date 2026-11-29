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

/// Where the picture goes (`LaunchIntroLayout`): the Apple TV's sizes at full scale, smaller
/// where they would not fit, never larger; centred in the safe area; the name always inside it.
final class LaunchIntroLayoutTests: CheckedTestCase {

    private typealias Layout = LaunchIntroLayout
    /// « POPCORN TIME » in the system font, heaviest weight, 76 pt, letters 10 pt apart.
    private let wordmark = CGSize(width: 700, height: 91)

    private func layout(_ width: CGFloat, _ height: CGFloat, top: CGFloat = 0, left: CGFloat = 0,
                        bottom: CGFloat = 0, right: CGFloat = 0) -> (Layout, CGRect) {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let safe = CGRect(x: left, y: top, width: width - left - right, height: height - top - bottom)
        return (Layout(bounds: bounds, safeArea: safe, wordmark: wordmark), safe)
    }

    /// Everything inside the safe area, centred across it.
    private func checkFits(_ layout: Layout, in safe: CGRect, _ label: String) {
        check(safe.contains(layout.wordmarkFrame), "\(label): the name inside the safe area")
        check(safe.contains(layout.mascotFrame), "\(label): the mascot inside the safe area")
        check(abs(layout.wordmarkFrame.midX - safe.midX) < 0.5, "\(label): the name centred")
        check(abs(layout.mascotFrame.midX - safe.midX) < 0.5, "\(label): the mascot centred")
        check(layout.wordmarkFrame.minY > layout.mascotFrame.maxY, "\(label): the name under the mascot")
        let top = layout.mascotFrame.minY - safe.minY, bottom = safe.maxY - layout.wordmarkFrame.maxY
        check(top > 0 && bottom > 0, "\(label): room above and below")
    }

    func testTheAppleTVKeepsItsSizes() {
        let (tv, safe) = layout(1920, 1080, top: 60, left: 80, bottom: 60, right: 80)
        eq(tv.scale, 1, "full size")
        eq(tv.mascotFrame, CGRect(x: 740, y: 250, width: 440, height: 440), "the mascot, 70 pt above the middle")
        eq(tv.wordmarkFrame, CGRect(x: 610, y: 720, width: 700, height: 91), "the name 30 pt under it")
        eq(tv.glowFrame.width, 1320, "the glow, three mascots wide")
        checkFits(tv, in: safe, "Apple TV")
        // Without a safe area (as before): the same picture.
        eq(Layout(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeArea: .zero, wordmark: wordmark), tv,
           "no safe area: the whole screen")
    }

    func testAPhoneInBothOrientations() {
        let (portrait, portraitSafe) = layout(393, 852, top: 59, bottom: 34)
        check(portrait.scale < 0.5 && portrait.scale > 0.4, "portrait: the name fits the width (\(portrait.scale))")
        checkFits(portrait, in: portraitSafe, "iPhone portrait")
        check(portrait.wordmarkFrame.width <= portraitSafe.width * Layout.widthShare + 0.5, "a margin on each side")

        let (landscape, landscapeSafe) = layout(852, 393, left: 59, bottom: 21, right: 59)
        check(landscape.scale < 0.5 && landscape.scale > 0.4, "landscape: the picture fits the height (\(landscape.scale))")
        checkFits(landscape, in: landscapeSafe, "iPhone landscape")
        check(abs(portrait.scale - landscape.scale) < 0.1, "about the same size either way")
    }

    func testATabletAndAMacWindow() {
        let (iPad, iPadSafe) = layout(1194, 834, top: 24, bottom: 20)
        check(iPad.scale > 0.9 && iPad.scale < 1, "an iPad: almost the Apple TV's size (\(iPad.scale))")
        checkFits(iPad, in: iPadSafe, "iPad landscape")
        let (iPadPortrait, iPadPortraitSafe) = layout(834, 1194, top: 24, bottom: 20)
        checkFits(iPadPortrait, in: iPadPortraitSafe, "iPad portrait")

        // The Mac's window at its default size, under its toolbar.
        let (mac, macSafe) = layout(1280, 800, top: 52)
        checkFits(mac, in: macSafe, "Mac window")
        check(mac.scale < 1, "smaller than on a television")
        // Full screen on a large display: never larger than the Apple TV's.
        eq(layout(3008, 1692).0.scale, 1, "never larger")
    }

    func testTheNameIsMeasuredInTheSystemFont() {
        let measured = LaunchIntroStage.measureWordmark()
        check(measured.width > 550 && measured.width < 850, "about 700 pt wide (\(measured.width))")
        check(measured.height > 70 && measured.height < 110, "one line of 76 pt (\(measured.height))")
    }

    func testTheTimeline() {
        typealias Time = LaunchIntroTimeline
        check(Time.dive < Time.reveal && Time.reveal < Time.end, "the dive, then the app, then the end")
        check(Time.end > 3 && Time.end < 3.5, "about 3.3 s")
        check(Time.calmFadeOut < Time.calmReveal && Time.calmReveal < Time.calmEnd && Time.calmEnd < Time.end,
              "Reduce Motion: shorter, a fade")
        check(Time.skipReveal < Time.skipEnd && Time.skipEnd < 0.5, "a skip: at once")
    }
}
