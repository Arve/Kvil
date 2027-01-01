/// The sound reports its place in portions, a little unevenly. This moves evenly and stays close to it.
struct SmoothClock {
    private var last: (seconds: Double, time: Double)?

    mutating func step(_ moment: Moment, at time: Double) -> Moment {
        var seconds = moment.seconds
        if let last, time >= last.time, time - last.time < 0.2 {
            let expected = last.seconds + moment.speed * (time - last.time)
            let error = moment.seconds - expected
            // A jump, or a picture that stands still, is shown as it is.
            if abs(error) < 0.06, moment.speed != 0 { seconds = expected + error * 0.08 }
        }
        last = (seconds, time)
        return Moment(seconds: seconds, speed: moment.speed)
    }
    mutating func reset() { last = nil }
}
