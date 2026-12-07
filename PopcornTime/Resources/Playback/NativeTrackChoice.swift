//
//  NativeTrackChoice.swift
//  PopcornTime
//
//  The audio track and the subtitles the native player (AVPlayer on the remux's HLS master)
//  played when it handed over to VLC, and where they are among VLC's own tracks. VLC used to
//  start on its automatic picks: a viewer who had switched to the English original heard the
//  French default again after the hand-over, and subtitles turned off came back on.
//  Shared by the tvOS, iOS and macOS apps; the capture reads the native item, the mapping is
//  pure (unit tested).
//

import Foundation
import AVFoundation
import PopcornKit

struct NativeTrackChoice: Equatable {

    /// One of the remux master's renditions: an audio track, or one of the file's own text
    /// subtitle tracks, in the master's order (the remuxer keeps the file's order).
    struct Rendition: Equatable {
        /// The master's NAME ("Français — VFF · E-AC-3 5.1").
        var name: String
        /// BCP 47, nil when undetermined.
        var language: String?
        /// A forced-only subtitle track.
        var isForced = false
        /// A commentary or audio-description track.
        var isSecondary = false
    }

    /// A rendition the native player played, and where it sat in the master.
    struct Track: Equatable {
        /// Its index among the master's renditions of its kind.
        var index: Int
        /// How many renditions of its kind the master had.
        var count: Int
        var name: String
        var language: String?
        /// Its rank among the renditions of its language and kind — forced-only or not, a
        /// commentary or not, as VLC's candidates are filtered (the second French track: 1).
        var languageOrdinal: Int
        var isForced = false
        var isSecondary = false
    }

    enum Subtitles: Equatable {
        /// Nobody chose: VLC's own preference rules decide, as before.
        case automatic
        /// Explicitly off: VLC turns none on by itself.
        case off
        /// One of the file's own text tracks.
        case embedded(Track)
        /// An OpenSubtitles rendition: its remux key ("fr", "pt-br") and the row the remux
        /// served (nil when unknown — VLC then takes its own row in that language).
        case external(key: String, subtitle: Subtitle?)
    }

    /// The audio heard; nil when it can't be told (VLC's rules then).
    var audio: Track?
    var subtitles: Subtitles

    // MARK: - Capture (pure part)

    /// The option the native item had selected in a group.
    struct SelectedOption: Equatable {
        /// The rendition's own name (HLS NAME, from the title metadata).
        var name: String?
        /// AVFoundation's name for it (synthesized from the language for some renditions).
        var displayName: String?
        var languageTag: String?
        /// Its position among the group's options.
        var position: Int?
        var optionCount: Int
        var isForcedOnly = false
        /// An AVFoundation translation (OS 27), which no file carries.
        var isMachineGenerated = false
    }

    /// The native item's subtitles.
    struct LegibleState: Equatable {
        /// The option shown (nil: none).
        var selected: SelectedOption?
        /// The user turned subtitles off in AVKit's menu (`MediaSelectionLearner`).
        var userTurnedOff = false
        /// The selection was explicit — the user's, or the app's — not AVPlayer's automatic
        /// criteria. Off with an explicit selection stays off; a rebuilt item (starvation
        /// recovery) carries the user's « off » that way, its learner never saw the pick.
        var isExplicit = false
    }

    /// The choice from what the native item had selected. `audioRenditions` and
    /// `subtitleRenditions`: the remux master's (embedded text tracks only — the master lists
    /// the OpenSubtitles renditions after them); `externalSubtitles`: the row each
    /// OpenSubtitles rendition served, by remux key.
    static func make(audio: SelectedOption?, audioRenditions: [Rendition],
                     legible: LegibleState?, subtitleRenditions: [Rendition],
                     externalSubtitles: [String: Subtitle]) -> NativeTrackChoice {
        let heard = audio.flatMap { rendition(of: $0, among: audioRenditions) }
        return NativeTrackChoice(audio: heard.map { track(at: $0, among: audioRenditions) },
                                 subtitles: subtitles(from: legible, renditions: subtitleRenditions, external: externalSubtitles))
    }

