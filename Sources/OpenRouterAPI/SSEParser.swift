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
          func flush() {
            guard !data.isEmpty else { return }
            let payload = data
            data = ""
            if payload == "[DONE]" { return }
            continuation.yield(payload)
          }
          func handle(_ line: String) {
            if line.isEmpty {
              flush()
            } else if line.hasPrefix(":") {
              return
            } else if line.hasPrefix("data:") {
              let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
              data += data.isEmpty ? payload : "\n" + payload
            }
          }

          // Buffer into larger chunks when the transport yields many small pieces.
          var line: [UInt8] = []
          line.reserveCapacity(256)
          var previousByteWasCR = false
          for try await byte in bytes {
            try Task.checkCancellation()
            switch byte {
            case UInt8(ascii: "\n") where previousByteWasCR:
              previousByteWasCR = false
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
              previousByteWasCR = byte == UInt8(ascii: "\r")
              handle(String(decoding: line, as: UTF8.self))
              line.removeAll(keepingCapacity: true)
            default:
              previousByteWasCR = false
              line.append(byte)
            }
          }
          if !line.isEmpty {
            handle(String(decoding: line, as: UTF8.self))
          }
          flush()
          continuation.finish()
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
              if let err = chunk.choices.first?.error, let message = err.message {
                throw APIError(
                  kind: .api,
                  message: message,
                  statusCode: err.code
                )
              }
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
