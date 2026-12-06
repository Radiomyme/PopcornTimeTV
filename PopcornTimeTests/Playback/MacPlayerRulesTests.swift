//
//  MacPlayerRulesTests.swift
//  PopcornTimeTests
//
//  The Mac player's small rules (MacPlayerRules.swift): what the app holds against App Nap
//  and idle sleep while a stream lives, when the Now Playing info is written again, the ±10 s
//  skips, when the buttons over a full-screen video hide and which keys they answer.
//

import XCTest
import Foundation

final class MacPlayerRulesTests: CheckedTestCase {

    // MARK: StreamSleepGuard

    func testNothingIsHeldWithoutAStream() {
        check(StreamSleepGuard.mode(awake: []) == nil, "no live player: no activity")
    }

    func testALoadingOrPlayingStreamKeepsTheMacAwake() {
        eq(StreamSleepGuard.mode(awake: [true]), .keepsSystemAwake, "a stream loading or playing")
        eq(StreamSleepGuard.mode(awake: [false, true]), .keepsSystemAwake,
           "the native player handed over (false) and VLC plays (true)")
    }

    func testAPausedStreamOnlyKeepsAppNapAway() {
        eq(StreamSleepGuard.mode(awake: [false]), .preventsAppNap, "paused by the user: the Mac may sleep")
        eq(StreamSleepGuard.mode(awake: [false, false]), .preventsAppNap, "VLC paused too")
    }

    func testTheActivityOptions() {
        let awake = StreamSleepGuard.keepsSystemAwake.activityOptions
        check(awake.contains(.idleSystemSleepDisabled), "awake: no idle sleep")
        check(awake.contains(.userInitiated), "awake: no App Nap")
        check(!awake.contains(.idleDisplaySleepDisabled), "the display is the player's own")
        let nap = StreamSleepGuard.preventsAppNap.activityOptions
        check(!nap.contains(.idleSystemSleepDisabled), "paused: idle sleep allowed")
        check(nap.contains(.userInitiatedAllowingIdleSystemSleep), "paused: still no App Nap")
        check(!nap.contains(.idleDisplaySleepDisabled), "paused: the display may sleep")
    }

    // MARK: NowPlayingRefresh

    func testTheFirstStateIsWritten() {
        var refresh = NowPlayingRefresh()
        check(refresh.needsWrite(elapsed: 0, rate: 1, duration: nil, now: 10), "the first state")
    }

    func testPlaybackOnCourseIsNotWrittenEverySecond() {
        var refresh = NowPlayingRefresh()
        _ = refresh.needsWrite(elapsed: 100, rate: 1, duration: 3600, now: 10)
        for second in 1...60 {
            check(!refresh.needsWrite(elapsed: 100 + Double(second), rate: 1, duration: 3600, now: 10 + Double(second)),
                  "second \(second): the system counts it")
        }
        check(!refresh.needsWrite(elapsed: 160.8, rate: 1, duration: 3600, now: 70),
              "under a second off the course: not written")
    }

    func testARateALengthOrASeekIsWritten() {
        var refresh = NowPlayingRefresh()
        _ = refresh.needsWrite(elapsed: 100, rate: 1, duration: nil, now: 10)
        check(refresh.needsWrite(elapsed: 105, rate: 0, duration: nil, now: 15), "a pause")
        check(!refresh.needsWrite(elapsed: 105, rate: 0, duration: nil, now: 40), "paused: nothing moves")
        check(refresh.needsWrite(elapsed: 105, rate: 0, duration: 3600, now: 41), "the length became known")
        check(refresh.needsWrite(elapsed: 105, rate: 1, duration: 3600, now: 42), "playing again")
        check(refresh.needsWrite(elapsed: 900, rate: 1, duration: 3600, now: 43), "a seek")
        check(refresh.needsWrite(elapsed: 900, rate: 1, duration: 3600, now: 53), "a stall of 10 s: off course")
    }

    func testAResetWritesAgain() {
        var refresh = NowPlayingRefresh()
        _ = refresh.needsWrite(elapsed: 10, rate: 1, duration: 60, now: 0)
        refresh.reset()
        check(refresh.needsWrite(elapsed: 11, rate: 1, duration: 60, now: 1), "after a reset (a new item)")
    }

    // MARK: PlayerSkip

    func testSkipTargets() {
        eq(PlayerSkip.target(from: 100, by: 10, duration: 3600), 110, "+10 s")
        eq(PlayerSkip.target(from: 5, by: -10, duration: 3600), 0, "never before 0")
        eq(PlayerSkip.target(from: 3595, by: 10, duration: 3600), 3599, "never past the last second")
        eq(PlayerSkip.target(from: 3595, by: 10, duration: nil), 3605, "length unknown: not limited")
        eq(PlayerSkip.target(from: 100, by: 10, duration: .nan), 110, "a NaN length is no length")
        check(PlayerSkip.target(from: .nan, by: 10, duration: 3600) == nil, "no current time: no skip")
        check(PlayerSkip.toleranceSeconds > 0 && PlayerSkip.toleranceSeconds <= 2,
              "a tolerant seek, well within a skip (\(PlayerSkip.toleranceSeconds) s)")
    }

    // MARK: PointerIdleWatch

    func testTheButtonsFollowThePointer() {
        var watch = PointerIdleWatch()
        check(watch.note(CGPoint(x: 10, y: 10), now: 0), "full screen begins: shown")
        check(watch.note(CGPoint(x: 10, y: 10), now: 2.9), "still within the time")
        check(!watch.note(CGPoint(x: 10, y: 10), now: 3.1), "the pointer rests: hidden")
        check(!watch.note(CGPoint(x: 10, y: 10), now: 60), "still resting")
        check(watch.note(CGPoint(x: 11, y: 10), now: 61), "it moves: shown again")
        check(!watch.note(CGPoint(x: 11, y: 10), now: 64.5), "and hides again")
    }

    // MARK: FullScreenKey

    func testTheKeysOverAFullScreenVideo() {
        check(FullScreenKey(keyCode: 36, characters: "\r", hasModifiers: false) == .returnKey, "Return")
        check(FullScreenKey(keyCode: 76, characters: "\u{3}", hasModifiers: false) == .returnKey, "the keypad's Enter")
        check(FullScreenKey(keyCode: 53, characters: "\u{1b}", hasModifiers: false) == .escape, "Escape")
        check(FullScreenKey(keyCode: 3, characters: "f", hasModifiers: false) == .toggleFullScreen, "F")
        check(FullScreenKey(keyCode: 3, characters: "F", hasModifiers: false) == .toggleFullScreen, "F, caps lock on")
        check(FullScreenKey(keyCode: 3, characters: "f", hasModifiers: true) == nil, "⌃⌘F is the menus'")
        check(FullScreenKey(keyCode: 53, characters: "\u{1b}", hasModifiers: true) == nil, "⌥Escape is not ours")
        check(FullScreenKey(keyCode: 49, characters: " ", hasModifiers: false) == nil, "Space is AVKit's")
        check(FullScreenKey(keyCode: 124, characters: "\u{F703}", hasModifiers: false) == nil, "→ is AVKit's")
        check(FullScreenKey(keyCode: 3, characters: nil, hasModifiers: false) == nil, "no characters: not F")
    }
}
