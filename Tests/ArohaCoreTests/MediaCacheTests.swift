import Foundation
import Testing
@testable import ArohaCore

private func tempCache(memoryLimit: Int = 48 << 20) -> (MediaCache, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-cache-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("cache.sqlite")
    return (MediaCache(fileURL: url, memoryLimit: memoryLimit), url)
}

@Test func cacheRoundTripPersists() {
    let (cache, url) = tempCache()
    let item = MediaItem(ref: ItemRef(serverId: "s", itemId: "1"), kind: .movie, title: "电影")
    cache.store([item], key: "s/home")
    #expect(cache.value([MediaItem].self, key: "s/home")?.first?.title == "电影")
    cache.flush()
    // A fresh instance on the same file reads it from disk.
    let again = MediaCache(fileURL: url)
    #expect(again.value([MediaItem].self, key: "s/home")?.first?.ref.itemId == "1")
    #expect((again.age(key: "s/home") ?? 99) < 5)
    #expect(again.age(key: "missing") == nil)
    #expect(again.value([MediaItem].self, key: "missing") == nil)
    #expect(cache.sizeOnDisk > 0)
}

@Test func cacheRemovePrefixAndClear() {
    let (cache, _) = tempCache()
    cache.store(1, key: "a/x"); cache.store(2, key: "a/y"); cache.store(3, key: "b/x")
    cache.flush()
    cache.remove(prefix: "a/")
    cache.flush()
    cache.purgeMemory()
    #expect(cache.value(Int.self, key: "a/x") == nil)
    #expect(cache.value(Int.self, key: "a/y") == nil)
    #expect(cache.value(Int.self, key: "b/x") == 3)
    cache.clearAll()
    #expect(cache.value(Int.self, key: "b/x") == nil)
}

@Test func cacheLRUEvictsToDiskOnly() {
    let (cache, _) = tempCache(memoryLimit: 10_000)
    let blob = String(repeating: "x", count: 3_000)
    for i in 0..<10 { cache.store(blob, key: "k\(i)") }
    cache.flush()
    // Early keys left memory but are still on disk.
    for i in 0..<10 { #expect(cache.value(String.self, key: "k\(i)") == blob) }
}

@Test func cacheConcurrentAccess() async {
    let (cache, _) = tempCache()
    await withTaskGroup(of: Void.self) { g in
        for i in 0..<50 {
            g.addTask {
                cache.store(i, key: "c/\(i % 7)")
                _ = cache.value(Int.self, key: "c/\(i % 5)")
            }
        }
    }
    cache.flush()
    cache.purgeMemory()
    #expect(cache.value(Int.self, key: "c/0") != nil)
}

@Test func cacheRemovePrefixUTF8AndNoResurrection() {
    let (cache, _) = tempCache()
    cache.store(1, key: "中文/a")
    cache.store(2, key: "中文/b")
    cache.store(3, key: "中文字/c")
    cache.store(4, key: "其他/d")
    cache.flush()

    // Immediate read right after remove(prefix:) — even before flush() — must not resurrect from disk.
    cache.remove(prefix: "中文/")
    #expect(cache.value(Int.self, key: "中文/a") == nil)
    #expect(cache.value(Int.self, key: "中文/b") == nil)

    cache.flush()
    cache.purgeMemory()
    #expect(cache.value(Int.self, key: "中文/a") == nil)
    #expect(cache.value(Int.self, key: "中文/b") == nil)
    #expect(cache.value(Int.self, key: "中文字/c") == 3)
    #expect(cache.value(Int.self, key: "其他/d") == 4)
    #expect(MediaCache.prefixUpperBound("a/") == "a0")
    #expect(MediaCache.prefixUpperBound("中文/") == "中文0")
}

@Test func cacheValueAsyncMemoryHitAndDiskMiss() async {
    let (cache, _) = tempCache()
    let item = MediaItem(ref: ItemRef(serverId: "s", itemId: "async1"), kind: .movie, title: "异步缓存")
    cache.store([item], key: "s/async")
    // Fast-path memory hit
    let hit = await cache.valueAsync([MediaItem].self, key: "s/async")
    #expect(hit?.first?.title == "异步缓存")

    cache.flush()
    cache.purgeMemory()
    // Background SQLite + JSONDecoder miss path
    let fromDisk = await cache.valueAsync([MediaItem].self, key: "s/async")
    #expect(fromDisk?.first?.ref.itemId == "async1")

    cache.remove(prefix: "s/")
    let removed = await cache.valueAsync([MediaItem].self, key: "s/async")
    #expect(removed == nil)
}
