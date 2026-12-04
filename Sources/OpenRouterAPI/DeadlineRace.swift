import Foundation
import Synchronization

/// Runs an operation for at most a number of seconds.
///
/// At the limit the operation's task is cancelled and `URLError(.timedOut)`
/// is thrown at once: the caller never waits for an operation (a transport)
/// that ignores cancellation. Cancelling the caller cancels the operation and
/// throws `CancellationError`.
enum DeadlineRace {
  static func run<T: Sendable>(
    seconds: TimeInterval,
    _ operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let gate = Gate<T>()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        gate.start(continuation)
        let work = Task {
          do {
            gate.finish(.success(try await operation()))
          } catch {
            gate.finish(.failure(error))
          }
        }
        let timer = Task {
          try? await Task.sleep(for: .seconds(max(0, seconds)))
          guard !Task.isCancelled else { return }
          gate.finish(.failure(URLError(.timedOut)))
        }
        gate.attach([work, timer])
      }
    } onCancel: {
      gate.finish(.failure(CancellationError()))
    }
  }

  /// The first result wins; the rest are dropped and every task cancelled.
  private final class Gate<T: Sendable>: Sendable {
    private struct State {
      var continuation: CheckedContinuation<T, Error>?
      var result: Result<T, Error>?
      var tasks: [Task<Void, Never>] = []
      var resumed = false
    }

    private let state = Mutex(State())

    func start(_ continuation: CheckedContinuation<T, Error>) {
      let early: Result<T, Error>? = state.withLock { state in
        if let result = state.result {
          state.resumed = true
          return result
        }
        state.continuation = continuation
        return nil
      }
      if let early { continuation.resume(with: early) }
    }

    func attach(_ tasks: [Task<Void, Never>]) {
      let finished = state.withLock { state in
        state.tasks += tasks
        return state.result != nil
      }
      if finished { tasks.forEach { $0.cancel() } }
    }

    func finish(_ result: Result<T, Error>) {
      let (continuation, tasks): (CheckedContinuation<T, Error>?, [Task<Void, Never>]) =
        state.withLock { state in
          guard state.result == nil else { return (nil, []) }
          state.result = result
          let tasks = state.tasks
          guard !state.resumed, let continuation = state.continuation else { return (nil, tasks) }
          state.resumed = true
          state.continuation = nil
          return (continuation, tasks)
        }
      tasks.forEach { $0.cancel() }
      continuation?.resume(with: result)
    }
  }
}
