import Foundation

/// The purge of what earlier streams left in the temporary directory —
/// torrent partials under `Downloads/<hash>/` and remux output under
/// `remux-XXXX/` (`purgeOrphanTorrentDownloads()`) — in two steps, so that
/// it no longer holds the main thread:
///
/// 1. `setAside`: every leftover is RENAMED into a `purged-<uuid>/` folder.
///    A rename on the same volume is immediate, and it is done when the
///    call returns: the stream that starts next finds neither its torrent's
///    previous folder nor an old HLS copy, and what it creates under the
///    same names is its own.
/// 2. `deleteSetAside`: those folders are deleted, off the main thread.
///
/// Before, the purge enumerated every file for its size (for one log line)
/// and deleted everything synchronously on the main thread, at launch and
/// between the press on Play and the stream's start: an HLS copy a crash
/// left holds thousands of segments. Deleting in the background without the
/// rename would not do: the next stream of the same torrent recreates the
/// very folder being deleted.
enum TorrentCachePurge {

    /// Name prefix of the folders the leftovers are moved into.
    static let trashPrefix = "purged-"

    /// Deletions run one at a time, off the main thread.
    static let queue = DispatchQueue(label: "popcorn.cache-purge", qos: .utility)

    /// Step 1. Returns the folder the leftovers of `temporaryDirectory` were
    /// moved into, nil when there was none.
    @discardableResult
    static func setAside(in temporaryDirectory: URL, fileManager fm: FileManager = .default) -> URL? {
        let trash = temporaryDirectory.appendingPathComponent(trashPrefix + UUID().uuidString, isDirectory: true)
        var moved = 0
        func move(_ source: URL, as name: String) {
            do {
                if moved == 0 { try fm.createDirectory(at: trash, withIntermediateDirectories: true) }
                try fm.moveItem(at: source, to: trash.appendingPathComponent(name))
                moved += 1
            } catch {
                // Not renamed (it should not happen within one volume):
                // deleted in place, as the purge always did.
                try? fm.removeItem(at: source)
            }
        }
        // Torrent partials: Downloads/<hash>/…
        let downloads = temporaryDirectory.appendingPathComponent("Downloads", isDirectory: true)
        for entry in (try? fm.contentsOfDirectory(atPath: downloads.path)) ?? [] {
            move(downloads.appendingPathComponent(entry), as: "Downloads-" + entry)
        }
        // Orphaned remux output: remux-XXXX/ (left when the player crashed
        // before `RemuxPlayback.stop()` ran).
        for entry in (try? fm.contentsOfDirectory(atPath: temporaryDirectory.path)) ?? [] where entry.hasPrefix("remux-") {
            move(temporaryDirectory.appendingPathComponent(entry), as: entry)
        }
        return moved > 0 ? trash : nil
    }

    /// Step 2. Deletes every `purged-*` folder of `temporaryDirectory` — this
    /// run's and any a crash left before it was deleted — and returns the
    /// bytes they held on disk.
    @discardableResult
    static func deleteSetAside(in temporaryDirectory: URL, fileManager fm: FileManager = .default) -> Int64 {
        var freed: Int64 = 0
        for entry in (try? fm.contentsOfDirectory(atPath: temporaryDirectory.path)) ?? [] where entry.hasPrefix(trashPrefix) {
            let folder = temporaryDirectory.appendingPathComponent(entry, isDirectory: true)
            freed += allocatedSize(of: folder, fileManager: fm)
            try? fm.removeItem(at: folder)
        }
        return freed
    }

    /// Allocated bytes, not logical sizes: a stream's file is created at its
    /// final size (a hole) and bounded storage punches out what it consumed
    /// — the logical size of a 13 GB film says nothing of what deleting it
    /// frees (verify-storage F4: "freed 13 GB" for 1-2 GB really freed).
    static func allocatedSize(of directory: URL, fileManager fm: FileManager = .default) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: keys)
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }
}

/// Where streams write: the folder that holds `Downloads/<hash>/` (the
/// torrent partials), `remux-XXXX/` (the remux output) and `purged-*`
/// (the purge's), and the only one the purge ever empties.
///
/// iOS and tvOS: the app's temporary folder, which the sandbox makes the
/// app's own. The Mac app is not sandboxed: its temporary folder is the
/// user's `$TMPDIR`, shared by every process of the user, where a purge of
/// `Downloads/` or `remux-*` could delete another app's files (or another
/// copy's stream). There streams go to the app's own folder in Caches,
/// next to its artwork cache: `~/Library/Caches/<bundle id>/Streams`.
enum StreamStorageLocation {

    /// The folder's name under the app's Caches folder (Mac).
    static let folderName = "Streams"

