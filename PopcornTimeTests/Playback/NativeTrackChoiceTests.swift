//
//  NativeTrackChoiceTests.swift
//  PopcornTimeTests
//
//  NativeTrackChoice: the audio track and the subtitles the native player played when it
//  handed over to VLC, and where they are among VLC's own tracks. The film of the report: three
//  audio tracks (French VFF by default, French VFQ, English), six text subtitle tracks of its
//  own (two forced-only), OpenSubtitles renditions after them; the viewer picked English and
//  turned subtitles off, and VLC went back to the French default. The remux's names are the
//  remuxer's ("Français — VFF · E-AC-3 5.1"), VLC's are VLCKit's ("VFF - [French]").
//

import XCTest
import Foundation
@testable import PopcornKit

final class NativeTrackChoiceTests: CheckedTestCase {

    private typealias Choice = NativeTrackChoice
    private typealias Rendition = NativeTrackChoice.Rendition
    private typealias VLCTrack = NativeTrackChoice.VLCTrack

    // MARK: The film

    private let audio: [Rendition] = [
        Rendition(name: "Français — VFF · E-AC-3 5.1", language: "fr"),
        Rendition(name: "Français — VFQ · E-AC-3 5.1", language: "fr"),
        Rendition(name: "Anglais · E-AC-3 5.1 Atmos", language: "en"),
    ]

    private let embedded: [Rendition] = [
        Rendition(name: "Français (forcés)", language: "fr", isForced: true),
        Rendition(name: "Français", language: "fr"),
        Rendition(name: "Anglais (forcés)", language: "en", isForced: true),
        Rendition(name: "Anglais", language: "en"),
        Rendition(name: "Anglais (SDH)", language: "en"),
        Rendition(name: "Français — Commentaire", language: "fr", isSecondary: true),
    ]

    /// The master's subtitle group: the six tracks of the file, then 33 OpenSubtitles renditions.
    private let legibleCount = 6 + 33

    private let vlcAudio: [VLCTrack] = [
        VLCTrack(name: "VFF - [French]", language: "fre"),
        VLCTrack(name: "VFQ - [French]", language: "fre"),
        VLCTrack(name: "Original - [English]", language: "eng"),
    ]

    private let subt = Choice.fourCC("subt")

    private var vlcText: [VLCTrack] {
        [VLCTrack(name: "Forced - [French]", language: "fre", codec: subt),
         VLCTrack(name: "Full - [French]", language: "fre", codec: subt),
         VLCTrack(name: "Forced - [English]", language: "eng", codec: subt),
         VLCTrack(name: "Full - [English]", language: "eng", codec: subt),
         VLCTrack(name: "SDH - [English]", language: "eng", codec: subt),
         VLCTrack(name: "Commentaire - [French]", language: "fre", codec: subt)]
    }

    private func row(_ iso: String, _ language: String, _ id: String) -> Subtitle {
        Subtitle(language: language, link: "https://example.invalid/\(id)", ISO639: iso, rating: 5)
    }

    private func option(_ name: String?, tag: String?, at position: Int, of count: Int,
                        forced: Bool = false, machine: Bool = false) -> Choice.SelectedOption {
        Choice.SelectedOption(name: name, displayName: nil, languageTag: tag, position: position, optionCount: count,
                              isForcedOnly: forced, isMachineGenerated: machine)
    }

    private func choice(audio picked: Choice.SelectedOption?, legible: Choice.LegibleState?,
                        external: [String: Subtitle] = [:]) -> Choice {
        Choice.make(audio: picked, audioRenditions: audio, legible: legible, subtitleRenditions: embedded,
                    externalSubtitles: external)
    }

    // MARK: Audio

