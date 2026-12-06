import Foundation

// The Mac VLC player's pure rules (no AppKit, no VLCKit): unit-tested in
// PopcornTimeTests (MacVLCPlaybackRulesTests).

// MARK: - Media options

/// What every VLC start on the Mac gets, as the Apple TV's
/// (`PCTPlayerViewController.vlcTuningOptions`): 5 s of caching over the
/// torrent's local HTTP server, which serves a file still downloading in
/// bursts (VLC's default is 1 s), and no frame dropping while the decoder is
/// VideoToolbox.
enum MacVLCTuning {
    /// Caching, in milliseconds (`VLCMedia.addOptions`).
    static let caching: [String: Int] = [
        "network-caching": 5000,
        "file-caching": 5000,
        "live-caching": 5000,
    ]
    /// Frame dropping off, as on the Apple TV — with the hardware decoder
    /// only: a software decoder that falls behind must be allowed to drop.
    static let hardwareFrameOptions: [String: Int] = [
        "drop-late-frames": 0,
        "skip-frames": 0,
    ]
    /// Software decoding. `hw-dec` is the switch VLC 4 reads (per input) to
    /// create a decoder device at all: without one its VideoToolbox decoder
    /// does not open. `avcodec-hw` alone only concerns libavcodec's own
    /// accelerations, never the VideoToolbox decoder module.
    static let softwareDecodingOptions = [":no-hw-dec", ":avcodec-hw=none"]

    /// The dictionary options of one start.
    static func dictionaryOptions(softwareDecoding: Bool) -> [String: Int] {
        softwareDecoding ? caching : caching.merging(hardwareFrameOptions) { current, _ in current }
    }

    /// The string options of one start (after the stream's own).
    static func stringOptions(softwareDecoding: Bool) -> [String] {
        softwareDecoding ? softwareDecodingOptions : []
    }
}

// MARK: - Hardware decoding, and its guard

/// Hardware (VideoToolbox) decoding by default. VLC's AVSampleBufferDisplayLayer
/// output, which goes first, shows every hardware frame, 10-bit HDR included;
/// it only refuses 360° projections, which then go to VLC's OpenGL output —
/// and that one aborts the app on 10-bit hardware frames. A 360° file is
/// remembered as soon as VLC reports its projection, and a hardware start the
/// app did not survive (no picture shown, no close) sends its file to
/// software decoding from the next start on: the crash, if any, never
/// happens twice. Keyed by file name; the last `limit` files are kept.
struct MacVLCDecodeGuard {
    static let softwareFilesKey = "MacVLC.SoftwareDecodingFiles"
    static let pendingStartKey = "MacVLC.PendingHardwareStart"
    static let limit = 20

    enum Decoding: Equatable {
        case hardware
        case software
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The files played in software, oldest first.
    var softwareFiles: [String] {
        defaults.stringArray(forKey: Self.softwareFilesKey) ?? []
    }

    /// A start of `file`: how VLC decodes it. A hardware start stays
    /// pending until `startSucceeded()` or `startEnded()`.
    func decoding(forStartOf file: String) -> Decoding {
        // The previous hardware start never got to a picture nor to a close:
        // the app died there.
        if let crashed = defaults.string(forKey: Self.pendingStartKey) {
            defaults.removeObject(forKey: Self.pendingStartKey)
            rememberSoftware(crashed)
        }
        if softwareFiles.contains(file) { return .software }
        defaults.set(file, forKey: Self.pendingStartKey)
        return .hardware
    }

    /// The start showed pictures: hardware decoding works for this file.
    func startSucceeded() {
        defaults.removeObject(forKey: Self.pendingStartKey)
    }

    /// The player closed: whatever the start did, the app survived it.
    func startEnded() {
        defaults.removeObject(forKey: Self.pendingStartKey)
    }

    /// `file` is played in software from now on.
    func rememberSoftware(_ file: String) {
        var files = softwareFiles.filter { $0 != file }
        files.append(file)
        if files.count > Self.limit { files.removeFirst(files.count - Self.limit) }
        defaults.set(files, forKey: Self.softwareFilesKey)
    }
}

// MARK: - Delays

/// Subtitle and audio delays of the VLC menus. Subtitles move by half a
/// second, as in the other players' subtitle menus; sound by a tenth, as a
/// lip-sync offset is usually a fraction of a second.
enum MacVLCDelay {
    static let subtitleStep: Double = 0.5
    static let audioStep: Double = 0.1
    /// The Apple TV's range (−60…+60 s).
    static let limit: Double = 60

    /// `value` moved by `step`, kept to tenths (no 0.30000000000000004) and
    /// within ±`limit`.
    static func stepped(_ value: Double, by step: Double) -> Double {
        let next = ((value + step) * 10).rounded() / 10
        return min(max(next, -limit), limit)
    }

    /// VLCKit's delays are in microseconds.
    static func microseconds(_ seconds: Double) -> Int {
        Int((seconds * 1_000_000).rounded())
    }
}

// MARK: - Controls

/// When the controls over the picture go away: 3 s after the last mouse
/// move or key press while the film plays — never while it is paused, while
/// the pointer is on the controls, during a drag or while a resume is on its
/// way.
struct MacVLCControlsIdle {
    static let delay: TimeInterval = 3

    private(set) var lastActivity: TimeInterval

    init(now: TimeInterval) {
        lastActivity = now
    }

    mutating func noteActivity(now: TimeInterval) {
        lastActivity = now
    }

    func shouldHide(now: TimeInterval, isPlaying: Bool, isPointerOnControls: Bool, isInteracting: Bool) -> Bool {
        isPlaying && !isPointerOnControls && !isInteracting && now - lastActivity >= Self.delay
    }

    /// How long until the controls may hide (0: now).
    func remaining(now: TimeInterval) -> TimeInterval {
        max(0, Self.delay - (now - lastActivity))
    }
}

// MARK: - Now Playing

/// The system's Now Playing extrapolates the elapsed time from the last one
/// published and the rate: it is published again only when something it
/// shows changed, or when the playhead drifted from its extrapolation (a
/// seek, a stall).
struct MacVLCNowPlayingSnapshot: Equatable {
    var title: String
    var duration: Double
    var elapsed: Double
    var rate: Double
    /// When `elapsed` was published (a monotonic clock, seconds).
    var publishedAt: TimeInterval

    static let driftTolerance: Double = 1.5

    func expectedElapsed(at now: TimeInterval) -> Double {
        elapsed + rate * max(0, now - publishedAt)
    }

    /// Whether `next` (its `publishedAt` = now) must be published.
    func needsUpdate(to next: MacVLCNowPlayingSnapshot) -> Bool {
        if title != next.title || rate != next.rate || abs(duration - next.duration) >= 1 { return true }
        return abs(expectedElapsed(at: next.publishedAt) - next.elapsed) > Self.driftTolerance
    }
}
