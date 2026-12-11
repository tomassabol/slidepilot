# SlidePilot implementation plan

**First release** · A macOS CLI follows an English-language Keynote talk and prints a single suggestion when the presenter finishes the current slide’s last thought. During rehearsal the presenter keeps the clicker. Automatic advancement is a separate, opt-in milestone after measuring timing and false cues.

[Edit the architecture in Excalidraw](./slidepilot-aws.excalidraw)

![Single WebSocket architecture](./slidepilot-aws.png)

## Verified implementation

The Swift CLI and TypeScript runtime are implemented. The CDK stack in eu-west-1 runs on AgentCore. A signed Swift client streamed synthesized speech to the managed endpoint and a Bedrock-approved cue advanced a disposable Keynote presentation past a skipped slide. The test read back the destination and closed the test deck.

The local suite includes accelerated playback of 18,000 synthetic frames with a simulated stalled inference. This does not establish real-time endurance. Open items include live microphone calibration with the presenter, build detection, multi-display verification, long-running renewal and the rehearsal quality gate. Automatic mode requires explicit opt-in and a deck without builds.

## What runs where

| Component | Responsibility | Proposed implementation |
|---|---|---|
| Mac CLI | Read the selected Keynote deck, capture the default mic, display cues and own all slide changes | Swift Package Manager, Apple Events, AVAudioEngine, URLSession |
| AgentCore Runtime | Manage one presentation session, stream audio to Transcribe, track progress and coordinate inference | TypeScript on Node.js, a WebSocket handler and AWS SDK clients |
| Amazon Transcribe Streaming | Return incremental English speech recognition results over HTTP/2 | One active stream per unpaused presentation |
| Amazon Bedrock | Assess whether the speaker has completed the current thought | Converse over HTTPS, one short classification per candidate ending |
| Developer account | Deploy and remove the runtime, execution role and logging configuration | AWS CDK in TypeScript, named AWS profile, configurable Region and model |

See [the user guide](README.md) for deployment and commands. Start with one presenter, one active deck, linear navigation and a 25-minute rehearsal. Defer other presentation apps, automatic builds, coaching, cross-session memory and offline inference. Manual Keynote controls must always work.

## Build sequence

### 1. Prove the two integration risks

- [ ] **Keynote readback.** Use a disposable deck containing a skipped slide, a build and a final slide. Check the document ID, current slide and playback status during full-screen and windowed presentation, manual next/back, app switching and show exit. Measure the lag between a click and observed slide change. Confirm what happens when a build consumes a next command.
- [ ] **AWS transport.** Deploy a runtime in a developer account. Sign the WebSocket upgrade with SigV4 using a named AWS profile. Round-trip a JSON control message and binary PCM frames over the same connection. Test expired credentials and a forced disconnect. Confirm the selected Region supports the runtime, streaming transcription and candidate Bedrock model.
- [x] **Exit check.** Demonstrate both probes independently and record uncertainties. If Keynote playback state is ambiguous, keep the affected mode suggestion-only. If Swift signing is problematic, compare its handshake with the AWS reference client before changing the architecture.

### 2. Make rehearsal work locally with simulated decisions

- [x] Add `slidepilot doctor` for macOS permissions, microphone availability, deck identity, AWS profile and runtime configuration. Run cloud checks only when requested.
- [x] Implement a read-only Keynote adapter. Read presenter notes, title, accessible text and skipped flags. Keep the deck in memory. Treat an optional `[advance]` marker as the end of the preceding spoken thought. Exclude the marker itself from matching.
- [x] Build `slidepilot rehearse` against a local test server. Display the slide number, connection state and one cue per slide visit. Never invoke a slide-changing Apple Event in this mode.
- [x] **Exit check.** Simulated late, duplicate and out-of-order decisions cannot produce a second cue or survive a manual change. Moving back to a previously visited slide creates a new visit.

### 3. Stream microphone audio through AgentCore

- [x] Capture mono 16 kHz, signed 16-bit little-endian PCM. Send 100 ms binary chunks of 3,200 bytes. Use a bounded queue so a slow network cannot accumulate delayed speech.
- [x] Forward audio to Transcribe from the runtime. Process returned speech events concurrently. Replace revised partial results by segment ID and commit final words once. Track word timestamps to keep speech from an earlier slide out of the next slide.
- [x] Implement an explicit pause for demos and questions. Stop sending audio, end the transcription stream and invalidate pending work. On resume, establish a fresh speech stream and synchronize the current slide.
- [ ] **Exit check.** Complete a 30-minute test with speech, silence and a demo pause. Verify stable memory use, correct session cleanup and that a slow inference call never blocks audio forwarding.

### 4. Predict the end of a thought

- [x] Build a baseline that tracks ordered coverage of the current notes, weighting distinctive technical terms and the final spoken clause. Reaching a closing phrase or speaking a transition can nominate a candidate. Silence alone cannot.
- [ ] On a candidate, send the current and next slide summaries, recent speech and coverage to Bedrock. Treat all spoken and deck content as data. Request a constrained `hold` or `advance` decision with a short reason code. Reject malformed, stale or timed-out replies. Allow one inference in flight per visit and coalesce updates.
- [ ] Compare the baseline with Bedrock on the same examples. For sparse notes, use title and visible text. For an image-only slide with no reliable cue, show “manual” and allow an optional note or marker. Never advance on the last slide.
- [ ] **Exit check.** A passing mention of a future topic, an audience pause and a skipped optional paragraph all behave correctly. Record how often inference improves timing and how often it delays a valid cue.

