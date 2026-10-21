# Testing

The package and its tests require Xcode 27 and a macOS 27 host. Filtering tests selects which tests run; SwiftPM still compiles and links the complete package.

## Offline tests

```sh
swift build
swift test   # LiveOpenRouter is disabled unless OPENROUTER_API_KEY is set
```

The API suite covers wire formats, SSE parsing, catalog decoding, HTTP transport, headers, `Retry-After`, and errors. The bridge suite covers capabilities, request translation, schemas, tools, images, reasoning, and FoundationModels sessions using synthetic transport. No credentials are required.

Session suites (`SessionCompatibilityTests`, `AgenticSessionTests`) drive a real `LanguageModelSession` through the public transport hook, so the framework builds the production `OpenRouterExecutor` from its configuration. They cover: the README quick start with tools, schema and fixed reasoning on an id-only model; `tool_call_id` replay; two parallel calls; transcripts trimmed by the host (orphan call, orphan result); usage and cost over two tool rounds and two turns; fragmented reasoning replayed as merged blocks; and error mapping per status (429 + `Retry-After`, 408, moderation 403, plain 403, 401, 402, 502, in-stream `content_filter` and timeout codes). `EventTranslatorTests` assert translated events by value (tool-call buffering, parallel calls, usage placement, reasoning merge).

Not covered offline: provider acceptance of replayed reasoning blocks, strict schemas with optional properties, mid-stream cancellation, images through a session.

## Testing an app that uses the package

Hosts can run their own sessions against scripted replies with no network:

```swift
@_spi(Testing) import OpenRouterForFoundationModels

let transport = ScriptedOpenRouterTransport(replies: [.sse([#"{"choices":[{"delta":{"content":"ok"}}]}"#])])
let model = OpenRouterLanguageModel(name: "vendor/model", auth: .apiKey("test"), transport: transport)
let session = LanguageModelSession(model: model, tools: tools)
_ = try await session.respond(to: "…")
let body = try await transport.requestJSON(at: 0)        // [String: any Sendable]
let headers = await transport.requests[0].allHTTPHeaderFields
```

`Reply.sse(_:)` frames each payload as `data: …` and appends `data: [DONE]`; `Reply.error(status:body:headers:)` scripts an HTTP failure (for example `Retry-After`). Requests beyond the script fail with `RepliesExhausted`.

## Supported platform builds

```sh
for platform in iOS watchOS visionOS; do
  xcodebuild -scheme OpenRouterForFoundationModels \
    -destination "generic/platform=$platform" \
    -derivedDataPath ".build/$platform" CODE_SIGNING_ALLOWED=NO build
done
```

## Demo and simulator tests

```sh
xcodebuild -project Examples/DemoApp/OpenRouterDemo.xcodeproj \
  -scheme OpenRouterDemo -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/demo CODE_SIGNING_ALLOWED=NO build
```

Package runtime tests use scheme `OpenRouterForFoundationModels-Package` and an installed OS 27 simulator. The library scheme alone does not contain test configurations. Exclude `OpenRouterForFoundationModelsTests/LiveOpenRouterTests` from offline simulator runs. Verify nonzero test counts in the result bundle.

SDK compilation does not establish simulator or signed-device behavior. See the release notes for validation performed for each version.

## Optional live tests

Supply `OPENROUTER_API_KEY` securely through the environment, then run:

```sh
swift test --filter LiveOpenRouter
```

Never commit credentials. Live tests depend on provider availability and may incur API charges. Offline tests do not establish provider acceptance, billing, or model quality.

## CI and contributions

CI records its toolchain versions and requires package tests, supported platform builds, and the demo build. Prefer synthetic fixtures for regressions and keep network tests opt-in. Update the public API documentation and demo when behavior changes.
