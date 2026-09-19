# Contributing

## Setup

- **Xcode 27** / Swift 6.2+
- **OS 27** SDKs for Foundation Models server-side provider APIs
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you edit `Examples/DemoApp/project.yml`

```sh
swift build
swift test --skip LiveOpenRouter
```

Bridge tests require an OS 27 runtime. See [Docs/Testing.md](Docs/Testing.md).

## Layout

| Path | Role |
| --- | --- |
| `Sources/OpenRouterAPI` | No FoundationModels dependency |
| `Sources/OpenRouterForFoundationModels` | Protocol bridge + catalog |
| `Examples/OpenRouterExample` | CLI |
| `Examples/DemoApp` | **OpenRouterDemo** iOS 27 app |
| `Docs/` | Full guides — start at [Docs/README.md](Docs/README.md) |

Prefer unit tests with `MockTransport` over live network.

## Demo

```sh
open Examples/DemoApp/OpenRouterDemo.xcodeproj
# or regenerate after project.yml changes:
cd Examples/DemoApp && xcodegen generate
```

The demo links the **local** package at the repo root. See [Docs/DemoApp.md](Docs/DemoApp.md).

If you change public APIs, update:

1. Unit tests  
2. OpenRouterDemo (compile + relevant tab)  
3. [Docs/FeatureMatrix.md](Docs/FeatureMatrix.md) + `FeatureMatrix.swift`  
4. README / Docs as needed  

Full process: [Docs/MAINTENANCE.md](Docs/MAINTENANCE.md).

## Commits

Use short, focused commits. Do **not** commit API keys, `.env` / `secrets/`, `.build/`, `xcuserdata/`, or Keychain exports.

### Public repository policy

Do not publish credentials, local agent instructions/configuration, orchestration or harness tooling, prompts, internal audit/review records, machine-specific details, or execution logs. These must remain untracked and ignored. Review the exact staged files and release artifacts before every push. Run `python3 .github/scripts/check_publication.py --staged` before committing and `python3 .github/scripts/check_publication.py --history` before pushing. See [Docs/Publishing.md](Docs/Publishing.md).

## PR checklist

See [`.github/PULL_REQUEST_TEMPLATE.md`](.github/PULL_REQUEST_TEMPLATE.md).