    /// The folder for these facts. `sharesTemporaryDirectory`: the
    /// temporary folder is not the app's own (an unsandboxed Mac app).
    static func root(temporaryDirectory: URL, caches: URL?, bundleIdentifier: String?,
                     sharesTemporaryDirectory: Bool) -> URL {
        guard sharesTemporaryDirectory, let caches, let bundleIdentifier, !bundleIdentifier.isEmpty else {
            return temporaryDirectory
        }
        return caches.appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// This process's folder, created when needed (the temporary folder if
    /// it cannot be).
    static let current: URL = {
        let fm = FileManager.default
        let temporary = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        #if os(macOS)
        // The app, not a test bundle (xctest keeps its files in the
        // temporary folder, as before).
        let shares = Bundle.main.bundleURL.pathExtension == "app"
        #else
        let shares = false
        #endif
        let root = Self.root(temporaryDirectory: temporary,
                             caches: fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
                             bundleIdentifier: Bundle.main.bundleIdentifier, sharesTemporaryDirectory: shares)
        guard root != temporary else { return temporary }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            return root
        } catch {
            print("[Cache] cannot create \(root.path) (\(error.localizedDescription)) — streams use the temporary folder")
            return temporary
        }
    }()

    /// The torrent partials' folder (PopcornTorrent's `Downloads`).
    static var downloads: URL { current.appendingPathComponent("Downloads", isDirectory: true) }

    // MARK: The Mac's old location

    /// Up to 5.6.4 the Mac app streamed into the shared `$TMPDIR`. What it
    /// left there is recognised by its exact names, never by a prefix
    /// alone: `Downloads/<16 hex>` (PopcornTorrent's folder: the first 16
    /// characters of an MD5), `remux-<8 hex>`, `purged-<UUID>`.
    static func isLegacyEntry(_ name: String, inDownloads: Bool) -> Bool {
        func hex(_ text: Substring, count: Int, uppercase: Bool) -> Bool {
            text.count == count && text.allSatisfy {
                $0.isASCII && $0.isHexDigit && (uppercase ? !$0.isLowercase : !$0.isUppercase)
            }
        }
        if inDownloads { return hex(Substring(name), count: 16, uppercase: false) }
        if name.hasPrefix("remux-") { return hex(name.dropFirst(6), count: 8, uppercase: true) }
        if name.hasPrefix(TorrentCachePurge.trashPrefix) {
            return UUID(uuidString: String(name.dropFirst(TorrentCachePurge.trashPrefix.count))) != nil
        }
        return false
    }

    /// The old location's leftovers in `temporaryDirectory`: those whose
    /// last write (the entry's or one of its files') is older than
    /// `before` — a copy of an older version streaming there now keeps its
    /// files — and how many recent ones were left.
    static func legacyLeftovers(in temporaryDirectory: URL, writtenBefore before: Date,
                                fileManager fm: FileManager = .default) -> (stale: [URL], recent: Int) {
        var candidates: [URL] = []
        let downloads = temporaryDirectory.appendingPathComponent("Downloads", isDirectory: true)
        for entry in (try? fm.contentsOfDirectory(atPath: downloads.path)) ?? [] where isLegacyEntry(entry, inDownloads: true) {
            candidates.append(downloads.appendingPathComponent(entry, isDirectory: true))
        }
        for entry in (try? fm.contentsOfDirectory(atPath: temporaryDirectory.path)) ?? [] where isLegacyEntry(entry, inDownloads: false) {
            candidates.append(temporaryDirectory.appendingPathComponent(entry, isDirectory: true))
        }
        var stale: [URL] = []
        var recent = 0
        for folder in candidates {
            if lastWrite(of: folder, fileManager: fm) < before { stale.append(folder) } else { recent += 1 }
        }
        return (stale, recent)
    }

    /// The latest modification date of `folder` and of everything in it.
    private static func lastWrite(of folder: URL, fileManager fm: FileManager) -> Date {
        let key = URLResourceKey.contentModificationDateKey
        var latest = (try? folder.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast
        if let items = fm.enumerator(at: folder, includingPropertiesForKeys: [key]) {
            for case let item as URL in items {
                if let date = try? item.resourceValues(forKeys: [key]).contentModificationDate, date > latest { latest = date }
            }
        }
        return latest
    }
}

/// What the app's caches hold on disk, in two parts (« Clear Cache »:
/// `AppCacheCleaner.measure`).
struct AppCacheUsage: Equatable, Sendable {
    /// Torrent partials (`Downloads/`) and remux copies (`remux-*`):
    /// a stream running now writes there.
    var streams: Int64 = 0
    /// The network and artwork caches, and what earlier purges set
    /// aside (`purged-*`): never a running stream's.
    var other: Int64 = 0

    /// The figure the Settings show: a running stream's folder is not
    /// cleared, so it is not counted.
    func total(includingStreams: Bool) -> Int64 {
        other + (includingStreams ? streams : 0)
    }

    /// Bytes a clear reclaimed. The streams' part only when they were set
    /// aside: kept, a stream's folder grows; and one that starts after
    /// the clear only lowers the figure, never below zero.
    static func reclaimed(before: AppCacheUsage, after: AppCacheUsage, streamsCleared: Bool) -> Int64 {
        max(0, before.other - after.other) + (streamsCleared ? max(0, before.streams - after.streams) : 0)
    }
}