    private static func subtitles(from legible: LegibleState?, renditions: [Rendition],
                                  external: [String: Subtitle]) -> Subtitles {
        guard let legible else { return .automatic }
        // Forced-only subtitles on screen (« off » keeps them, or AVPlayer showed them): that
        // very track, so VLC shows it whatever its name says — not folded into « off », where
        // VLC keeps a forced track only when its name says forced.
        if let shown = legible.selected, shown.isForcedOnly, !shown.isMachineGenerated,
           let index = rendition(of: shown, among: renditions), renditions[index].isForced {
            return .embedded(track(at: index, among: renditions))
        }
        if let shown = legible.selected, !shown.isForcedOnly {
            let name = shown.name ?? shown.displayName
            if shown.isMachineGenerated {
                // AVFoundation's own translation: VLC has none, the same language from
                // OpenSubtitles comes closest.
                guard let tag = shown.languageTag else { return .automatic }
                let key = RemuxPlayback.externalKey(languageTag: tag)
                return key.isEmpty ? .automatic : .external(key: key, subtitle: external[key])
            }
            if PlaybackLanguagePreferences.isExternalSubtitleName(name) {
                guard let key = SubtitleRetimeWatch.externalKey(languageTag: shown.languageTag, name: name) else { return .automatic }
                return .external(key: key, subtitle: external[key])
            }
            // The master lists the file's own tracks first: a position past them is an
            // OpenSubtitles rendition whose name was not read.
            if let index = rendition(of: shown, among: renditions) {
                return .embedded(track(at: index, among: renditions))
            }
            return .automatic
        }
        // Nothing on screen (or forced subtitles that are none of the file's tracks).
        return legible.userTurnedOff || legible.isExplicit ? .off : .automatic
    }

    /// The rendition `option` is: the one of its name, else the one at its position when the
    /// group lists the renditions there (in the master's order) and nothing says another
    /// language.
    private static func rendition(of option: SelectedOption, among renditions: [Rendition]) -> Int? {
        for name in [option.name, option.displayName].compactMap({ $0 }) where !name.isEmpty {
            if let index = renditions.firstIndex(where: { $0.name == name }) { return index }
        }
        guard let position = option.position, renditions.indices.contains(position),
              option.optionCount >= renditions.count else { return nil }
        if let tag = option.languageTag, let code = PlaybackLanguagePreferences.isoCode(for: tag),
           let other = renditions[position].language.flatMap(PlaybackLanguagePreferences.isoCode(for:)), other != code {
            return nil
        }
        return position
    }

    private static func track(at index: Int, among renditions: [Rendition]) -> Track {
        let rendition = renditions[index]
        let code = languageCode(language: rendition.language, name: rendition.name)
        // Counted among the renditions VLC's candidates keep for it (`vlcIndex`): its own kind.
        let ordinal = renditions[..<index].filter {
            languageCode(language: $0.language, name: $0.name) == code && $0.isForced == rendition.isForced
                && (rendition.isSecondary || !$0.isSecondary)
        }.count
        return Track(index: index, count: renditions.count, name: rendition.name, language: rendition.language,
                     languageOrdinal: ordinal, isForced: rendition.isForced, isSecondary: rendition.isSecondary)
    }

    // MARK: - VLC's tracks

    /// One of VLC's tracks, in VLC's order (the file's).
    struct VLCTrack: Equatable {
        var name: String
        var language: String?
        /// VLC's fourcc (`VLCMediaPlayer.Track.codec`); 0 when unknown.
        var codec: UInt32 = 0
    }

    /// What a VLC player does with the subtitles.
    enum VLCSubtitlePick: Equatable {
        /// Its own preference rules.
        case automatic
        /// None: no automatic pick, and none VLC turned on itself (a forced-only track
        /// excepted, as the native player keeps those on with « off »).
        case off
        /// The text track at this index of the list given.
        case embedded(Int)
        /// This OpenSubtitles row.
        case external(Subtitle)
    }

    /// The index, in VLC's audio tracks, of the track the native player played; nil when
    /// none can be told (VLC's rules then).
    func vlcAudioIndex(in tracks: [VLCTrack]) -> Int? {
        guard let audio else { return nil }
        // The remux has no rendition for the tracks AVPlayer can't play (TrueHD, MLP, DTS,
        // Vorbis): VLC's list is compared without them.
        let served = tracks.indices.filter { !Self.isUnservedAudioCodec(tracks[$0].codec) }
        return Self.vlcIndex(of: audio, in: tracks, considered: served)
    }

