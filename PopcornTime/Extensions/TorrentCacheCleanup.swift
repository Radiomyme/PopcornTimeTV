

import Foundation
import Combine
import PopcornKit

/// Reclaim disk from the two caches that otherwise leak — especially after a
/// crash, and on BOTH the tvOS and iOS/macOS builds:
///
///   • torrent partials under `<streams folder>/Downloads/<hash>/`
///     (PTTorrentStreamer never cleans them itself), and
///   • remux fMP4 output under `<streams folder>/remux-XXXX/`
///     (RemuxPlayback only deletes its own folder on a clean `stop()`; a crash
///     orphans the whole remuxed copy — up to another ~14 GB for a 4K film,
///     which is why usage could hit ~2× the movie size).
///
/// Call this on app launch (tvOS `AppDelegate`, iOS `PopcornTimeApp.init`) and
/// before each new stream (`Media.play` on tvOS, `MediaDetailView.play` on
/// iOS). Safe before playback: the *new* remux folder is created afterwards and
/// any previous player was already torn down, so only orphans are removed.
///
/// The leftovers are out of the way when this returns (renamed aside:
/// `TorrentCachePurge.setAside`), and deleted right after on a background
/// queue — the main thread no longer enumerates and deletes thousands of
/// files at launch and between Play and the stream's start. Their space is
/// thus reclaimed a moment later: a caller that needs it at once (the retry
/// after a « not enough space » failure) passes `waitsForDeletion`.
///
/// The streams folder is `StreamStorageLocation.current`: the app's own
/// (the temporary folder on iOS / tvOS, a folder in Caches on the Mac), so
/// the purge never touches another app's files.
func purgeOrphanTorrentDownloads(waitsForDeletion: Bool = false) {
    let tmp = StreamStorageLocation.current
    TorrentCachePurge.setAside(in: tmp)
    let delete = {
        let freed = TorrentCachePurge.deleteSetAside(in: tmp)
        if freed > 0 {
            print("[Cache] purged stale torrent/remux caches (freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)))")
        }
    }
    if waitsForDeletion {
        // After any deletion already queued (they run one at a time).
        TorrentCachePurge.queue.sync(execute: delete)
    } else {
        TorrentCachePurge.queue.async(execute: delete)
    }
}

#if os(macOS)
/// Mac, at launch: deletes what 5.6.4 and earlier left in the shared
/// `$TMPDIR` (`StreamStorageLocation.legacyLeftovers`: their exact names
/// only, none written in the last half hour), off the main thread. Done
/// for good once nothing is left there.
func sweepLegacyStreamFolders() {
    let key = "legacyStreamFoldersSwept"
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    // Streams already go elsewhere: nothing in $TMPDIR is this version's.
    guard StreamStorageLocation.current.standardizedFileURL != tmp.standardizedFileURL else { return }
    TorrentCachePurge.queue.async {
        let found = StreamStorageLocation.legacyLeftovers(in: tmp, writtenBefore: Date(timeIntervalSinceNow: -30 * 60))
        var freed: Int64 = 0
        var left = found.recent
        for folder in found.stale {
            freed += TorrentCachePurge.allocatedSize(of: folder)
            do { try FileManager.default.removeItem(at: folder) } catch { left += 1 }
        }
        if freed > 0 || !found.stale.isEmpty {
            print("[Cache] old temporary stream folders: \(found.stale.count) deleted "
                  + "(\(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))), \(left) left")
        }
        if left == 0 { UserDefaults.standard.set(true, forKey: key) }
    }
}
#endif

/// « Clear Cache » on the Mac and the iPhone / iPad (the Apple TV has its
/// own, `AppDelegate.aggressivelyFreeDiskSpace`), and the clean before a
/// retry when a stream found the disk full: the streams' leftovers, the
/// artwork cache and the network caches. Never the offline downloads, the
/// preferences or the library.
enum AppCacheCleaner {

    /// Bytes the caches hold now (allocated: a stream's file is a hole at
    /// the film's size). Walks folders: off the main thread.
    static func measure() -> Int64 {
        var total = Int64(URLCache.shared.currentDiskUsage)
        if let artwork = ArtworkPipeline.shared.store?.cache { total += Int64(artwork.currentDiskUsage) }
        let streams = StreamStorageLocation.current
        let fm = FileManager.default
        for entry in (try? fm.contentsOfDirectory(atPath: streams.path)) ?? []
            where entry == "Downloads" || entry.hasPrefix("remux-") || entry.hasPrefix(TorrentCachePurge.trashPrefix) {
            total += TorrentCachePurge.allocatedSize(of: streams.appendingPathComponent(entry, isDirectory: true))
        }
        return total
    }

    /// Empties the caches; returns once their space is back. Off the main
    /// thread. `includingStreams` false while a stream plays: its folder is
    /// not a leftover.
    static func clear(includingStreams: Bool) {
        if includingStreams { purgeOrphanTorrentDownloads(waitsForDeletion: true) }
        URLCache.shared.removeAllCachedResponses()
        // Through its URLCache, which would otherwise keep its files open.
        ArtworkPipeline.shared.removeAllCachedData()
        print("[Cache] caches cleared" + (includingStreams ? "" : " (a stream plays: its folder kept)"))
    }
}

/// The Settings' « Clear Cache » row on the Mac and the iPhone / iPad: the
/// caches' size, measured off the main thread, and the clear
/// (`AppCacheCleaner`), as the Apple TV's row does.
@MainActor
final class AppCacheModel: ObservableObject {
    @Published private(set) var bytes: Int64?
    @Published private(set) var isClearing = false
    /// The bytes the last clear reclaimed, until its message is closed.
    @Published var reclaimed: Int64?
    /// A stream plays now: its folder is not cleared.
    private let streamsInUse: () -> Bool

    init(streamsInUse: @escaping () -> Bool) {
        self.streamsInUse = streamsInUse
    }

    /// The size, or "…" until it is measured.
    var sizeText: String { bytes.map(Self.format) ?? "…" }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    func measure() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let measured = AppCacheCleaner.measure()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.bytes = measured }
            }
        }
    }

    /// Clears, then sets `reclaimed` (measured before and after).
    func clear() {
        guard !isClearing else { return }
        isClearing = true
        let includingStreams = !streamsInUse()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let before = AppCacheCleaner.measure()
            AppCacheCleaner.clear(includingStreams: includingStreams)
            let after = AppCacheCleaner.measure()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.bytes = after
                    self?.isClearing = false
                    self?.reclaimed = max(0, before - after)
                }
            }
        }
    }
}
