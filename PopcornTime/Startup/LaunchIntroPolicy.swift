// LaunchIntroPolicy.swift — when the opening titles play: on the Apple TV
// (`LaunchIntro`, its own window over the app's), on the iPhone, the iPad
// and the Mac (`LaunchIntroOverlay`, over the first window's content). One
// rule for the three. Pure: the apps and the unit tests (PopcornTimeTests)
// share it.
import Foundation

enum LaunchIntroPolicy {

    /// Settings > « Animation d'ouverture » (on by default).
    static let enabledKey = "launchIntroEnabled"

    /// The setting. `bool(forKey:)` also reads `-launchIntroEnabled NO`
    /// on the command line (a string there, not a Bool).
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        return defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }

    /// DEBUG launch arguments that ask for the titles (screenshots, UI
    /// tests): `-PTDebugLaunchIntro YES` plays them, `-PTDebugLaunchIntroAt
    /// <seconds>` stops them at that moment until a button is pressed.
    /// `-PTDebugLaunchIntro launch`: they follow a real launch's rule (the
    /// UI tests' arguments are no harness then, and nothing forces them):
    /// never over what the launch asks, never for a link.
    static let forceArgument = "-PTDebugLaunchIntro"
    static let freezeArgument = "-PTDebugLaunchIntroAt"

    /// A UI test or a debug-hook run (`-tosAccepted`, any other
    /// `-PTDebug…` argument): no titles, unless asked for.
    static func isHarness(arguments: [String]) -> Bool {
        if followsTheLaunch(arguments: arguments) { return false }
        return arguments.contains { argument in
            argument == "-tosAccepted"
                || (argument.hasPrefix("-PTDebug") && argument != forceArgument && argument != freezeArgument)
        }
    }

    /// The same, with the app's own verification hooks (the iPhone's
    /// `IOSDebugHooks`, the Mac's `MacDebugHooks` and
    /// `BoundedStorageDebugHooks`, which also read other arguments):
    /// `-PTDebugLaunchIntro launch` still makes the run a real launch.
    static func isHarness(arguments: [String], hooksActive: Bool) -> Bool {
        if followsTheLaunch(arguments: arguments) { return false }
        return hooksActive || isHarness(arguments: arguments)
    }

    /// The titles are asked for (`-PTDebugLaunchIntro YES`,
    /// `-PTDebugLaunchIntroAt <seconds>`).
    static func isForced(arguments: [String]) -> Bool {
        if followsTheLaunch(arguments: arguments) { return false }
        if let index = arguments.firstIndex(of: forceArgument), index + 1 < arguments.count {
            return ["YES", "1", "true"].contains(arguments[index + 1])
        }
        return freezeTime(arguments: arguments) != nil
    }

    /// `-PTDebugLaunchIntro launch`: the rule of a real launch (a still,
    /// `-PTDebugLaunchIntroAt`, then forces nothing).
    static func followsTheLaunch(arguments: [String]) -> Bool {
        guard let index = arguments.firstIndex(of: forceArgument), index + 1 < arguments.count else { return false }
        return arguments[index + 1] == "launch"
    }

    /// `-PTDebugLaunchIntroAt <seconds>`: the moment the titles stop at.
    static func freezeTime(arguments: [String]) -> TimeInterval? {
        guard let index = arguments.firstIndex(of: freezeArgument), index + 1 < arguments.count,
              let seconds = TimeInterval(arguments[index + 1]), seconds >= 0 else { return nil }
        return seconds
    }

    /// What a launch is about to show.
    struct Launch: Equatable {
        /// The setting.
        var isEnabled = true
        /// A UI test or debug-hook run (DEBUG builds only).
        var isHarness = false
        /// `-PTDebugLaunchIntro` (DEBUG builds only).
        var isForced = false
        /// Launched to open a link: the Top Shelf, another app, a kept
        /// link after « Qui regarde ? », `-PTDebugLaunchURL`.
        var opensLink = false
        /// The system brings a scene back (a user activity, restoration).
        var restoresState = false
        /// The launch asks something first: the Terms of Service, What's
        /// New, « Vos langues ». Never hidden or held back by the titles.
        var asksSomething = false
    }

    /// The rule. « Qui regarde ? » and a profile's code come before
    /// `SceneDelegate` asks (the titles then play once the profile is in).
    static func shouldPlay(_ launch: Launch) -> Bool {
        if launch.opensLink || launch.restoresState { return false }
        if launch.isForced { return true }
        if !launch.isEnabled || launch.isHarness { return false }
        return !launch.asksSomething
    }

    // MARK: - iPhone, iPad and Mac: in the first window

    /// What a window of the SwiftUI apps (iOS, macOS) knows as it comes up.
    /// The titles play in the content of the first window of a launch,
    /// never in a second one (⌘N, a Dock click, another iPad scene).
    struct Window: Equatable {
        var launch = Launch()
        /// The first window of this run of the app.
        var isFirst = true
        /// « Qui regarde ? » (and a profile's code) is on screen: the titles
        /// wait for the pick, then play over the content, from the picker.
        var asksProfile = false
    }

    /// The iPhone's / iPad's scene connection: a link (popcorntime://, a
    /// web link handed over as a user activity).
    static func opensLink(urls: Int, activities: [String]) -> Bool {
        return urls > 0 || activities.contains(NSUserActivityTypeBrowsingWeb)
    }

    /// The iPhone's / iPad's scene connection: a scene brought back
    /// (Handoff, Spotlight, a restored state). SwiftUI keeps a record of its
    /// own for every scene (`com.apple.SwiftUI.stateRestoration`): nothing
    /// the app shows comes back from it (no @SceneStorage), the window opens
    /// on Home as at a first launch — no scene brought back.
    static func restoresScene(activities: [String], restoration: String?) -> Bool {
        if activities.contains(where: { $0 != NSUserActivityTypeBrowsingWeb }) { return true }
        guard let restoration else { return false }
        return !restoration.hasPrefix("com.apple.SwiftUI.")
    }

    /// What the window does.
    enum Step: Equatable {
        /// The titles play now, over the window's content.
        case play
        /// Nothing yet: asked again once a profile is picked.
        case waitForProfile
        /// No titles for this launch.
        case none
    }

    /// The rule of `shouldPlay` for a window: not in a second window, never
    /// for a link or a scene brought back, never over « Qui regarde ? »
    /// (the titles wait for it when they could still play after it).
    static func step(_ window: Window) -> Step {
        guard window.isFirst else { return .none }
        if window.asksProfile {
            if window.launch.opensLink || window.launch.restoresState { return .none }
            // What the launch asks is asked once a profile is in.
            var after = window.launch
            after.asksSomething = false
            return shouldPlay(after) ? .waitForProfile : .none
        }
        return shouldPlay(window.launch) ? .play : .none
    }
}
