import Foundation

// The Mac player's small rules (pure — the unit tests check them): the
// guard against App Nap and idle sleep while a stream lives, when the Now
// Playing info is written again, the ±10 s skips, and when the buttons over
// a full-screen video hide and which keys they answer.

/// What the app holds while a stream lives (`MacPlaybackLifecycle`): from
/// the moment it starts loading until its player closes, App Nap never
/// slows the torrent, the remux or the stall rules; while the stream loads
/// or plays, the Mac does not go to sleep on its own either. A player the
/// user paused lets it sleep again (its position is saved at the pause and
/// when the Mac goes to sleep). The display is AVPlayer's
/// (`preventsDisplaySleepDuringVideoPlayback`) or the VLC player's own.
enum StreamSleepGuard: Equatable {
    /// No App Nap; the Mac may idle-sleep.
    case preventsAppNap
    /// No App Nap, and no idle sleep of the Mac.
    case keepsSystemAwake

    /// `awake`: each live player's wish (loading, or playback wanted). nil
    /// when no stream lives: nothing is held.
    static func mode(awake: [Bool]) -> StreamSleepGuard? {
        guard !awake.isEmpty else { return nil }
        return awake.contains(true) ? .keepsSystemAwake : .preventsAppNap
    }

    /// The `ProcessInfo` activity options of a mode. `.userInitiated`
    /// already includes `.idleSystemSleepDisabled`; never
    /// `.idleDisplaySleepDisabled` (a paused film or a loading screen lets
    /// the display sleep).
    var activityOptions: ProcessInfo.ActivityOptions {
        switch self {
        case .preventsAppNap: return .userInitiatedAllowingIdleSystemSleep
        case .keepsSystemAwake: return [.userInitiated, .idleSystemSleepDisabled]
        }
    }
}

/// Whether the Now Playing info (Control Center, the media keys, AirPods)
/// must be written again: the system runs the elapsed time on from the last
/// write at the rate given, so only a change of rate or length, or a time
/// that left that course (a seek, a stall), needs a new write — not every
/// tick.
struct NowPlayingRefresh {
    /// How far the real time may be from the system's own count.
    static let driftTolerance: Double = 1.0

    private var last: (elapsed: Double, rate: Float, duration: Double?, at: TimeInterval)?

    init() {}

    /// The player's state `now` (a monotonic clock, s). True when it must be
    /// written; the write is then counted as done.
    mutating func needsWrite(elapsed: Double, rate: Float, duration: Double?, now: TimeInterval) -> Bool {
        if let last, rate == last.rate, duration == last.duration,
           abs(last.elapsed + Double(last.rate) * max(0, now - last.at) - elapsed) <= Self.driftTolerance {
            // Within the course: the last write stays the system's reference.
            return false
        }
        last = (elapsed, rate, duration, now)
        return true
    }

    /// The next write is due whatever happened (a new item, new artwork).
    mutating func reset() {
        last = nil
    }
}

/// The ±10 s skips of the Playback menu (← →) and of the media keys.
enum PlayerSkip {
    /// What the seek may land away from the target, each side (seconds): a
    /// keyframe near it instead of a decode from the keyframe before it —
    /// the speed of AVKit's own skips on a big 4K remux, whose keyframes
    /// are seconds apart. The resume, the markers and the bounded-storage
    /// limits keep their exact seeks.
    static let toleranceSeconds: Double = 1

    /// Where a skip of `seconds` from `now` goes: never before 0, never
    /// past the last second of a known `duration`. nil when `now` is not
    /// known.
    static func target(from now: Double, by seconds: Double, duration: Double?) -> Double? {
        guard now.isFinite else { return nil }
        var target = max(0, now + seconds)
        if let duration, duration.isFinite, duration > 0 { target = min(target, max(0, duration - 1)) }
        return target
    }
}

/// The buttons over a video in AVKit's full screen (the close button, the
/// subtitle menu): shown when the pointer moves, hidden a few seconds after
/// it stops, as AVKit's own controls are. Fed with the pointer's position
/// a few times a second.
struct PointerIdleWatch {
    /// How long the buttons stay after the pointer's last move.
    static let visibleSeconds: TimeInterval = 3

    private var lastLocation: CGPoint?
    private var movedAt: TimeInterval?

    init() {}

    /// The pointer is at `location` at `now` (a monotonic clock, s): whether
    /// the buttons show. The first sample shows them (the full screen just began).
    mutating func note(_ location: CGPoint, now: TimeInterval) -> Bool {
        if location != lastLocation {
            lastLocation = location
            movedAt = now
        }
        guard let movedAt else { return false }
        return now - movedAt < Self.visibleSeconds
    }
}

/// The keys the player's own buttons answer over a video in AVKit's full
/// screen, where AVKit's window has the keyboard (the buttons' panel never
/// takes it): Return and Escape for the next episode's card and its
/// « Choose Version » list, as in the window, and F for the full screen
/// itself (the Playback menu's key; the menu's bare keys follow the
/// sheet's window, which is not the key one there). Any other key — Space,
/// the arrows, a ⌘ shortcut — is AVKit's or the menus'.
enum FullScreenKey: Equatable {
    case returnKey
    case escape
    case toggleFullScreen

    /// nil: not one of these (or with ⌘, ⌃, ⌥ or ⇧ held).
    init?(keyCode: UInt16, characters: String?, hasModifiers: Bool) {
        guard !hasModifiers else { return nil }
        switch keyCode {
        case 36, 76: self = .returnKey      // Return, the keypad's Enter
        case 53: self = .escape
        default:
            guard characters?.lowercased() == "f" else { return nil }
            self = .toggleFullScreen
        }
    }
}
