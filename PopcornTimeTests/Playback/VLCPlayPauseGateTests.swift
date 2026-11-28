//
//  VLCPlayPauseGateTests.swift
//  PopcornTimeTests
//
//  The tvOS VLC player's Play/Pause: one press is one toggle. A press used to reach
//  `playandPause()` twice — `pressesBegan`, then the storyboard's tap gesture on the same
//  button 5 ms later (tvOS simulator, XCUIRemote: « Play/Pause → pause at 02:35 » then
//  « → play at 02:35 ») — so VLC never stayed paused, and on the Apple TV the sound played on
//  while the picture jumped and the subtitles rushed by.
//

import XCTest
import Foundation

final class VLCPlayPauseGateTests: CheckedTestCase {

    func testOnePressIsOneToggle() {
        var gate = VLCPlayPauseGate()
        check(gate.accepts(now: 100), "the first press toggles")
        check(!gate.accepts(now: 100.005), "the same press 5 ms later (press up): ignored")
        check(!gate.accepts(now: 100.15), "still within the window: ignored")
        check(gate.accepts(now: 101.5), "a second press a moment later toggles again")
        check(!gate.accepts(now: 101.6), "its own repeat: ignored")
        check(gate.accepts(now: 102), "a third press half a second later toggles")
    }

    /// The window covers the repeat measured (4–10 ms), not a quick change of mind: pause, then
    /// play again a quarter of a second later, is two toggles.
    func testAQuickSecondPressStillToggles() {
        var gate = VLCPlayPauseGate()
        check(VLCPlayPauseGate.window <= 0.2, "the window stays short (\(VLCPlayPauseGate.window) s)")
        check(VLCPlayPauseGate.window > 0.01, "the window still covers the repeat measured (10 ms)")
        check(gate.accepts(now: 200), "pause")
        check(gate.accepts(now: 200.25), "play again 250 ms later")
    }

    func testAClockGoingBackIsANewPress() {
        var gate = VLCPlayPauseGate()
        check(gate.accepts(now: 50), "first press")
        check(gate.accepts(now: 10), "an earlier time (another clock): not mistaken for a repeat")
    }

    /// The Play/Pause button has one handler: `pressesBegan` in the tvOS extension. The tvOS
    /// storyboard's player scene must not bring back a tap gesture on that button.
    func testThePlayerSceneHasNoPlayPauseGesture() throws {
        let repository = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let storyboard = try String(contentsOf: repository.appendingPathComponent("PopcornTime/Base.lproj/tvOS.storyboard"), encoding: .utf8)
        guard let start = storyboard.range(of: "customClass=\"PCTPlayerViewController\""),
              let end = storyboard.range(of: "</scene>", range: start.upperBound..<storyboard.endIndex) else {
            return XCTFail("the player scene is not in tvOS.storyboard")
        }
        let scene = storyboard[start.lowerBound..<end.lowerBound]
        check(!scene.contains("playPause=\"YES\""), "no gesture of the player scene takes the Play/Pause button")
        check(!scene.contains("selector=\"playandPause\""), "nothing in the player scene calls playandPause")

        let extensionSource = try String(contentsOf: repository.appendingPathComponent("PopcornTime/UI/tvOS/Extensions/PCTPlayerViewController+tvOS.swift"), encoding: .utf8)
        check(extensionSource.contains("press.type == .playPause"), "pressesBegan handles the Play/Pause button")
    }

    /// The player keeps the whole Play/Pause press: its end and its cancel never travel to the
    /// presenter (where an unhandled press could come back as a remote-control toggle).
    func testThePlayerKeepsTheWholePlayPausePress() throws {
        let repository = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: repository.appendingPathComponent("PopcornTime/UI/tvOS/Extensions/PCTPlayerViewController+tvOS.swift"), encoding: .utf8)
        for method in ["pressesBegan", "pressesEnded", "pressesCancelled"] {
            check(source.contains("override func \(method)("), "the player overrides \(method)")
        }
        guard let owned = source.range(of: "ownedPresses: Set<UIPress.PressType> = [") else {
            return XCTFail("the player's owned press types are not declared")
        }
        let list = source[owned.upperBound...].prefix { $0 != "]" }
        for type in [".playPause", ".downArrow", ".upArrow"] {
            check(list.contains(type), "\(type) is kept whole by the player")
        }
        check(source.components(separatedBy: "!Self.ownedPresses.contains($0.type)").count - 1 == 2,
              "pressesEnded and pressesCancelled both pass on only the other buttons")
    }

    /// The user's presses go through the gate; the app's own toggles (DEBUG scripts) do not.
    func testOnlyTheUsersPressesAreGated() throws {
        let repository = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> String {
            try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8)
        }
        let player = try read("PopcornTime/UI/Shared/View Controllers/PCTPlayerViewController.swift")
        let tvOS = try read("PopcornTime/UI/tvOS/Extensions/PCTPlayerViewController+tvOS.swift")
        let remote = try read("PopcornTime/Extensions/PCTPlayerViewController+MediaPlayer.swift")

        guard let toggle = player.range(of: "@IBAction func playandPause() {"),
              let body = player.range(of: "\n    }\n", range: toggle.upperBound..<player.endIndex) else {
            return XCTFail("playandPause() is not in the player")
        }
        check(!player[toggle.upperBound..<body.lowerBound].contains("playPauseGate"), "playandPause() itself is not gated")
        guard let entry = player.range(of: "func remotePlayPause() {"),
              let entryEnd = player.range(of: "\n    }\n", range: entry.upperBound..<player.endIndex) else {
            return XCTFail("remotePlayPause() is not in the player")
        }
        check(player[entry.upperBound..<entryEnd.lowerBound].contains("playPauseGate.accepts"), "remotePlayPause() is gated")
        check(player.components(separatedBy: "onPlayPause: { [weak self] in self?.remotePlayPause() }").count - 1 == 2,
              "both cards hand the press to remotePlayPause()")
        check(!tvOS.contains("                playandPause()"), "the remote button does not call playandPause() directly")
        check(tvOS.contains("                remotePlayPause()"), "pressesBegan calls remotePlayPause()")
        check(!remote.contains("playandPause()"), "remote commands call remotePlayPause()")
        check(remote.components(separatedBy: "remotePlayPause()").count - 1 == 3, "play, pause and remote-control toggle are gated")
    }
}
