

import Foundation
import AppKit
import SwiftUI
import PopcornKit
import VLCKit

/// Native macOS app entry point. Shares the whole core with iOS/tvOS —
/// PopcornKit (catalog, torrents metadata, subtitles), PopcornTorrent (SPM,
/// libtorrent built natively for macOS) and the MKV→fMP4/HLS remux engine —
/// but presents a real Mac UI (NavigationSplitView) and plays through AVKit's
/// `AVPlayerView`, so Dolby Atmos content is spatialized by macOS itself
/// (built-in speakers / AirPods) instead of being stereo-downmixed like the
/// iOS-app-on-Mac build.
///
/// Two `App`s with the same scenes: the window's restoration is turned off
/// in the scene on macOS 15 and later (`restorationBehavior`, which a
/// scene builder cannot apply under `if #available` with an `else`); on
/// macOS 14 the window itself is not restorable (`MacWindowReader`).
@main
enum PopcornTimeMacMain {
    static func main() {
        if #available(macOS 15.0, *) {
            PopcornTimeMacApp.main()
        } else {
            PopcornTimeMacApp14.main()
        }
    }
}

/// macOS 15 and later.
@available(macOS 15.0, *)
struct PopcornTimeMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    init() { MacAppLaunch.prepare() }

    var body: some Scene {
        // A window state macOS kept from a run that was killed (a crash, a
        // forced quit) made the app start with no window at all: none is
        // saved any more. The window opens at its default size and place.
        MacMainWindowScene()
            .restorationBehavior(.disabled)
        MacSecondaryScenes()
    }
}

/// macOS 14: the same scenes; `MacWindowReader` makes the window not
/// restorable.
struct PopcornTimeMacApp14: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate

    init() { MacAppLaunch.prepare() }

    var body: some Scene {
        MacMainWindowScene()
        MacSecondaryScenes()
    }
}

/// What the app does before its first scene.
enum MacAppLaunch {
    static func prepare() {
        // The offline downloads' folder is the app's own (Application
        // Support), before anything asks the download manager: its default
        // is the user's ~/Documents/Downloads.
        DownloadsLocation.install()
        #if DEBUG
        // `-PTDebugDownloadFixtures`: made-up downloads, before the manager loads.
        DownloadsDebug.prepareAtLaunch()
        #endif
        // The progress saved as they go, the ones running at the last quit
        // resumed, the folders nothing owns removed.
        DownloadsStore.shared.start()
        // The torrent lists favour releases in the preferred audio language:
        // PopcornKit reads the setting through the app's language names.
        PlaybackLanguagePreferences.installReleaseLanguageResolver()
        // A retired « Highest » / « Lowest » quality setting becomes Best
        // Picture / Quick Start before Settings or a page reads it.
        AutomaticQualityChoice.migrateRetiredChoices()
        // The profiles' tastes keep a position saved again in memory a
        // while: written when the app goes behind another and when it quits.
        ProfileTaste.flushes(on: [NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification])
        MacAppLaunch.relocksParentProfile()
        // GCDWebServer (torrent streaming + remux HLS servers): quiet about
        // the players' cancelled requests. First: -PTDebugHTTPTrace replaces it.
        GCDWebServerLogging.configure()
        #if DEBUG
        // Bounded-storage verification runs: the loopback-only torrent
        // session and the download directory, before anything uses them.
        BoundedStorageDebugHooks.prepareAtLaunch()
        MacKeyWindowTrace.installIfRequested()
        SourceChoiceDebug.seedIfAsked()
        // A verification run's log goes to a file and the run is often
        // ended by a signal: every line is written as it is printed.
        if MacDebugHooks.isActive {
            setlinebuf(stdout)
            MacDebugHooks.noteLaunch()
        }
        #endif
        // VLCKit 4 delivers player callbacks on a background queue by default;
        // restore main-thread delivery before any player exists (same rationale
        // as the iOS/tvOS apps).
        VLCLibrary.sharedEventsConfiguration = VLCEventsLegacyConfiguration()

        // Pre-warm the provider chain (same as the iOS app).
        _ = MediaProviders.shared
        // A profile picked (« Who's Watching? », the app menu) gets its own
        // Trakt account's lists; the launch's sync runs once the question
        // is answered (`ProfileGate`, `TraktManager.syncAtLaunch`).
        TraktManager.shared.followActiveProfile()
        // A stream on a hotspot or in Low Data Mode asks first: the path is
        // known before the first Play (`meteredNetworkQuestion`).
        NetworkPathObserver.shared.start()
        // Reclaim torrent partials + orphaned remux output from previous
        // sessions/crashes, in the app's streams folder
        // (`StreamStorageLocation`).
        #if DEBUG
        // Not in a snapshot run (-PTDebugSection, -PTDebugTour…): it plays
        // nothing, and the streams folder is shared with any other copy of
        // the app with this bundle identifier — one that is streaming would
        // lose its file. (The bounded-storage runs do play: they purge as
        // usual.)
        if MacDebugHooks.isActive && !BoundedStorageDebugHooks.isActive { return }
        // Nor in a run that streams into its own `-PTDebugDownloadDir`.
        if BoundedStorageDebugHooks.leavesTemporaryFolderAlone { return }
        #endif
        purgeOrphanTorrentDownloads()
        // What 5.6.4 and earlier left in the shared $TMPDIR.
        sweepLegacyStreamFolders()
    }