    /// What VLC shows: `embedded` — the file's own text tracks VLC can show (slaves left out),
    /// in its order; `externals` — its OpenSubtitles rows.
    func vlcSubtitlePick(embedded: [VLCTrack], externals: [Subtitle]) -> VLCSubtitlePick {
        switch subtitles {
        case .automatic:
            return .automatic
        case .off:
            return .off
        case .embedded(let track):
            // The remux serves the text tracks only: VLC's bitmap tracks (PGS, VobSub) are
            // not among its renditions.
            let text = embedded.indices.filter { !Self.isBitmapSubtitleCodec(embedded[$0].codec) }
            if let index = Self.vlcIndex(of: track, in: embedded, considered: text) {
                return .embedded(index)
            }
            // Forced subtitles VLC can't tell apart: none turned on (VLC keeps a forced track
            // it turned on itself).
            if track.isForced { return .off }
            // VLC can't show it (libavformat's demuxer lists no decodable text track): the
            // same language from OpenSubtitles.
            if let code = Self.languageCode(language: track.language, name: track.name),
               let row = Self.externalRow(code: code, key: nil, in: externals) {
                return .external(row)
            }
            return .automatic
        case .external(let key, let served):
            if let served {
                return .external(externals.first { $0.link == served.link } ?? served)
            }
            let code = PlaybackLanguagePreferences.isoCode(for: key) ?? key
            return Self.externalRow(code: code, key: key, in: externals).map(VLCSubtitlePick.external) ?? .automatic
        }
    }

    /// A one-line account for the hand-over log: what VLC was told to play.
    func logLine(audioIndex: Int?, subtitles pick: VLCSubtitlePick, embeddedNames: [String]) -> String {
        let audioPart: String
        switch (audio, audioIndex) {
        case (let track?, let index?): audioPart = "\(track.name) (track \(index + 1))"
        case (let track?, nil): audioPart = "\(track.name) not found (automatic)"
        case (nil, _): audioPart = "unknown (automatic)"
        }
        let subtitlePart: String
        switch pick {
        case .automatic: subtitlePart = "automatic"
        case .off: subtitlePart = "off"
        case .embedded(let index): subtitlePart = embeddedNames.indices.contains(index) ? embeddedNames[index] : "track \(index + 1)"
        case .external(let row): subtitlePart = "\(row.language) (OpenSubtitles)"
        }
        return "[Languages] VLC hand-over: audio \(audioPart), subtitles \(subtitlePart)"
    }

    // MARK: - Matching

    /// The index in `tracks` (among the `considered` indices) of `track`: the same position
    /// when VLC lists as many tracks as the master had renditions and that one does not say
    /// another language (or forced-only where the rendition was not); else among the tracks of
    /// its language, the one whose name shares the most words with it, else the one of the
    /// same rank in that language. Never a forced-only track for one that was not, nor a
    /// commentary for one that was not.
    private static func vlcIndex(of track: Track, in tracks: [VLCTrack], considered: [Int]) -> Int? {
        guard !considered.isEmpty else { return nil }
        let code = languageCode(language: track.language, name: track.name)
        func fits(_ candidate: VLCTrack) -> Bool {
            if !track.isForced, PlaybackLanguagePreferences.isForcedSubtitle(candidate.name) { return false }
            if !track.isSecondary, isSecondary(candidate.name) { return false }
            return true
        }
        if considered.count == track.count, considered.indices.contains(track.index) {
            let index = considered[track.index]
            let candidate = tracks[index]
            let other = languageCode(language: candidate.language, name: candidate.name)
            if fits(candidate), code == nil || other == nil || other == code { return index }
        }
        var candidates = considered.filter { fits(tracks[$0]) }
        if let code {
            candidates = candidates.filter {
                PlaybackLanguagePreferences.matches(tracks[$0].language, code: code)
                    || PlaybackLanguagePreferences.matches(tracks[$0].name, code: code)
            }
        }
        if track.isForced {
            let forced = candidates.filter { PlaybackLanguagePreferences.isForcedSubtitle(tracks[$0].name) }
            if !forced.isEmpty { candidates = forced }
        }
        let namedForced = !track.isForced || candidates.contains { PlaybackLanguagePreferences.isForcedSubtitle(tracks[$0].name) }
        guard !candidates.isEmpty else { return nil }
        let identity = identityName(track.name)
        if candidates.count == 1 {
            if code == nil && !sharesWords(identity, tracks[candidates[0]].name) { return nil }
            // A lone track of the language is the forced one only when its name says so.
            return namedForced ? candidates[0] : nil
        }
        let words = distinctiveWords(identity)
        let scores = candidates.map { words.intersection(distinctiveWords(tracks[$0].name)).count }
        if let best = scores.max(), best > 0, scores.filter({ $0 == best }).count == 1 {
            return candidates[scores.firstIndex(of: best)!]
        }
        // Nothing in the names tells them apart: the same rank in the language (the first
        // French track for the first French rendition) — never a guess without a language, a
        // rank VLC does not have, nor forced subtitles among tracks none of which says forced.
        guard code != nil, namedForced, candidates.indices.contains(track.languageOrdinal) else { return nil }
        return candidates[track.languageOrdinal]
    }

