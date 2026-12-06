//
//  TorrentCachePurgeTests.swift
//  PopcornTimeTests
//
//  TorrentCachePurge: the leftovers of earlier streams are renamed out of the way at once and
//  deleted afterwards; a stream that starts in between keeps what it creates.
//

import XCTest
import Foundation

final class TorrentCachePurgeTests: CheckedTestCase {

    private var tmp: URL!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        tmp = fm.temporaryDirectory.appendingPathComponent("PopcornTimeTests-purge-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(at: tmp)
        super.tearDown()
    }

    private func write(_ path: String, bytes: Int = 4096) {
        let url = tmp.appendingPathComponent(path)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: url.path, contents: Data(repeating: 7, count: bytes))
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: tmp.appendingPathComponent(path).path) }

    private func entries(_ path: String = "") -> [String] {
        ((try? fm.contentsOfDirectory(atPath: tmp.appendingPathComponent(path).path)) ?? []).sorted()
    }

    func testLeftoversAreSetAsideThenDeleted() {
        write("Downloads/aaaa1111/Movie.2160p.mkv", bytes: 200_000)
        write("Downloads/bbbb2222/Show.S01E02.mkv")
        write("remux-4F2A/vseg0.m4s", bytes: 50_000)
        write("remux-4F2A/a0seg0.m4s")
        write("remux-9C01/master.m3u8")
        write("PopcornSubtitles/x/fr.srt")      // not a leftover of a stream
        write("notes-remux-1/keep.txt")         // "remux-" is a prefix, not a part of the name
        write("other.tmp")

        let trash = TorrentCachePurge.setAside(in: tmp)
        check(trash != nil && trash?.lastPathComponent.hasPrefix(TorrentCachePurge.trashPrefix) == true, "the leftovers are moved into a purged- folder")
        eq(entries("Downloads"), [], "Downloads/ is empty at once (the folder itself stays)")
        check(!exists("remux-4F2A") && !exists("remux-9C01"), "the remux folders are gone from the temporary directory at once")
        check(exists("PopcornSubtitles/x/fr.srt") && exists("notes-remux-1/keep.txt") && exists("other.tmp"), "nothing else is touched")
        eq(entries(trash?.lastPathComponent ?? "?"), ["Downloads-aaaa1111", "Downloads-bbbb2222", "remux-4F2A", "remux-9C01"],
           "everything waits in the purged- folder")

        // The next stream starts before the deletion ran — the same torrent, a new remux.
        write("Downloads/aaaa1111/Movie.2160p.mkv", bytes: 1000)
        write("remux-NEW1/vseg0.m4s")

        let freed = TorrentCachePurge.deleteSetAside(in: tmp)
        check(freed >= 250_000, "the bytes freed are counted (allocated sizes)", "\(freed)")
        check(entries().allSatisfy { !$0.hasPrefix(TorrentCachePurge.trashPrefix) }, "the purged- folder is deleted")
        check(exists("Downloads/aaaa1111/Movie.2160p.mkv") && exists("remux-NEW1/vseg0.m4s"),
              "what the new stream created — under the same names — is untouched")
        check(exists("PopcornSubtitles/x/fr.srt") && exists("other.tmp"), "nor anything else")
    }

    func testNothingToPurge() {
        write("other.tmp")
        check(TorrentCachePurge.setAside(in: tmp) == nil, "no leftover: nothing set aside")
        eq(entries(), ["other.tmp"], "…and no empty purged- folder left behind")
        eq(TorrentCachePurge.deleteSetAside(in: tmp), 0, "nothing to delete")
        // A temporary directory without a Downloads folder, or missing altogether.
        check(TorrentCachePurge.setAside(in: tmp.appendingPathComponent("missing")) == nil, "a missing directory is not an error")
    }

    func testAFolderLeftByACrashIsDeletedByTheNextPurge() {
        // The app died between the rename and the deletion.
        write("purged-OLD/Downloads-cccc3333/film.mkv", bytes: 30_000)
        check(TorrentCachePurge.setAside(in: tmp) == nil, "nothing new to set aside")
        check(TorrentCachePurge.deleteSetAside(in: tmp) >= 30_000, "the folder left behind is deleted with the others")
        check(!exists("purged-OLD"), "gone")
    }

    func testTwoPurgesInARow() {
        write("Downloads/aaaa1111/a.mkv")
        let first = TorrentCachePurge.setAside(in: tmp)
        write("Downloads/dddd4444/b.mkv")
        let second = TorrentCachePurge.setAside(in: tmp)
        check(first != nil && second != nil && first != second, "each purge has its own folder")
        TorrentCachePurge.deleteSetAside(in: tmp)
        eq(entries(), ["Downloads"], "both are deleted; Downloads/ stays, empty")
        eq(entries("Downloads"), [], "")
    }

    // MARK: The streams folder (StreamStorageLocation)

    func testTheMacStreamsIntoItsOwnFolder() {
        let temporary = URL(fileURLWithPath: "/var/folders/xy/T", isDirectory: true)
        let caches = URL(fileURLWithPath: "/Users/someone/Library/Caches", isDirectory: true)
        eq(StreamStorageLocation.root(temporaryDirectory: temporary, caches: caches, bundleIdentifier: "com.popcorntime.mac",
                                      sharesTemporaryDirectory: true).path,
           "/Users/someone/Library/Caches/com.popcorntime.mac/Streams", "the Mac: its own folder in Caches")
        eq(StreamStorageLocation.root(temporaryDirectory: temporary, caches: caches, bundleIdentifier: "com.popcorntime.mac.test",
                                      sharesTemporaryDirectory: true).path,
           "/Users/someone/Library/Caches/com.popcorntime.mac.test/Streams", "another build: another folder")
        eq(StreamStorageLocation.root(temporaryDirectory: temporary, caches: caches, bundleIdentifier: "tv.popcorn",
                                      sharesTemporaryDirectory: false), temporary, "a sandboxed app: its temporary folder")
        eq(StreamStorageLocation.root(temporaryDirectory: temporary, caches: caches, bundleIdentifier: nil,
                                      sharesTemporaryDirectory: true), temporary, "no bundle identifier: the temporary folder")
        eq(StreamStorageLocation.root(temporaryDirectory: temporary, caches: nil, bundleIdentifier: "com.popcorntime.mac",
                                      sharesTemporaryDirectory: true), temporary, "no Caches folder: the temporary folder")
    }

    func testOnlyTheOldVersionsExactNamesAreTheirs() {
        check(StreamStorageLocation.isLegacyEntry("0123456789abcdef", inDownloads: true), "a torrent's folder")
        check(!StreamStorageLocation.isLegacyEntry("0123456789ABCDEF", inDownloads: true), "upper case: not PopcornTorrent's")
        check(!StreamStorageLocation.isLegacyEntry("0123456789abcde", inDownloads: true), "15 characters")
        check(!StreamStorageLocation.isLegacyEntry("Some Film (2020)", inDownloads: true), "another app's download")
        check(StreamStorageLocation.isLegacyEntry("remux-4F2A9C01", inDownloads: false), "a remux folder")
        check(!StreamStorageLocation.isLegacyEntry("remux-4f2a9c01", inDownloads: false), "lower case: not the app's")
        check(!StreamStorageLocation.isLegacyEntry("remux-cache", inDownloads: false), "another app's remux- folder")
        check(!StreamStorageLocation.isLegacyEntry("remux-4F2A", inDownloads: false), "too short")
        check(StreamStorageLocation.isLegacyEntry("purged-" + UUID().uuidString, inDownloads: false), "a purge's folder")
        check(!StreamStorageLocation.isLegacyEntry("purged-old", inDownloads: false), "not a UUID")
        check(!StreamStorageLocation.isLegacyEntry("Downloads", inDownloads: false), "never the Downloads folder itself")
    }

    func testTheOldLocationsLeftoversSpareRecentWrites() {
        write("Downloads/0123456789abcdef/Film.mkv")
        write("Downloads/fedcba9876543210/Show.mkv")
        write("Downloads/My Download/file.zip")         // another app's
        write("remux-4F2A9C01/vseg0.m4s")
        write("remux-ABCDEF12/vseg0.m4s")
        write("remux-cache/x")                          // another app's
        write("purged-" + UUID().uuidString + "/Downloads-aaaa/film.mkv")
        let old = Date(timeIntervalSinceNow: -3600)
        for path in ["Downloads/0123456789abcdef", "Downloads/0123456789abcdef/Film.mkv", "remux-4F2A9C01",
                     "remux-4F2A9C01/vseg0.m4s"] {
            try? fm.setAttributes([.modificationDate: old], ofItemAtPath: tmp.appendingPathComponent(path).path)
        }
        for entry in entries() where entry.hasPrefix("purged-") {
            for path in [entry, entry + "/Downloads-aaaa", entry + "/Downloads-aaaa/film.mkv"] {
                try? fm.setAttributes([.modificationDate: old], ofItemAtPath: tmp.appendingPathComponent(path).path)
            }
        }
        let found = StreamStorageLocation.legacyLeftovers(in: tmp, writtenBefore: Date(timeIntervalSinceNow: -1800))
        eq(found.stale.map(\.lastPathComponent).map { $0.hasPrefix("purged-") ? "purged-*" : $0 }.sorted(),
           ["0123456789abcdef", "purged-*", "remux-4F2A9C01"], "the old version's folders not written for half an hour")
        eq(found.recent, 2, "a stream of an older copy writing now keeps its folders")
        eq(StreamStorageLocation.legacyLeftovers(in: tmp.appendingPathComponent("missing"), writtenBefore: Date()).stale.count, 0,
           "a missing folder is not an error")
    }

    // MARK: « Clear Cache »'s figures (AppCacheUsage)

    func testClearCacheLeavesARunningStreamOutOfItsFigures() {
        let usage = AppCacheUsage(streams: 12_000, other: 250)
        eq(usage.total(includingStreams: true), 12_250, "no stream runs: everything is offered")
        eq(usage.total(includingStreams: false), 250, "a film plays: its folder is not counted")
        let cleared = AppCacheUsage.reclaimed(before: usage, after: AppCacheUsage(streams: 0, other: 10), streamsCleared: true)
        eq(cleared, 12_240, "streams set aside: both parts reclaimed")
        let kept = AppCacheUsage.reclaimed(before: usage, after: AppCacheUsage(streams: 14_000, other: 10), streamsCleared: false)
        eq(kept, 240, "a film plays: only the caches, its growing folder left out")
        let started = AppCacheUsage.reclaimed(before: usage, after: AppCacheUsage(streams: 20_000, other: 0), streamsCleared: true)
        eq(started, 250, "a stream started right after the clear: never a negative part")
    }
}