    func testEnglishPickedAmongVFFVFQAndVOPlaysEnglishInVLC() {
        let picked = choice(audio: option("Anglais · E-AC-3 5.1 Atmos", tag: "en", at: 2, of: 3),
                            legible: Choice.LegibleState(selected: nil, userTurnedOff: true, isExplicit: false))
        eq(picked.audio?.index, 2, "the English rendition, by its name")
        eq(picked.audio?.languageOrdinal, 0, "the first English one")
        eq(picked.vlcAudioIndex(in: vlcAudio), 2, "VLC's English track, not the French default")

        // AVFoundation gave another name (its own, from the language): the position in the group.
        let byPosition = choice(audio: Choice.SelectedOption(name: nil, displayName: "English", languageTag: "en",
                                                             position: 2, optionCount: 3),
                                legible: nil)
        eq(byPosition.audio?.index, 2, "no name read: the position in the group")
        eq(byPosition.vlcAudioIndex(in: vlcAudio), 2, "and VLC's English track")
    }

    func testTheSecondFrenchTrackStaysTheSecondFrenchTrack() {
        let picked = choice(audio: option("Français — VFQ · E-AC-3 5.1", tag: "fr", at: 1, of: 3), legible: nil)
        eq(picked.audio?.languageOrdinal, 1, "the second French rendition")
        eq(picked.vlcAudioIndex(in: vlcAudio), 1, "VLC's VFQ")
    }

    func testCountsMismatchFallsBackToLanguageAndName() {
        // VLC lists a TrueHD track the remux left out: four tracks against three renditions.
        let tracks = [VLCTrack(name: "VFF - [French]", language: "fre"),
                      VLCTrack(name: "VFQ - [French]", language: "fre"),
                      VLCTrack(name: "TrueHD Atmos 7.1 - [English]", language: "eng"),
                      VLCTrack(name: "AC3 5.1 - [English]", language: "eng")]
        let renditions = [Rendition(name: "Français — VFF · E-AC-3 5.1", language: "fr"),
                          Rendition(name: "Français — VFQ · E-AC-3 5.1", language: "fr"),
                          Rendition(name: "Anglais — AC3 5.1 · AC-3 5.1", language: "en")]
        let english = Choice.make(audio: option("Anglais — AC3 5.1 · AC-3 5.1", tag: "en", at: 2, of: 3),
                                  audioRenditions: renditions, legible: nil, subtitleRenditions: [], externalSubtitles: [:])
        eq(english.vlcAudioIndex(in: tracks), 3, "the English track whose name says AC3, not the TrueHD one")
        let vfq = Choice.make(audio: option("Français — VFQ · E-AC-3 5.1", tag: "fr", at: 1, of: 3),
                              audioRenditions: renditions, legible: nil, subtitleRenditions: [], externalSubtitles: [:])
        eq(vfq.vlcAudioIndex(in: tracks), 1, "VFQ by its name")

        // Names that say nothing (« Track n »), a DTS track first: the rank in the language.
        let plain = [VLCTrack(name: "Track 1 - [English]", language: "eng"),
                     VLCTrack(name: "Track 2 - [French]", language: "fre"),
                     VLCTrack(name: "Track 3 - [French]", language: "fre"),
                     VLCTrack(name: "Track 4 - [English]", language: "eng")]
        eq(vfq.vlcAudioIndex(in: plain), 2, "the second French track")
        eq(english.vlcAudioIndex(in: plain), 0, "the first English track")

        // Same count, but the track there speaks another language: not taken by position.
        let shifted = [VLCTrack(name: "Track 1 - [English]", language: "eng"),
                       VLCTrack(name: "Track 2 - [French]", language: "fre"),
                       VLCTrack(name: "Track 3 - [French]", language: "fre")]
        eq(english.vlcAudioIndex(in: shifted), 0, "the same position says French: the English track instead")

        // Nothing in the language: VLC's own rules.
        let german = [VLCTrack(name: "Deutsch", language: "ger"), VLCTrack(name: "Track 2", language: "ger")]
        eq(english.vlcAudioIndex(in: german), nil, "no English track: nothing forced on VLC")
        // A commentary is never taken for the film's track.
        let commentary = [VLCTrack(name: "Director's commentary - [English]", language: "eng"),
                          VLCTrack(name: "VFF - [French]", language: "fre")]
        eq(english.vlcAudioIndex(in: commentary), nil, "an English commentary is not the English track")
    }

    // MARK: Subtitles