    /// Manage Profiles asks a parent's PIN again once the Mac is left — the
    /// Apple TV's and the iPhone's rule at their Home Screen: the app hidden
    /// (⌘H), the screen asleep or locked, the Mac asleep, another user's
    /// session, or the app back after ten minutes behind other apps. Not
    /// at every click into another app. A relaunch forgets it anyway.
    static func relocksParentProfile() {
        let profiles = ProfileManager.shared
        profiles.forgetsUnlock(on: [NSApplication.didHideNotification])
        profiles.forgetsUnlock(on: [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                                    NSWorkspace.sessionDidResignActiveNotification],
                               center: NSWorkspace.shared.notificationCenter)
        profiles.forgetsUnlock(on: [Notification.Name("com.apple.screenIsLocked")], center: DistributedNotificationCenter.default())
        profiles.forgetsUnlock(afterAway: 10 * 60, away: NSApplication.didResignActiveNotification,
                               back: NSApplication.didBecomeActiveNotification)
    }
}

/// The app's window: the sidebar, the sections and the pages.
struct MacMainWindowScene: Scene {
    var body: some Scene {
        // Named, so that the safety net (`MacWindowNet`) can open one.
        WindowGroup(id: MacWindowNet.mainWindowID) {
            // popcorntime:// URLs — the links to a title, a section, a
            // search, and Trakt's sign-in redirect — are the window's
            // (`MacRootView.onOpenURL`; while « Who's Watching? » asks, the
            // gate holds them for after the pick).
            ProfileGate { MacRootView() }
                // The opening titles over the first window of a launch
                // (`LaunchIntroOverlay`).
                .launchIntro()
                // The AppKit window, as soon as there is one, whatever the
                // gate shows (`MacWindowReader`): the launch question's
                // window is the app's main window too, and the safety net
                // must not open a second one behind it.
                .background(MacWindowReader())
                // A link goes to a window that is open, not to a new one —
                // also while it asks « Who's Watching? ».
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .preferredColorScheme(.dark)
                .frame(minWidth: 1000, minHeight: 640)
        }
        // Not restored any more: a new window opens at this size, centred.
        .defaultSize(width: 1280, height: 800)
        .windowStyle(.automatic)
        .commands {
            // View › Show / Hide Sidebar, then the app's own menus.
            SidebarCommands()
            MacGoCommands()
            MacPlaybackCommands()
            MacProfileCommands()
        }
    }
}

