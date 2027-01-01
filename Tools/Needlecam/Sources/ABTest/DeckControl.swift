import Observation

/// What the user does with the music, for every kind of window.
@MainActor
@Observable
final class DeckControl {
    var deck: Deck? {
        didSet {
            oldValue?.stop()
            (start, target, isPlaying) = (nil, nil, false)
            deck?.volume = volume
            deck?.isHalfSpeed = isHalfSpeed
            clock.reset()
        }
    }
    private(set) var isPlaying = false
    /// For the line and the text. The pictures get theirs directly.
    private(set) var seconds = 0.0
    var volume = 0.5 { didSet { deck?.volume = volume } }
    /// Kept from test to test.
    var isHalfSpeed = false { didSet { deck?.isHalfSpeed = isHalfSpeed } }
    @ObservationIgnored private var clock = SmoothClock()
    /// Where the music was when the user began to scratch.
    @ObservationIgnored private var start: Double?
    /// Where the user points on the line.
    @ObservationIgnored private var target: Double?

    var duration: Double { deck?.duration ?? 0 }

    /// The music played to its end.
    @ObservationIgnored var ended: () -> Void = {}

    /// Once for each picture on the screen. All views get the same moment.
    func tick(_ views: [any VersionView], at time: Double) {
        let moment = clock.step(deck?.moment ?? Moment(seconds: 0, speed: 0), at: time)
        for view in views { view.show(moment) }
        if abs(moment.seconds - seconds) > 0.05 { seconds = moment.seconds }
        let plays = deck?.isPlaying ?? false
        let isOver = isPlaying && !plays && moment.seconds > duration - 0.1
        if plays != isPlaying { isPlaying = plays }
        if isOver { ended() }
    }

    func togglePlay() { deck?.isPlaying.toggle() }
    func jump(to seconds: Double) {
        deck?.jump(to: seconds)
        self.seconds = seconds
    }
    func skip(_ by: Double) {
        guard let deck else { return }
        deck.jump(to: deck.moment.seconds + by)
    }
    /// A hand on a picture. One screen point is a hundredth of a second.
    func scratch(_ points: Double) {
        guard let deck else { return }
        let from = start ?? deck.moment.seconds
        start = from
        deck.hold(at: from + points * 0.01)
    }
    /// A hand on the line. Far away, the music is simply there. Near, it is heard on the way.
    func move(to seconds: Double) {
        guard let deck else { return }
        if abs(seconds - deck.moment.seconds) > 2 { deck.jump(to: seconds) }
        deck.hold(at: seconds)
        target = seconds
    }
    func letGo() {
        deck?.release()
        // A quick click lets go before the music has come all the way.
        if let target { deck?.jump(to: target) }
        (start, target) = (nil, nil)
    }
}