    func testSubtitlesOffStayOff() {
        let off = choice(audio: nil, legible: Choice.LegibleState(selected: nil, userTurnedOff: true, isExplicit: false))
        eq(off.subtitles, .off, "the user's « off » in AVKit's menu")
        eq(off.vlcSubtitlePick(embedded: vlcText, externals: [row("fr", "French", "a")]), .off, "VLC turns none on")

        // « Off » keeps the forced-only French track on screen: that very track goes over.
        let forced = choice(audio: nil, legible: Choice.LegibleState(
            selected: option("Français (forcés)", tag: "fr", at: 0, of: legibleCount, forced: true),
            userTurnedOff: true, isExplicit: true))
        guard case .embedded(let shown) = forced.subtitles else { return XCTFail("the forced French track") }
        check(shown.index == 0 && shown.isForced, "the forced French track, not « off »", "\(shown)")
        eq(forced.vlcSubtitlePick(embedded: vlcText, externals: []), .embedded(0), "the same forced track in VLC")
        // VLC's names don't say forced (« VFF - [French] »): the same position still finds it.
        let unnamed = [VLCTrack(name: "VFF - [French]", language: "fre", codec: subt),
                       VLCTrack(name: "Track 2 - [French]", language: "fre", codec: subt),
                       VLCTrack(name: "Track 3 - [English]", language: "eng", codec: subt),
                       VLCTrack(name: "Track 4 - [English]", language: "eng", codec: subt),
                       VLCTrack(name: "Track 5 - [English]", language: "eng", codec: subt),
                       VLCTrack(name: "Track 6 - [French]", language: "fre", codec: subt)]
        eq(forced.vlcSubtitlePick(embedded: unnamed, externals: []), .embedded(0), "by position, whatever the name")
        // Other counts and no name saying forced: VLC can't tell it apart — none turned on,
        // never the full French track in its place.
        eq(forced.vlcSubtitlePick(embedded: Array(unnamed.prefix(3)), externals: [row("fr", "French", "fr")]), .off,
           "forced subtitles VLC can't find: off")

        // A rebuilt item (starvation recovery) carries the « off » as an explicit selection.
        let rebuilt = choice(audio: nil, legible: Choice.LegibleState(selected: nil, userTurnedOff: false, isExplicit: true))
        eq(rebuilt.subtitles, .off, "explicitly none: off")
    }

    func testEmbeddedFullFrenchPickedNotTheForcedOne() {
        let french = choice(audio: nil, legible: Choice.LegibleState(
            selected: option("Français", tag: "fr", at: 1, of: legibleCount), userTurnedOff: false, isExplicit: true))
        guard case .embedded(let track) = french.subtitles else { return XCTFail("the file's own French track") }
        eq(track.index, 1, "the full French track, not the forced one before it")
        check(!track.isForced, "not forced")
        eq(french.vlcSubtitlePick(embedded: vlcText, externals: []), .embedded(1), "the same track in VLC")

        // VLC also lists two PGS tracks (no remux rendition): the text tracks only are counted.
        let pgs = Choice.fourCC("bdpg")
        let withBitmaps = [VLCTrack(name: "PGS - [French]", language: "fre", codec: pgs)] + vlcText
            + [VLCTrack(name: "PGS - [English]", language: "eng", codec: pgs)]
        eq(french.vlcSubtitlePick(embedded: withBitmaps, externals: []), .embedded(2), "past the bitmap track")

        // Counts differ and the names tell nothing but forced: never the forced-only track.
        let fewer = [VLCTrack(name: "Français forcé", language: "fre"),
                     VLCTrack(name: "Français", language: "fre"),
                     VLCTrack(name: "English", language: "eng")]
        eq(french.vlcSubtitlePick(embedded: fewer, externals: []), .embedded(1), "the French track not named forced")

        // VLC can't show the file's tracks (libavformat): the same language from OpenSubtitles.
        let frenchRow = row("fr", "French", "fr-1")
        eq(french.vlcSubtitlePick(embedded: [], externals: [row("en", "English", "en-1"), frenchRow]), .external(frenchRow),
           "no text track in VLC: French from OpenSubtitles")
    }