/// The Settings and the release notes' window.
struct MacSecondaryScenes: Scene {
    var body: some Scene {
        Settings {
            // Dark as the app's window: not a light panel beside it.
            // Made again for another profile: its language preferences.
            ProfileScoped { MacSettingsView() }
                .preferredColorScheme(.dark)
        }

        // The release notes again (they show once at launch, in a sheet):
        // Popcorn Time › What's New… and Settings › About.
        Window("What's New", id: MacWhatsNewWindow.id) {
            MacWhatsNewWindow()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appInfo) {
                MacWhatsNewCommand()
            }
        }
    }
}

/// Content of the "What's New" window; Continue closes it.
struct MacWhatsNewWindow: View {
    static let id = "whatsnew"
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        WhatsNewView { dismissWindow(id: Self.id) }
    }
}

/// Popcorn Time › What's New…
private struct MacWhatsNewCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // The menus exist with no window open: the safety net opens the
        // app's window with this action (`MacWindowNet`).
        let _ = MacWindowNet.keep(openWindow)
        Button("What's New…") { openWindow(id: MacWhatsNewWindow.id) }
    }
}

// MARK: - A window, always

/// The app never stays open with no window of its own after a launch: if
/// none is there a moment after the launch (a window state macOS restored
/// from a killed run did that), one is opened; and a click on the Dock icon
/// with no window open opens one.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // The opening titles: the launch's event is the one being handled
        // now (a popcorntime:// link, a file, or a plain launch); the first
        // window, made just before, waits for it in the titles' black.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isDefault = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        let opensLink = (event?.eventClass == 0x4755_524C && event?.eventID == 0x4755_524C)     // 'GURL'
            || (event?.eventClass == 0x6165_7674 && event?.eventID == 0x6F64_6F63)              // 'aevt' 'odoc'
        LaunchIntroLaunchFacts.opensLink = opensLink
        LaunchIntroLaunchFacts.restoresState = !isDefault && !opensLink
        print("[LaunchIntro] launch: link \(opensLink), default \(isDefault), event "
              + (event.map { String(format: "%08x/%08x", $0.eventClass, $0.eventID) } ?? "none"))
        LaunchIntroCoordinator.shared.launchFactsKnown()
        MacWindowNet.checkAfterLaunch()
        #if DEBUG
        MacWindowNet.runDebugCheck()
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A window kept in the Dock is brought back by the system (true).
        guard !MacWindowNet.hasMainWindow else { return true }
        MacWindowNet.openMainWindow(reason: "reopen")
        return false
    }

    /// ⌘Q, a logout or a restart during playback: the players save their
    /// position and stop their stream (SwiftUI's `onDisappear` does not run
    /// when the app quits), and the app waits a moment for its files to go.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MacPlaybackLifecycle.shared.applicationShouldTerminate(sender)
    }
}

/// The app's main windows (those the main scene's content is drawn in:
/// `MacRootView`, or « Who's Watching? » before it) and how to open
/// one when there is none.
@MainActor
enum MacWindowNet {
    static let mainWindowID = "main"

    /// The windows the main scene's content has been put in (`MacWindowReader`).
    private static let windows = NSHashTable<NSWindow>.weakObjects()
    /// The scenes' window opener, kept from the menus (which exist with no
    /// window open).
    private static var openWindow: OpenWindowAction?

    static func keep(_ action: OpenWindowAction) {
        openWindow = action
    }

