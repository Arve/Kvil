import Testing

@testable import MusicaPlayback

struct PlaybackQueueTests {
    @Test("QUE-001: albums can be queued, singles cannot")
    func singles() {
        var queue = PlaybackQueue()
        let results = [
            queue.add(album(1, count: 2)), queue.add(album(2, count: 1, isSingle: true)),
        ]
        #expect(results == [true, false])
        #expect(queue.upcoming.map(\.album.id) == [1])
    }

    @Test("PLAY-006: a single can be played")
    func playSingle() {
        var queue = PlaybackQueue()
        queue.play(album(2, count: 1, isSingle: true), at: 0)
        #expect(queue.current?.album.id == 2)
    }

    @Test("PLAY-002, QUE-003: playing another album keeps the queued ones")
    func playAnother() {
        var queue = PlaybackQueue()
        queue.play(album(1, count: 2), at: 0)
        queue.add(album(2, count: 2))
        queue.play(album(3, count: 2), at: 1)
        #expect(queue.current?.album.id == 3)
        #expect(queue.trackIndex == 1)
        #expect(queue.upcoming.map(\.album.id) == [2])
    }

    @Test("UI-038: the playing album comes before the queued ones, and an album can be there twice")
    func entries() {
        var queue = PlaybackQueue()
        #expect(queue.entries.isEmpty)
        queue.play(album(1, count: 1), at: 0)
        queue.add(album(2, count: 2))
        queue.add(album(1, count: 2))
        #expect(queue.entries.map(\.album.id) == [1, 2, 1])
        #expect(Set(queue.entries.map(\.id)).count == 3)
        queue.next()
        #expect(queue.entries.map(\.album.id) == [2, 1])
    }

    @Test("PLAY-001: next runs through the album, then the queue, then ends")
    func next() {
        var queue = PlaybackQueue()
        queue.play(album(1, count: 2), at: 0)
        queue.add(album(2, count: 1))
        var seen: [Int64] = []
        while let track = queue.currentTrack {
            seen.append(track.id)
            queue.next()
        }
        #expect(seen == [100, 101, 200])
        #expect(queue.current == nil)
    }

    @Test("PLAY-006: previous on the first track stays there, which restarts the album")
    func previous() {
        var queue = PlaybackQueue()
        queue.play(album(1, count: 3), at: 2)
        queue.previous()
        #expect(queue.trackIndex == 1)
        queue.previous()
        queue.previous()
        #expect(queue.trackIndex == 0)
    }

    @Test("PLAY-004: starting at a track includes the rest of the album and the queue")
    func remaining() {
        var queue = PlaybackQueue()
        queue.play(album(1, count: 3), at: 1)
        queue.add(album(2, count: 1))
        #expect(queue.remaining.map(\.track.id) == [101, 102, 200])
    }
}