    func testExternalOpenSubtitlesKept() {
        let served = row("fr", "French", "served")
        let french = choice(audio: nil, legible: Choice.LegibleState(
            selected: option("Français (OpenSubtitles)", tag: "fr", at: 6 + 4, of: legibleCount),
            userTurnedOff: false, isExplicit: true),
            external: ["fr": served, "en": row("en", "English", "en")])
        eq(french.subtitles, .external(key: "fr", subtitle: served), "the OpenSubtitles rendition and the row it served")
        // VLC's list has another French row first: the file the native player showed.
        let other = row("fr", "French", "other")
        eq(french.vlcSubtitlePick(embedded: vlcText, externals: [other]), .external(served), "the same file")
        eq(french.vlcSubtitlePick(embedded: vlcText, externals: [other, served]), .external(served), "VLC's own entry of it")

        // The row unknown (its list changed): VLC's row in that language.
        let keyOnly = Choice(audio: nil, subtitles: .external(key: "pt-br", subtitle: nil))
        let brazilian = Subtitle(language: "Portuguese (BR)", link: "https://example.invalid/pob", ISO639: "pob", rating: 5)
        eq(keyOnly.vlcSubtitlePick(embedded: [], externals: [row("pt", "Portuguese", "pt"), brazilian]), .external(brazilian),
           "the row of the remux key")

        // AVFoundation's translation (OS 27): the same language from OpenSubtitles.
        let translated = choice(audio: nil, legible: Choice.LegibleState(
            selected: option("Spanish", tag: "es", at: legibleCount, of: legibleCount + 1, machine: true),
            userTurnedOff: false, isExplicit: true))
        let spanish = row("es", "Spanish", "es")
        eq(translated.vlcSubtitlePick(embedded: vlcText, externals: [spanish]), .external(spanish), "Spanish from OpenSubtitles")
    }

    func testRankCountsOnlyTracksVLCCanServeAndOfTheSameKind() {
        // A French DTS VFF first (no rendition: AVPlayer can't play DTS), then untitled French
        // VFF, French VFQ and English E-AC-3 tracks.
        let eac3 = Choice.fourCC("eac3")
        let tracks = [VLCTrack(name: "VFF DTS-HD MA - [French]", language: "fre", codec: Choice.fourCC("dts ")),
                      VLCTrack(name: "Track 2 - [French]", language: "fre", codec: eac3),
                      VLCTrack(name: "Track 3 - [French]", language: "fre", codec: eac3),
                      VLCTrack(name: "Track 4 - [English]", language: "eng", codec: eac3)]
        let renditions = [Rendition(name: "Français · E-AC-3 5.1", language: "fr"),
                          Rendition(name: "Français (2) · E-AC-3 5.1", language: "fr"),
                          Rendition(name: "Anglais · E-AC-3 5.1", language: "en")]
        let vfq = Choice.make(audio: option("Français (2) · E-AC-3 5.1", tag: "fr", at: 1, of: 3),
                              audioRenditions: renditions, legible: nil, subtitleRenditions: [], externalSubtitles: [:])
        eq(vfq.vlcAudioIndex(in: tracks), 2, "the second French E-AC-3 track, past the DTS one")
        // Without codecs (rank in the language): a rank VLC does not have gives VLC's rules.
        let third = Choice(audio: NativeTrackChoice.Track(index: 2, count: 3, name: "Français (3)", language: "fr",
                                                          languageOrdinal: 2),
                           subtitles: .automatic)
        eq(third.vlcAudioIndex(in: [VLCTrack(name: "Track 1 - [French]", language: "fre"),
                                    VLCTrack(name: "Track 2 - [French]", language: "fre")]), nil,
           "no third French track: nothing forced on VLC")

        // Subtitles: the forced French rendition before the plain one does not count in its rank.
        let subtitles = [Rendition(name: "Français (forcés)", language: "fr", isForced: true),
                         Rendition(name: "Français", language: "fr"),
                         Rendition(name: "Français (SDH)", language: "fr")]
        let plain = Choice.make(audio: nil, audioRenditions: [], legible: Choice.LegibleState(
            selected: option("Français", tag: "fr", at: 1, of: 3), userTurnedOff: false, isExplicit: true),
            subtitleRenditions: subtitles, externalSubtitles: [:])
        let vlcSubtitles = [VLCTrack(name: "Forced - [French]", language: "fre", codec: subt),
                            VLCTrack(name: "Track 2 - [French]", language: "fre", codec: subt),
                            VLCTrack(name: "SDH - [French]", language: "fre", codec: subt),
                            VLCTrack(name: "Track 4 - [French]", language: "fre", codec: subt)]
        eq(plain.vlcSubtitlePick(embedded: vlcSubtitles, externals: []), .embedded(1), "Track 2, not the SDH one")
    }

