import Foundation
import AppKit
import SwiftUI
import PopcornKit

/// A stream of the Mac's player sheet that did not start, and what its
/// loading screen offers then (`MacStartFailureActions`). A full disk is
/// handled as on the Apple TV: the app's caches are freed and the same
/// release tried once more on its own; then a smaller release, another
/// try, or the Mac's storage settings.
struct MacStartFailure: Equatable {
    enum Kind: Equatable {
        /// Not enough free space (PopcornTorrent -4 / -5).
        case diskSpace
        /// Anything else but a season pack without the episode (that one has
        /// its own screen, `episodeNotInTorrent`).
        case other
    }

    let kind: Kind
    /// The release that failed: « Try Again » plays it again.
    let failed: Torrent
    /// The sentence under the title (disk space), nil: the status line says it all.
    let message: String?
    /// Disk space: a release of a lower resolution, nil when there is none.
    let smaller: Torrent?

    static func == (lhs: MacStartFailure, rhs: MacStartFailure) -> Bool {
        lhs.kind == rhs.kind && lhs.failed.url == rhs.failed.url && lhs.message == rhs.message
            && lhs.smaller?.url == rhs.smaller?.url
    }
}

/// The releases whose caches were freed after a disk-full failure, and
/// when: the automatic clean-and-retry happens once, not in a loop.
@MainActor
enum MacDiskFullAutoClean {
    private static var cleaned: [String: Date] = [:]
    /// A new failure of the same release within this time is the user's to handle.
    static let window: TimeInterval = 10 * 60

    /// True the first time for `key` (in `window`), and remembers it.
    static func claim(_ key: String, now: Date = Date()) -> Bool {
        cleaned = cleaned.filter { now.timeIntervalSince($0.value) < window }
        guard cleaned[key] == nil else { return false }
        cleaned[key] = now
        return true
    }
}

extension MacPlayerController {

    /// The stream's start failed (`StreamFailure`, its message): what the
    /// loading screen offers, or — the first time the disk is full — the
    /// app's caches freed and the same release again.
    func handleStartFailure(_ failure: StreamFailure, message: String) {
        // Before the picture only: a failure while a player runs keeps
        // today's handling (the loading screen is not on screen).
        guard player == nil, vlcURL == nil, let context = PlaybackStreamContext.of(streamer) else { return }
        let torrent = context.torrent
        switch failure {
        case .episodeNotInTorrent:
            return
        case .notEnoughSpace, .notEnoughSpaceForBoundedStorage:
            let key = context.media.id + "|" + MagnetLink.sourceKey(of: torrent.url)
            if onSwitch != nil, MacDiskFullAutoClean.claim(key) {
                freeSpaceAndRetry(torrent)
                return
            }
            statusLine = "DiskFull.Mac.Title".localized
            var detail: String?
            if case .notEnoughSpaceForBoundedStorage(let bytes) = failure, bytes > 0 { detail = message }
            startFailure = MacStartFailure(kind: .diskSpace, failed: torrent,
                                           message: detail ?? "DiskFull.Mac.Message".localized,
                                           smaller: StreamFailure.smallerRelease(than: torrent, in: context.sources))
        case .fileError, .other:
            startFailure = MacStartFailure(kind: .other, failed: torrent, message: nil, smaller: nil)
        }
    }

    /// Plays `torrent` in this sheet instead of this stream, which stops
    /// with its data deleted first (`MacPlayerView`'s switch). From the
    /// start this stream was given (a « Lighter version » switch's
    /// position, a « Resume »): not asked again. A failed start already had
    /// a peer, so the remembered release's patience has nothing left to do.
    func retryStream(with torrent: Torrent) {
        guard let onSwitch else { return }
        let start = decidedStart ?? 0
        print("[Player] start again with \(torrent.quality ?? "?")" + (start > 0 ? " at \(Int(start * 100)) %" : ""))
        onSwitch(torrent, start)
    }

    /// The Apple TV's first answer to a full disk: the app's caches freed
    /// (not another window's stream), then the same release again.
    private func freeSpaceAndRetry(_ torrent: Torrent) {
        print("[Player] not enough space — freeing the app's caches, then \(torrent.quality ?? "?") again")
        statusLine = "DiskFull.Freeing".localized
        // This failed stream's folder goes too; another window's does not.
        AppCacheCleaner.clear(unless: { Self.hasLiveStream(besides: self) }) { [weak self] _ in
            // Not when the sheet closed meanwhile.
            guard let self, !self.stopped, let torrent = PlaybackStreamContext.of(self.streamer)?.torrent else { return }
            self.retryStream(with: torrent)
        }
    }
}

/// The loading screen's buttons after a failed start (`MacStartFailure`):
/// disk space — the smaller release, the same one again, the Mac's storage
/// settings; anything else — another source when there is one, the same
/// one again.
struct MacStartFailureActions: View {
    let failure: MacStartFailure
    let hasAlternatives: Bool
    let retry: (Torrent) -> Void
    let chooseAnotherSource: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let message = failure.message {
                Text(verbatim: message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            HStack(spacing: 12) {
                switch failure.kind {
                case .diskSpace:
                    if let smaller = failure.smaller {
                        Button(retryTitle(smaller)) { retry(smaller) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                    Button("Try Again") { retry(failure.failed) }
                        .buttonStyle(.bordered)
                    Button("DiskFull.ManageStorage") { Self.openStorageSettings() }
                        .buttonStyle(.bordered)
                case .other:
                    if hasAlternatives {
                        Button(LoadingPhase.chooseAnotherSourceTitle, action: chooseAnotherSource)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                    Button("Try Again") { retry(failure.failed) }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(.top, 4)
    }

    /// « Try again in 720p » (the Apple TV's button).
    private func retryTitle(_ torrent: Torrent) -> String {
        guard let quality = torrent.quality else { return "DiskFull.RetryLower".localized }
        return String(format: "DiskFull.RetryIn".localized, quality)
    }

    /// System Settings › General › Storage (the Settings app if that page
    /// does not open).
    private static func openStorageSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage"),
           NSWorkspace.shared.open(url) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
