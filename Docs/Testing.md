# Testing

The package and its tests require Xcode 27 and a macOS 27 host. Filtering tests selects which tests run; SwiftPM still compiles and links the complete package.

## Offline tests

```sh
swift build
swift test --skip LiveOpenRouter
```

The API suite covers wire formats, SSE parsing, catalog decoding, HTTP transport, headers, and errors. The bridge suite covers capabilities, request translation, schemas, tools, images, reasoning, and FoundationModels sessions using synthetic transport. No credentials are required.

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