    /// What names the track in a remux audio rendition's NAME: the part before the remuxer's
    /// own « · codec layout[ Atmos][ (n)] » (`MKVToHLSRemuxSession.audioName`), whose words
    /// (« ac », « atmos ») would match VLC tracks of another identity.
    static func identityName(_ name: String) -> String {
        guard let cut = name.range(of: " · ", options: .backwards) else { return name }
        return String(name[..<cut.lowerBound])
    }

    /// An OpenSubtitles row in a language: the one of the remux key first, then the first
    /// whose code or language says it.
    private static func externalRow(code: String, key: String?, in externals: [Subtitle]) -> Subtitle? {
        if let key, let row = externals.first(where: { RemuxPlayback.externalKey(for: $0) == key }) { return row }
        return externals.first { $0.ISO639.lowercased() == code }
            ?? externals.first {
                PlaybackLanguagePreferences.matches($0.ISO639, code: code) || PlaybackLanguagePreferences.matches($0.language, code: code)
            }
    }

    /// ISO 639-1 code of a track: its language tag, else what its name says.
    static func languageCode(language: String?, name: String?) -> String? {
        if let language, !language.isEmpty, let code = PlaybackLanguagePreferences.isoCode(for: language),
           !["und", "mul", "zxx", "mis"].contains(code) {
            return code
        }
        return name.flatMap(PlaybackLanguagePreferences.languageCode(inTrackName:))
    }

    private static func isSecondary(_ name: String) -> Bool {
        PlaybackLanguagePreferences.isCommentary(name) || PlaybackLanguagePreferences.isAudioDescription(name)
    }

    /// Words that say nothing of which track it is.
    private static let genericWords: Set<String> = ["track", "piste", "audio", "sub", "subs", "subtitle", "subtitles",
                                                    "sous", "titres", "stream", "default"]

    private static func distinctiveWords(_ name: String) -> Set<String> {
        let words = PlaybackLanguagePreferences.normalizedName(name)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return Set(words.filter { $0.count > 1 && !genericWords.contains($0) })
    }

    private static func sharesWords(_ a: String, _ b: String) -> Bool {
        !distinctiveWords(a).isDisjoint(with: distinctiveWords(b))
    }

    /// VLC's audio codecs the remux never serves (`RemuxCodecs.audioSupport`: unsupported):
    /// TrueHD, MLP, DTS (every DTS profile), Vorbis — vlc_fourcc.h's `trhd`, `mlp `, `dts `,
    /// `vorb`. Others the remux drops are rarer and left in (the matching then falls back
    /// to language and name).
    static func isUnservedAudioCodec(_ codec: UInt32) -> Bool {
        unservedAudioCodecs.contains(codec)
    }

    private static let unservedAudioCodecs: Set<UInt32> = Set(["trhd", "mlp ", "dts ", "vorb"].map(fourCC))

    /// VLC's bitmap subtitle codecs (fourccs packed low byte first): VobSub, PGS, DVB,
    /// XSUB, SVCD / CVD, SCTE-27. The remux has no rendition for them.
    static func isBitmapSubtitleCodec(_ codec: UInt32) -> Bool {
        bitmapCodecs.contains(codec)
    }

    private static let bitmapCodecs: Set<UInt32> = Set(["spu ", "bdpg", "dvbs", "XSUB", "ogt ", "cvd ", "sc27"].map(fourCC))

    static func fourCC(_ text: String) -> UInt32 {
        text.utf8.prefix(4).enumerated().reduce(0) { $0 | (UInt32($1.element) << (8 * UInt32($1.offset))) }
    }
}

// MARK: - Capture from the native item

extension NativeTrackChoice {

    /// Reads the native item's choice while the hand-over goes on: what is synchronous — the
    /// item's selection, the user's picks, the remux's renditions and OpenSubtitles rows — at
    /// once (the remux and the item go right after), the asset's groups and names after (they
    /// stay with the asset). The hand-over waits for it at most `timeout`.
    @MainActor
    final class Capture {
        private(set) var choice: NativeTrackChoice?
        private(set) var isDone = false
        private var waiters: [(NativeTrackChoice?) -> Void] = []

