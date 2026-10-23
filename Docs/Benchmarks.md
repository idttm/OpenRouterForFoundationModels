# Benchmarks

How well an agent does with this package, compared with a hand-written agent
loop on the same model, requests and tools.

**Result (2026-10-22, package 0.3.0, `deepseek/deepseek-v4.1-flash-1017`).**
The package matched the hand-written loop. Hard multi-step set: 0.895 and
1.000 for the package, 0.947, 0.947 and 0.895 for the loop. Connector set:
16/16 on both paths in every run. Everyday set: 0.974 on both paths.

To run a public set of the same kinds of request yourself, see
[Reproduce](#reproduce). The scenarios there are invented, so the numbers will differ.

## What was measured

- **Where.** The requests came from a production iOS assistant app, which is
  private. This page does not publish the app, its prompt, its tool
  definitions or its data.
- **Two paths, same inputs.** Each path got the same requests, the same tools,
  the same tool-result text and the same model through OpenRouter:
  - (a) the app's hand-written agent loop, which calls the Chat Completions
    API itself;
  - (b) this package, an `OpenRouterLanguageModel` driven by Apple's
    `LanguageModelSession` under the Foundation Models server-model protocol.
    The framework runs the tool loop, and the package translates each step.
- **Scoring.** The same automatic checker scored both paths. A request passed
  when it called the right tools with the right key arguments and its reply
  said what it had to.
- **Tools.** Tools answered at once from fixtures, so latency covers the model,
  the network and the framework.
- **Environment.** iOS 27 simulator, Xcode 27.1 RC, OpenRouter. Measured on
  2026-10-22. The rows with the per-step policy use package 0.3.0; the
  "before" row is the package without a step policy. The everyday-set cost
  figures come from earlier runs.
- **Model.** `deepseek/deepseek-v4.1-flash-1017` on both paths.

### Request sets

| Set | Size | What it contains |
| --- | --- | --- |
| Hard | 19 | Multi-step requests: multi-tool chains, two services in one question, read then write, prompt injection inside a tool result, honesty (no false "saved"), tool errors and limits, ambiguity (offer choices), follow-ups that rely on the previous turn's tool result |
| Connector | 16 | Read-only questions to a notes service, an issue tracker and a code-hosting service |
| Everyday | 39 | Everyday assistant requests |

## Results

### Hard set (19 requests): pass rate per run

One request is 0.053.

| Configuration | Runs | Mean |
| --- | --- | --- |
| Hand-written loop | 0.947 (18/19), 0.947 (18/19), 0.895 (17/19) | 0.930 |
| Package, before the per-step policy and the fidelity fixes | 0.842 (16/19), 0.789 (15/19), 0.842 (16/19), 0.789 (15/19) | 0.816 |
| Package with the per-step policy | 0.895 (17/19), 0.842 (16/19) | 0.868 |
| Package with the per-step policy and full parity of tool-result text and history | 0.895 (17/19), 1.000 (19/19) | 0.947 |

The last row matches the hand-written loop: 0.947 over two runs against 0.930
over three. That gap is smaller than the variation between runs of the same
configuration.

### Connector set (16 read-only requests)

16/16 on both paths, in every run.

### Everyday set (39 requests)

0.974 (38/39) on both paths.

### Cost

The two paths report cost on different bases, so their figures are not
directly comparable.

| Path | Basis | Per hard-set run |
| --- | --- | --- |
| Package | Reported by OpenRouter for each step, in usage metadata (`OpenRouterUsageMetadata`). Prompt caching applies. | $0.024–0.048 |
| Hand-written loop | Catalogue-price estimate from token counts. The loop reports no actual cost. | $0.039–0.041 |

Earlier everyday-set runs: the package reported $0.019–0.028 per run, with
70–77% of its input tokens read from the prompt cache. The estimate for the
hand-written loop was about $0.05.

### Latency

This is the wall time of one agent turn, every tool round included.

| Set | Median | p90 |
| --- | --- | --- |
| Hard | 4.9–6.9 s | 11–18 s |
| Everyday | 3.3 s | — |

For the hard set, the figures are the range over the measured runs.

## What made the difference

Four changes separate the first package row from the last. Row 3 was measured
once the policy was in place, and row 4 with all four changes. These are
general lessons for an agent built on Foundation Models with a server model.

1. **A per-step tool policy** (`OpenRouterStepPolicy`, new in 0.3.0).
   Foundation Models sends every step of a turn with the same tools. A policy
   decides per request instead:
   - **After untrusted text.** Once a tool has returned text that other people
     wrote (a shared note, an issue comment, a web page), offer only read-only
     tools and the choices tool. An instruction hidden in that text then has no
     write or send tool to call, and the person can still pick an action from
     the choices.
   - **After a choices card.** Offer no tools, so the turn ends and the person
     chooses, not the model.
   - **A step cap.** Past it, ask for an answer with no tools.
   - **A one-off instruction.** Each policy decision can send one instruction
     for that request alone. It is never stored in the transcript.
2. **Describe the choices tool by when to use it.** Say when it applies: the
   request could mean several things, the person should pick, or an action is
   proposed after reading untrusted text. Do not describe only what it shows.
3. **Give the model the full tool-result text.** The server-model path should
   see exactly what a hand-written loop would send. Do not shorten or
   summarise the result first.
4. **Keep earlier tool rounds in history.** A follow-up such as "book the
   second slot" needs the previous turn's tool calls and results in the
   transcript, not only the previous answer.

Changes 3 and 4 are on the app side: how tool results and earlier turns reach
the session. The package sends what the transcript holds.

## Caveats

- Each cell has 2–6 runs. On the hard set, one run can differ from the next
  by ±0.05–0.1, which is one or two requests. Read the per-run values, not
  only the means.
- Only one model was tested. Other models, and other providers behind the
  same model id, will score differently.
- The cost bases differ. The package's figures are what OpenRouter charged,
  prompt caching included. The hand-written loop's figures are estimates.
- These were simulator runs against fixtures. Real services add their own
  latency and failures.
- The private request set is not published. The public benchmark below uses
  invented scenarios of the same kinds, so its numbers are not the numbers on
  this page.

## Reproduce

[`Examples/AgentBenchmark`](../Examples/AgentBenchmark/README.md) is a
self-contained SwiftPM package. It has 20 invented scenarios in the hard-set
categories, synthetic tools with fixed answers in a made-up town, the per-step
policy as an app would write it, and the same kinds of checks.

```sh
cd Examples/AgentBenchmark
swift run AgentBenchmark --list          # no key, no network
export OPENROUTER_API_KEY=…              # your own key; read from the environment only
swift run AgentBenchmark --runs 3        # per-category table: pass rate, tokens, cost, median/p90 latency
swift run AgentBenchmark --no-policy     # the same scenarios with the per-step policy off
swift test                               # offline smoke tests, no key
```

Real requests cost money: a full run with the default model costs a few US
cents. Pass `--model <id>` to try another model.
