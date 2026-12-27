import Foundation
import Network
import os

/// A TCP connection with async calls. Used by both the server and the client.
final class Connection: Sendable {
    let raw: NWConnection

    init(_ raw: NWConnection) { self.raw = raw }

    /// Fails at once where the system would rather wait, such as without permission to use the
    /// local network.
    func open(on queue: DispatchQueue) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            let once = Once(done)
            raw.stateUpdateHandler = { [raw] state in
                switch state {
                case .ready: once.finish(.success(()))
                case .waiting(let error), .failed(let error):
                    once.finish(.failure(error))
                    raw.cancel()
                case .cancelled:
                    raw.stateUpdateHandler = nil
                    once.finish(.failure(CancellationError()))
                default: break
                }
            }
            raw.start(queue: queue)
        }
    }

    /// A connection that breaks just as it opens reports more than one result. Only the first counts,
    /// because a second one would crash.
    final class Once: Sendable {
        private let waiting: OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>

        init(_ waiting: CheckedContinuation<Void, any Error>) {
            self.waiting = OSAllocatedUnfairLock(initialState: waiting)
        }
        func finish(_ result: Result<Void, any Error>) {
            let first = waiting.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }
            first?.resume(with: result)
        }
    }

    /// Nil at the end.
    func receive() async throws -> Data? {
        try await withCheckedThrowingContinuation { done in
            raw.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isEnd, error in
                if let data, !data.isEmpty {
                    done.resume(returning: data)
                } else if let error {
                    done.resume(throwing: error)
                } else {
                    done.resume(returning: isEnd ? nil : Data())
                }
            }
        }
    }

    /// Returns when the data has been handed on, so a slow reader slows the sender.
    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            raw.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                })
        }
    }

    func close() { raw.cancel() }
}

/// The first line and the fields of a request or an answer.
struct HTTPHead: Sendable {
    static let limit = 32_768
    var line: [String]
    /// Names in lower case.
    var fields: [String: String]

    /// Nil until the whole head has arrived. Then `data` keeps only what follows it.
    init?(from data: inout Data) throws {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > Self.limit { throw HTTPError.malformed }
            return nil
        }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self)
            .components(separatedBy: "\r\n")
        line = lines[0].split(separator: " ", maxSplits: 2).map(String.init)
        guard line.count >= 2 else { throw HTTPError.malformed }
        fields = [:]
        for field in lines.dropFirst() {
            guard let colon = field.firstIndex(of: ":") else { continue }
            fields[field[..<colon].lowercased()] =
                field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        data = Data(data[end.upperBound...])
    }
}

public enum HTTPError: Error { case malformed, tooLarge, timedOut }