        /// `item`: the native player's; `remux`: its remux (nil, or no session: nothing to
        /// capture — the direct AVPlayer path has no renditions to tell VLC's tracks by).
        init(item: AVPlayerItem?, remux: RemuxPlayback?, timeout: TimeInterval = 1) {
            guard let item, let session = remux?.session, !session.audioRenditions.isEmpty else {
                isDone = true
                return
            }
            let audio = session.audioRenditions.map {
                Rendition(name: $0.name, language: $0.language, isSecondary: $0.isCommentary || $0.isAudioDescription)
            }
            let embedded = session.subtitleRenditions.map {
                Rendition(name: $0.name, language: $0.language, isForced: $0.isForced, isSecondary: $0.isCommentary)
            }
            let external = remux?.servedExternalSubtitles ?? [:]
            let selection = item.currentMediaSelection
            let userTurnedOff: Bool = {
                guard case .some(.none) = MediaSelectionLearner.learner(of: item)?.userPick(.legible) else { return false }
                return true
            }()
            let asset = item.asset
            Task { @MainActor in
                let choice = await NativeTrackChoice.capture(asset: asset, selection: selection, userTurnedOff: userTurnedOff,
                                                             audioRenditions: audio, subtitleRenditions: embedded,
                                                             externalSubtitles: external)
                self.finish(choice)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                MainActor.assumeIsolated {
                    if !self.isDone { print("[Languages] VLC hand-over: the native tracks could not be read in time") }
                    self.finish(nil)
                }
            }
        }

        /// `body` once the capture is done (at once when it is).
        func whenDone(_ body: @escaping (NativeTrackChoice?) -> Void) {
            if isDone { body(choice) } else { waiters.append(body) }
        }

        private func finish(_ choice: NativeTrackChoice?) {
            guard !isDone else { return }
            isDone = true
            self.choice = choice
            let waiting = waiters
            waiters = []
            waiting.forEach { $0(choice) }
        }
    }

    /// A choice handed from the native player to the VLC player that replaces it (the
    /// iPhone / iPad cover swaps its engine in place).
    final class HandOver {
        var choice: NativeTrackChoice?
    }

    @MainActor
    private static func capture(asset: AVAsset, selection: AVMediaSelection, userTurnedOff: Bool,
                                audioRenditions: [Rendition], subtitleRenditions: [Rendition],
                                externalSubtitles: [String: Subtitle]) async -> NativeTrackChoice? {
        var audio: SelectedOption?
        if let group = try? await asset.loadMediaSelectionGroup(for: .audible) {
            // AVKit's menu can leave the group "automatic" after the user's pick: the option
            // selected is still the one heard.
            if let option = selection.selectedMediaOption(in: group) ?? group.defaultOption {
                audio = await selectedOption(option, in: group)
            }
        }
        var legible: LegibleState?
        if let group = try? await asset.loadMediaSelectionGroup(for: .legible) {
            let option = selection.selectedMediaOption(in: group)
            var selected: SelectedOption?
            if let option { selected = await selectedOption(option, in: group) }
            legible = LegibleState(selected: selected, userTurnedOff: userTurnedOff,
                                   isExplicit: !selection.mediaSelectionCriteriaCanBeAppliedAutomatically(to: group))
        }
        guard audio != nil || legible != nil else { return nil }
        return make(audio: audio, audioRenditions: audioRenditions, legible: legible,
                    subtitleRenditions: subtitleRenditions, externalSubtitles: externalSubtitles)
    }

    @MainActor
    private static func selectedOption(_ option: AVMediaSelectionOption, in group: AVMediaSelectionGroup) async -> SelectedOption {
        let names = await PlaybackLanguagePreferences.loadNames(of: [option])
        let tag = option.extendedLanguageTag ?? option.locale?.identifier.replacingOccurrences(of: "_", with: "-")
        return SelectedOption(name: names[option], displayName: option.displayName, languageTag: tag,
                              position: group.options.firstIndex(of: option), optionCount: group.options.count,
                              isForcedOnly: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                                  || PlaybackLanguagePreferences.isForcedSubtitle(names[option] ?? option.displayName),
                              isMachineGenerated: PlaybackLanguagePreferences.isMachineGenerated(option))
    }
}