    static func register(_ window: NSWindow) {
        if !windows.contains(window) {
            // Closed, it no longer counts — even while the app is hidden.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                   queue: .main) { [weak window] _ in
                MainActor.assumeIsolated { if let window { windows.remove(window) } }
            }
        }
        windows.add(window)
        #if DEBUG
        debugWindowRegistered(window)
        #endif
    }

    /// A main window is open: on screen, in the Dock, or not closed in an
    /// app that is hidden (⌘H, a login item opened hidden: its windows are
    /// not visible, yet they are there — a second one must not open).
    static var hasMainWindow: Bool {
        windows.allObjects.contains(where: isOpen)
    }

    static var mainWindowCount: Int {
        windows.allObjects.filter(isOpen).count
    }

    private static func isOpen(_ window: NSWindow) -> Bool {
        window.isVisible || window.isMiniaturized || NSApp.isHidden
    }

    /// One second after the launch, then half a second later (a slow
    /// launch may still be opening its window): no main window at either
    /// look, one is opened.
    static func checkAfterLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard !hasMainWindow else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard !hasMainWindow else { return }
                openMainWindow(reason: "launch")
            }
        }
    }

    static func openMainWindow(reason: String) {
        if let openWindow {
            openWindow(id: mainWindowID)
            log("no window (\(reason)): opened one with the scene's opener")
        } else if let item = newWindowMenuItem, let menu = item.menu {
            // File › New Window, as a click.
            menu.performActionForItem(at: menu.index(of: item))
            log("no window (\(reason)): opened one with File › New Window")
        } else {
            log("no window (\(reason)): nothing can open one")
        }
    }

    /// File › New Window (⌘N), whatever the menu's language.
    private static var newWindowMenuItem: NSMenuItem? {
        guard let items = NSApp.mainMenu?.items else { return nil }
        for menu in items.compactMap(\.submenu) {
            if let item = menu.items.first(where: { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == .command }) {
                return item
            }
        }
        return nil
    }

    private static func log(_ text: String) {
        #if DEBUG
        print("[WindowNet] \(text)")
        #endif
    }
}

#if DEBUG
/// `-PTDebugWindowNet <launch|reopen>` (with a `-PTDebug…` argument of
/// MacDebugHooks', e.g. `-PTDebugSnapshot`, so that the run is a
/// verification run): proves the safety net in process.
/// - `launch`: the first main window is closed as soon as it is on screen
///   (the app is then as a launch with no window leaves it); the net must
///   open one. At 4 s the run says how many main windows there are, writes
///   `windownet-launch.png` beside `-PTDebugSnapshot`'s file and quits.
/// - `reopen`: at 3 s every main window is closed; 1.5 s later the run says
///   how many there are (none: a window the user closes stays closed), then
///   sends the app the Apple event a click on its Dock icon sends
///   (`kAEReopenApplication`); 2 s later it says how many there are, writes
///   `windownet-reopen.png` and quits.
/// - `hidden`: the app hides itself at once (as ⌘H in its first second, or
///   a login item opened hidden); at 4 s the run says how many main windows
///   are registered and open (one: the net must not have opened a second),
///   then quits.
/// Each main window's `isRestorable` is logged when it opens.
extension MacWindowNet {
    private static var debugMode: String? {
        guard MacDebugHooks.isActive else { return nil }
        return UserDefaults.standard.string(forKey: "PTDebugWindowNet")?.lowercased()
    }

    private static var debugClosedLaunchWindow = false

    static func debugWindowRegistered(_ window: NSWindow) {
        guard MacDebugHooks.isActive else { return }
        print("[WindowNet] main window #\(window.windowNumber) \(window.identifier?.rawValue ?? "-"): isRestorable \(window.isRestorable)"
              + " · background \(window.backgroundColor.usingColorSpace(.sRGB).map { String(format: "%.3f %.3f %.3f", $0.redComponent, $0.greenComponent, $0.blueComponent) } ?? "?")"
              + " · main windows \(mainWindowCount)")
        if debugMode == "launch", !debugClosedLaunchWindow {
            debugClosedLaunchWindow = true
            DispatchQueue.main.async {
                window.close()
                print("[WindowNet] debug: the launch window is closed · main windows \(mainWindowCount)")
            }
        }
    }

