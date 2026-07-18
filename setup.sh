#!/usr/bin/env bash
# Local setup / smoke check for OpenRouterForFoundationModels
set -euo pipefail

cd "$(dirname "$0")"

echo "==> Checking toolchain"
if ! command -v swift >/dev/null 2>&1; then
  echo "error: swift not found on PATH. Install Xcode 27 (or a Swift 6.2+ toolchain)." >&2
  exit 1
fi

echo "swift: $(command -v swift)"
swift --version
if command -v xcodebuild >/dev/null 2>&1; then
  echo "xcodebuild: $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
fi

echo ""
echo "==> swift build"
swift build

echo ""
echo "==> swift test --filter OpenRouterAPITests"
echo "    (portable suite — no OS 27 Foundation Models runtime required)"
swift test --filter OpenRouterAPITests

echo ""
echo "Done."
echo ""
echo "Notes:"
echo "  • Full package suite (OpenRouterForFoundationModelsTests) needs OS 27 SDKs/runtimes."
echo "  • Optional live smoke: OPENROUTER_API_KEY=… swift test --filter LiveOpenRouter"
echo "  • Demo app: open Examples/DemoApp/OpenRouterDemo.xcodeproj (iOS 27)"
echo "  • Copy .env.example → .env for local keys (never commit .env)"
