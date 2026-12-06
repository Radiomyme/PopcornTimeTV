//
//  MacVLCPlaybackRulesTests.swift
//  PopcornTimeTests
//
//  The Mac VLC player's rules: VideoToolbox decoding with a guard against a start the app
//  does not survive, the Apple TV's caching on every start, the delays of its menus, controls
//  that hide while the film plays, and a Now Playing published only when it changed.
//

import XCTest
import Foundation

final class MacVLCPlaybackRulesTests: CheckedTestCase {

    private func freshDefaults() -> UserDefaults {
        let name = "MacVLCPlaybackRulesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - Options

    func testEveryStartGetsTheAppleTVCaching() {
        for software in [false, true] {
            let options = MacVLCTuning.dictionaryOptions(softwareDecoding: software)
            check(options["network-caching"] == 5000 && options["file-caching"] == 5000 && options["live-caching"] == 5000,
                  "5 s of caching (software: \(software))", "\(options)")
        }
    }

    func testHardwareDecodingKeepsEveryFrameAndSoftwareMayDrop() {
        let hardware = MacVLCTuning.dictionaryOptions(softwareDecoding: false)
        check(hardware["drop-late-frames"] == 0 && hardware["skip-frames"] == 0, "VideoToolbox: no frame dropped, as on the Apple TV")
        check(MacVLCTuning.stringOptions(softwareDecoding: false).isEmpty, "VideoToolbox: no decoding option")
        let software = MacVLCTuning.dictionaryOptions(softwareDecoding: true)
        check(software["drop-late-frames"] == nil && software["skip-frames"] == nil, "software: VLC may drop late frames")
        check(MacVLCTuning.stringOptions(softwareDecoding: true).contains(":no-hw-dec"),
              "software: the decoder device is off (the switch VLC 4's VideoToolbox decoder depends on)")
    }

    // MARK: - Decode guard

    func testHardwareByDefaultAndAStartThatShowsPicturesIsForgotten() {
        let guardian = MacVLCDecodeGuard(defaults: freshDefaults())
        check(guardian.decoding(forStartOf: "Film.mkv") == .hardware, "a file: VideoToolbox")
        guardian.startSucceeded()
        check(guardian.decoding(forStartOf: "Film.mkv") == .hardware, "pictures shown: VideoToolbox again")
        guardian.startEnded()
        check(guardian.softwareFiles.isEmpty, "nothing remembered")
    }

    func testAStartTheAppDidNotSurviveGoesToSoftware() {
        let defaults = freshDefaults()
        let guardian = MacVLCDecodeGuard(defaults: defaults)
        check(guardian.decoding(forStartOf: "360.mkv") == .hardware, "first start: VideoToolbox")
        // The app dies here: no picture, no close. Next launch:
        let next = MacVLCDecodeGuard(defaults: defaults)
        check(next.decoding(forStartOf: "Other.mkv") == .hardware, "another file: still VideoToolbox")
        next.startSucceeded()
        check(next.decoding(forStartOf: "360.mkv") == .software, "the file of the crashed start: software")
        next.startEnded()
        check(next.decoding(forStartOf: "360.mkv") == .software, "and it stays so")
    }

    func testAClosedStartIsNoCrash() {
        let defaults = freshDefaults()
        let guardian = MacVLCDecodeGuard(defaults: defaults)
        _ = guardian.decoding(forStartOf: "Slow.mkv")
        guardian.startEnded() // closed while it loaded
        check(MacVLCDecodeGuard(defaults: defaults).decoding(forStartOf: "Slow.mkv") == .hardware,
              "closed before its first picture: VideoToolbox next time")
    }

    func testA360VideoIsRememberedAndTheListIsBounded() {
        let guardian = MacVLCDecodeGuard(defaults: freshDefaults())
        guardian.rememberSoftware("360.mkv")
        guardian.rememberSoftware("360.mkv")
        check(guardian.softwareFiles == ["360.mkv"], "once")
        for index in 0..<(MacVLCDecodeGuard.limit + 5) { guardian.rememberSoftware("f\(index)") }
        check(guardian.softwareFiles.count == MacVLCDecodeGuard.limit, "the last \(MacVLCDecodeGuard.limit) files")
        check(!guardian.softwareFiles.contains("360.mkv") && guardian.softwareFiles.last == "f\(MacVLCDecodeGuard.limit + 4)",
              "the oldest goes first")
    }

    // MARK: - Delays

    func testDelaysStepInTenthsWithinTheAppleTVRange() {
        var value = 0.0
        for _ in 0..<3 { value = MacVLCDelay.stepped(value, by: MacVLCDelay.audioStep) }
        check(value == 0.3, "three tenths are 0.3, not 0.30000000000000004", "\(value)")
        value = MacVLCDelay.stepped(value, by: -MacVLCDelay.subtitleStep)
        check(value == -0.2, "then half a second earlier", "\(value)")
        check(MacVLCDelay.stepped(59.8, by: 0.5) == 60, "never past +60 s")
        check(MacVLCDelay.stepped(-59.9, by: -0.5) == -60, "never past −60 s")
        check(MacVLCDelay.microseconds(-0.2) == -200_000, "VLCKit's microseconds")
    }

    // MARK: - Controls

    func testControlsHideThreeSecondsAfterTheLastMoveOnlyWhilePlaying() {
        var idle = MacVLCControlsIdle(now: 100)
        check(!idle.shouldHide(now: 102.9, isPlaying: true, isPointerOnControls: false, isInteracting: false), "2.9 s: still up")
        check(idle.shouldHide(now: 103, isPlaying: true, isPointerOnControls: false, isInteracting: false), "3 s: they go")
        check(!idle.shouldHide(now: 200, isPlaying: false, isPointerOnControls: false, isInteracting: false), "paused: never")
        check(!idle.shouldHide(now: 200, isPlaying: true, isPointerOnControls: true, isInteracting: false), "pointer on them: never")
        check(!idle.shouldHide(now: 200, isPlaying: true, isPointerOnControls: false, isInteracting: true), "dragging: never")
        idle.noteActivity(now: 102)
        check(!idle.shouldHide(now: 104, isPlaying: true, isPointerOnControls: false, isInteracting: false), "a move restarts the wait")
        check(idle.remaining(now: 104) == 1, "1 s left", "\(idle.remaining(now: 104))")
        check(idle.remaining(now: 110) == 0, "none left")
    }

    // MARK: - Now Playing

    func testNowPlayingIsPublishedOnlyWhenItChanged() {
        let first = MacVLCNowPlayingSnapshot(title: "Film", duration: 7200, elapsed: 100, rate: 1, publishedAt: 50)
        var next = first
        next.elapsed = 110
        next.publishedAt = 60
        check(!first.needsUpdate(to: next), "10 s later at rate 1: what the system extrapolates")
        next.elapsed = 400
        check(first.needsUpdate(to: next), "a seek: published")
        var paused = first
        paused.rate = 0
        paused.publishedAt = 51
        paused.elapsed = 101
        check(first.needsUpdate(to: paused), "a pause: published")
        var stalled = paused
        stalled.publishedAt = 200
        check(!paused.needsUpdate(to: stalled), "paused: nothing to publish while nothing moves")
        var longer = first
        longer.duration = 7300
        check(first.needsUpdate(to: longer), "the length became known: published")
    }
}
