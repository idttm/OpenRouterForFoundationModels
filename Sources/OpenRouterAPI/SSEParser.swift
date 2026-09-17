import Foundation

/// Parses a `text/event-stream` byte stream into JSON payload strings.
///
/// Frames are one or more `data:` lines terminated by a blank line. Comment
/// lines (`:`) and `event:`/`id:`/`retry:` are ignored — OpenRouter uses the
/// JSON payload itself (OpenAI chat chunk shape).
enum SSEParser {
  /// Consecutive non-API decode failures allowed before aborting the stream.
  static let maxConsecutiveDecodeFailures = 8

  static func payloads(
    from bytes: AsyncThrowingStream<UInt8, Error>
  ) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          var data = ""
          var receivedDone = false

          /// Flushes the current SSE data field. Returns `true` when the
          /// terminal marker was observed so the upstream byte iterator can
          /// be abandoned immediately.
          func flush() -> Bool {
            guard !data.isEmpty else { return false }
            let payload = data
            data = ""
            if payload == "[DONE]" {
              receivedDone = true
              continuation.finish()
              // Mark this consuming task cancelled before abandoning the
              // input iterator. AsyncThrowingStream uses consumer task
              // cancellation to terminate a URLSession-backed upstream.
              withUnsafeCurrentTask { task in task?.cancel() }
              return true
            }
            continuation.yield(payload)
            return false
          }
          func handle(_ line: String) -> Bool {
            if line.isEmpty {
              return flush()
            } else if line.hasPrefix(":") {
              return false
            } else if line.hasPrefix("data:") {
              let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
              data += data.isEmpty ? payload : "\n" + payload
            }
            return false
          }

          // Buffer into larger chunks when the transport yields many small pieces.
          var line: [UInt8] = []
          line.reserveCapacity(256)
          var previousByteWasCR = false
          var iterator = bytes.makeAsyncIterator()
          while let byte = try await iterator.next() {
            try Task.checkCancellation()
            switch byte {
            case UInt8(ascii: "\n") where previousByteWasCR:
              previousByteWasCR = false
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
              previousByteWasCR = byte == UInt8(ascii: "\r")
              if handle(String(decoding: line, as: UTF8.self)) {
                break
              }
              line.removeAll(keepingCapacity: true)
            default:
              previousByteWasCR = false
              line.append(byte)
            }
            if receivedDone { break }
          }

          if receivedDone {
            // Task cancellation is observed by AsyncThrowingStream.next(),
            // not by merely dropping a retained iterator. Enter next once in
            // the cancelled task so the transport's termination hook runs.
            _ = try? await iterator.next()
          }

          if !receivedDone && !line.isEmpty {
            _ = handle(String(decoding: line, as: UTF8.self))
          }
          if !receivedDone {
            _ = flush()
            continuation.finish()
          }
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  static func chunks(
    from bytes: AsyncThrowingStream<UInt8, Error>
  ) -> AsyncThrowingStream<StreamChunk, Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          let decoder = JSONDecoder()
          var yielded = 0
          var consecutiveDecodeFailures = 0
          for try await payload in payloads(from: bytes) {
            try Task.checkCancellation()
            do {
              let chunk = try decoder.decode(StreamChunk.self, from: Data(payload.utf8))
              try chunk.throwIfError()
              consecutiveDecodeFailures = 0
              yielded += 1
              continuation.yield(chunk)
            } catch let error as APIError {
              throw error
            } catch is CancellationError {
              throw CancellationError()
            } catch {
              consecutiveDecodeFailures += 1
              if consecutiveDecodeFailures >= maxConsecutiveDecodeFailures {
                throw APIError(
                  kind: .api,
                  message: "Stream contained too many undecodable SSE payloads.",
                  statusCode: nil
                )
              }
              // Skip a few malformed intermediate frames.
              continue
            }
          }
          if yielded == 0 {
            throw APIError(
              kind: .api,
              message: "Stream ended without any decodable chat chunks.",
              statusCode: nil
            )
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