    static func runDebugCheck() {
        guard let mode = debugMode else { return }
        let directory = UserDefaults.standard.string(forKey: "PTDebugSnapshot")
            .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        if mode == "hidden" {
            NSApp.hide(nil)
            print("[WindowNet] debug hidden: the app hides itself at launch")
        }
        Task { @MainActor in
            switch mode {
            case "hidden":
                try? await Task.sleep(for: .seconds(4))
                print("[WindowNet] debug hidden: app hidden \(NSApp.isHidden) · main windows \(mainWindowCount) "
                      + "(registered \(windows.allObjects.count)) at 4 s")
            case "launch":
                try? await Task.sleep(for: .seconds(4))
                print("[WindowNet] debug launch: main windows \(mainWindowCount) at 4 s")
                await debugSnapshot("windownet-launch", in: directory)
            case "reopen":
                try? await Task.sleep(for: .seconds(3))
                print("[WindowNet] debug reopen: main windows \(mainWindowCount) before closing")
                for window in windows.allObjects where window.isVisible { window.close() }
                try? await Task.sleep(for: .seconds(1.5))
                print("[WindowNet] debug reopen: main windows \(mainWindowCount) 1.5 s after closing them")
                let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(0x6165_7674),     // 'aevt'
                                                    eventID: AEEventID(0x7261_7070),          // 'rapp'
                                                    targetDescriptor: .currentProcess(),
                                                    returnID: AEReturnID(kAutoGenerateReturnID),
                                                    transactionID: AETransactionID(kAnyTransactionID))
                do {
                    _ = try reopen.sendEvent(options: [.noReply], timeout: 5)
                    print("[WindowNet] debug reopen: reopen Apple event sent")
                } catch {
                    print("[WindowNet] debug reopen: the Apple event failed: \(error)")
                }
                try? await Task.sleep(for: .seconds(2))
                print("[WindowNet] debug reopen: main windows \(mainWindowCount) 2 s after the reopen event")
                await debugSnapshot("windownet-reopen", in: directory)
            default:
                print("[WindowNet] debug: unknown mode \(mode)")
                return
            }
            try? await Task.sleep(for: .seconds(0.5))
            NSApp.terminate(nil)
        }
    }

    private static func debugSnapshot(_ name: String, in directory: URL?) async {
        guard let directory, let window = windows.allObjects.first(where: \.isVisible) else {
            print("[WindowNet] debug: no snapshot (\(directory == nil ? "no -PTDebugSnapshot" : "no main window"))")
            return
        }
        let url = directory.appendingPathComponent(name + ".png")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let image = MacFirstPaintProbe.windowServerImage(of: window), image.width > 1,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? data.write(to: url)) != nil else {
            print("[WindowNet] debug: no snapshot (the window server gave no image)")
            return
        }
        print("[WindowNet] debug: snapshot \(image.width)×\(image.height) → \(url.path)")
    }
}

/// `-PTDebugKeyWindowTrace YES`: every `-[NSWindow makeKeyWindow]` sent to a
/// window that cannot become key (AppKit then logs "Warning: -[NSWindow
/// makeKeyWindow] called on … which returned NO from canBecomeKeyWindow")
/// prints the window and the call stack, to tell our calls from AppKit's.
enum MacKeyWindowTrace {
    static func installIfRequested() {
        guard UserDefaults.standard.bool(forKey: "PTDebugKeyWindowTrace"),
              let method = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.makeKey)) else { return }
        typealias MakeKey = @convention(c) (NSWindow, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: MakeKey.self)
        let selector = #selector(NSWindow.makeKey)
        let replacement: @convention(block) (NSWindow) -> Void = { window in
            if !window.canBecomeKey {
                let parent = window.parent.map { "\(type(of: $0)) #\($0.windowNumber)" } ?? "none"
                print("[KeyTrace] makeKeyWindow on \(type(of: window)) #\(window.windowNumber) frame \(NSStringFromRect(window.frame)) "
                      + "parent \(parent) sheet \(window.isSheet) key now: \(NSApp.keyWindow.map { "\(type(of: $0)) #\($0.windowNumber)" } ?? "none")")
                print(Thread.callStackSymbols.prefix(28).map { "[KeyTrace]   " + $0 }.joined(separator: "\n"))
            }
            original(window, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        print("[KeyTrace] on")
    }
}
#endif
