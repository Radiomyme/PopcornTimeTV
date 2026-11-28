import Foundation

/// One Play/Pause toggle per press for the tvOS VLC player.
///
/// A single press of the Siri Remote's Play/Pause button reached the player
/// twice: `pressesBegan` (the press going down) paused VLC, and a storyboard
/// tap gesture on the same button (the press coming up, a few milliseconds
/// later) resumed it. VLC never stayed paused, and a pause followed by a
/// resume that close together upsets VLCKit 4's clock on a heavy stream: the
/// sound plays on, the picture jumps to catch up, and the subtitles rush by.
/// The gesture is gone, and the player swallows the whole press (began,
/// ended, cancelled). This gate is a second guard on the user's presses only
/// (`remotePlayPause`): a toggle within `window` of the one before is the
/// same press delivered twice by another path, such as a remote command.
/// The repeat measured was 4–10 ms after the press; a deliberate second
/// press comes later than `window`.
struct VLCPlayPauseGate {
    /// Two toggles closer than this are one press.
    static let window: TimeInterval = 0.2

    private var lastAccepted: TimeInterval?

    /// True when a toggle at `now` (seconds, any monotonic clock) is a new
    /// press; false for a repeat of the press just handled.
    mutating func accepts(now: TimeInterval) -> Bool {
        if let last = lastAccepted, now >= last, now - last < Self.window { return false }
        lastAccepted = now
        return true
    }
}