    func testTheRemuxersCodecSuffixDoesNotScore() {
        let renditions = [Rendition(name: "Français — VFF · E-AC-3 5.1 Atmos", language: "fr"),
                          Rendition(name: "Français — VFQ · E-AC-3 5.1 Atmos", language: "fr"),
                          Rendition(name: "Anglais · AC-3 5.1", language: "en")]
        let tracks = [VLCTrack(name: "VFF - [French]", language: "fre"),
                      VLCTrack(name: "VFQ E-AC-3 Atmos - [French]", language: "fre"),
                      VLCTrack(name: "TrueHD - [English]", language: "eng"),
                      VLCTrack(name: "AC-3 - [English]", language: "eng")]
        let vff = Choice.make(audio: option("Français — VFF · E-AC-3 5.1 Atmos", tag: "fr", at: 0, of: 3),
                              audioRenditions: renditions, legible: nil, subtitleRenditions: [], externalSubtitles: [:])
        eq(vff.vlcAudioIndex(in: tracks), 0, "VFF by its name, not VFQ by « ac » and « atmos »")
        eq(Choice.identityName("Français — VFF · E-AC-3 5.1 Atmos (2)"), "Français — VFF", "the identity part")
        eq(Choice.identityName("Français (forcés)"), "Français (forcés)", "a subtitle name is all identity")
    }

    @MainActor
    func testAutomaticLeavesVLCsOwnRules() {
        let nobody = choice(audio: nil, legible: Choice.LegibleState(selected: nil, userTurnedOff: false, isExplicit: false))
        eq(nobody.subtitles, .automatic, "nobody chose")
        eq(nobody.vlcSubtitlePick(embedded: vlcText, externals: []), .automatic, "VLC's preference rules")
        eq(nobody.vlcAudioIndex(in: vlcAudio), nil, "no audio read: VLC's rules")
        // Forced-only subtitles AVPlayer showed by itself: that track goes over, as shown.
        let forced = choice(audio: nil, legible: Choice.LegibleState(
            selected: option("Anglais (forcés)", tag: "en", at: 2, of: legibleCount, forced: true),
            userTurnedOff: false, isExplicit: false))
        eq(forced.vlcSubtitlePick(embedded: vlcText, externals: []), .embedded(2), "AVPlayer's forced English subtitles")
        eq(choice(audio: nil, legible: nil).subtitles, .automatic, "no subtitle group")

        // No native item (VLC from the start, the direct path): nothing captured, nothing waited for.
        let capture = NativeTrackChoice.Capture(item: nil, remux: nil)
        check(capture.isDone, "done at once")
        var delivered = false
        capture.whenDone { choice in
            delivered = true
            check(choice == nil, "no choice")
        }
        check(delivered, "the hand-over goes on at once")
    }

    func testLogLineAndCodecs() {
        let picked = choice(audio: option("Anglais · E-AC-3 5.1 Atmos", tag: "en", at: 2, of: 3),
                            legible: Choice.LegibleState(selected: nil, userTurnedOff: true, isExplicit: false))
        eq(picked.logLine(audioIndex: 2, subtitles: .off, embeddedNames: []),
           "[Languages] VLC hand-over: audio Anglais · E-AC-3 5.1 Atmos (track 3), subtitles off", "the hand-over's line")
        // VLC packs fourccs low byte first: libavformat's undecodable tracks ('undf').
        eq(Choice.fourCC("undf"), 0x6664_6E75, "the packing BoundedStorageUX reads")
        check(Choice.isBitmapSubtitleCodec(Choice.fourCC("spu ")), "VobSub is a bitmap track")
        check(!Choice.isBitmapSubtitleCodec(Choice.fourCC("subt")), "SubRip is text")
    }
}