### 5. Measure against real rehearsal clicks

- [ ] Run the test matrix below with the presenter controlling Keynote. Measure the first suggestion relative to the observed manual transition on the Mac’s monotonic clock. Negative values mean early. Report readback uncertainty separately.
- [ ] Keep a short, isolated evaluation window after a click to score late predictions against pre-click audio. Never display or execute those predictions. Count misses, false cues, duplicate cues, manual-only slides and eligible transitions separately.
- [ ] Compare early/late counts, median and p95 timing, inference latency, billed audio duration, Bedrock tokens and runtime usage. Use a fresh rehearsal to evaluate any tuning. Show all counts alongside percentages.
- [ ] **Exit check.** Review the timing report with the presenter and choose how to balance early changes against missed cues. Keep rehearsal as the default regardless of results.

### 6. Enable guarded automatic advancement

- [ ] Add an explicit `slidepilot present --auto` mode with a pause control that works while Keynote has focus. Confirm it on a second display. Require opt-in for each presentation.
- [x] Before setting one explicit visible slide destination, recheck the document, playback state, slide visit, decision expiry and expected next visible slide. Permit only one pending action. If readback is missing, unchanged or unexpected, disarm and alert the presenter. Never retry a slide command blindly.
- [ ] Disarm on a manual override, uncertain build state, deck change, connection loss or show exit. Resume only from fresh state after explicit rearming. Keep builds and automatic transitions manual unless verified safe.
- [ ] **Proposed pilot gate.** Across three full rehearsals, aim for at least 90% of eligible transitions within ±1.5 seconds of the manual change, zero cues more than 1.5 seconds early and zero duplicate or stale actions in fault tests. Report exclusions. These are starting targets for review, not measured results.

## One WebSocket contract

Use the [AgentCore WebSocket endpoint](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-get-started-websocket.html) with a signed handshake. The agent serves [text and binary messages](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-http-protocol-contract.html) at `/ws` on port 8080. Send one binary frame per audio chunk and versioned JSON for control messages.

| Direction | Message | Contents |
|---|---|---|
| CLI → runtime | `slide` | Protocol version, mode, connection ID, visit ID, optional metrics flag, current and next context. The first slide starts the session |
| Runtime → CLI | `ready` | Accepted visit ID. The first PCM chunk starts transcription |
| CLI → runtime | Binary audio | Ordered PCM frames following the acknowledged start |
| Runtime → CLI | `decision` | Connection ID, visit ID, last audio offset considered and action. The client accepts at most one suggestion per visit |
| Runtime → CLI | `assessment` | Optional rehearsal measurement with inference latency, token usage, reason and approval. Never triggers an action |
| Both | `pause`, `paused` | Stop audio and acknowledge. Resume with a new slide visit. Close the socket on exit or a fatal error |

Use audio offsets to measure decision age on the Mac without comparing clocks across machines. On disconnect, discard queued audio and old decisions. Reconnect with fresh credentials, a new connection ID and a current-slide snapshot. Remain in manual mode until synchronized.

[AgentCore quotas](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/bedrock-agentcore-limits.html) currently cap streaming connections at 60 minutes and individual frames at 64 KB. Start with a new connection just before the talk. Bound slide context, warn before expiry and test renewal with a shortened timer and a real long-running session. The proposed audio chunks follow [Transcribe streaming guidance](https://docs.aws.amazon.com/transcribe/latest/dg/streaming.html).

## First rehearsal test matrix

Use the local 14-slide speaker script (`Agent-evaluations.md`, excluded from Git) for local test cases. Its headings define slide boundaries. Treat stage directions as instructions, optional passages as skippable and clock ranges as test context. Use an equivalent Keynote deck for live validation. The script alone cannot validate Keynote playback.

| Case | Expected behavior |
|---|---|
| Slide 1, audience poll and preview of the last slide | Hold through silence and the forward reference |
| Slide 2, optional paragraph omitted | Recognize the closing question about repeating a request |
| Slide 3, live demo | Pause capture, suppress suggestions and resynchronize after returning |
| Slides 7–8, shortened physics analogy | Test both the 20-minute and 25-minute variants without requiring every phrase |
| Slide 14, closing question and Q&A | Stay on the last slide even if the opening story repeats |
| Synthetic deck, missing notes, repeated slide, skipped slide or build | Require reliable context, reject old decisions and avoid double advancement |
| Network drop, throttling or delayed Bedrock reply | Hold, show degraded status and retain manual control |

## Delivery and operations

- **Repository layout** — `cli/` for Swift, `runtime/` for the WebSocket service, `infra/` for CDK, Swift and TypeScript tests for the shared message contract and synthetic examples.
- **Permissions** — Separate deployment credentials from the CLI caller. Scope the caller to WebSocket invocation on the selected runtime. Give the runtime role the required Transcribe, model invocation and operational permissions. Test using temporary credentials.
- **Privacy** — Keep raw audio, transcripts and notes in memory by default. Exclude payloads, signed URLs and credentials from logs and traces. Review account-level model invocation logging before a real talk. Make saving a timing-only report opt-in.
- **Handoff** — Include setup, deployment, rehearsal, recovery and teardown instructions. Verify that a second developer can deploy from a clean account profile and remove the resources. Run local tests with synthetic speech events before any billable integration test.

**First demo** · Present three Keynote slides, speak the closing thought, see one CLI suggestion, then click manually. Change slides before a delayed response arrives and demonstrate that the old cue is ignored.
