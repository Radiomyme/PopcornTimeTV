//
//  LaunchIntroPolicyTests.swift
//  PopcornTimeTests
//
//  When the Apple TV's opening titles play (`PopcornTime/Startup/LaunchIntroPolicy.swift`,
//  compiled into this bundle): never over what a launch asks first, never for a link, never in
//  the UI tests unless asked; the setting, on by default, read from the command line too.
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
}
