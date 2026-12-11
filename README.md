# SlidePilot

SlidePilot follows a Keynote talk from a Mac. In rehearsal, you click as usual and the CLI measures when it would have changed slides. In automatic mode, the CLI advances one visible slide when it detects the end of your thought.

![SlidePilot architecture](slidepilot-aws.png)

## Where to make changes

| Area | Start here |
| --- | --- |
| CLI commands and deck sources | [App.swift](cli/Sources/SlidePilot/App.swift) dispatches commands. [Commands](cli/Sources/SlidePilot/Commands) parses options and prepares the show. [Deck](cli/Sources/SlidePilot/Deck) handles Markdown and slide context. |
| Rehearsal and automatic playback | [Rehearsal.swift](cli/Sources/SlidePilot/Rehearsal/Rehearsal.swift) processes events in order. [Keynote](cli/Sources/SlidePilot/Keynote) checks and confirms slide changes. [Audio](cli/Sources/SlidePilot/Audio) handles microphone and sample input. |
| WebSocket protocol | Keep [Swift messages](cli/Sources/SlidePilot/Runtime/Messages.swift) and [runtime commands](runtime/src/protocol.ts) in sync. [Connection](runtime/src/connection.ts) owns the active visit and filters stale results. |
| Speech and cue matching | [AWS adapters](runtime/src/aws) connect Transcribe and Bedrock. [AudioTimeline](runtime/src/speech/audio.ts) tracks sample offsets across pauses. [Matching](runtime/src/matching) scores endings and schedules model checks. |
| Deployment | [app.ts](infra/app.ts) registers the [stack](infra/stacks/slide-pilot-stack.ts). Each [construct](infra/constructs) owns one of the runtime bundle, execution role, or AgentCore runtime. [Inference profile settings](infra/config/inference-profile.ts) define model access. |

## Build and try the offline demo

Use macOS 14+, Swift 5.10+ and Node.js 22. From this checkout run the following.

~~~sh
npm --prefix runtime ci
npm --prefix runtime run build
swift build --package-path cli
./scripts/demo.sh
~~~

The three-slide demo starts and stops a temporary loopback runtime. Expect two suggestions followed by a hold on the final slide. No AWS credentials, microphone or open presentation are required.

For interactive text rehearsal, run **npm --prefix runtime start** in one terminal and **cli/.build/debug/slidepilot rehearse --sample** in a second. Enter these lines individually.

~~~text
Each consumer subscribes independently.
This decouples producers from consumers.
/next
/pause
/resume
Retries handle temporary errors. Failed events go to a dead letter queue.
/next
/quit
~~~

Use /back to revisit a slide. A new visit can trigger a new cue. Set PORT in both terminals to override 8080.

## Use the deployed runtime

The Swift client uses AWS CLI v2 to resolve credentials, including SSO and temporary session tokens. Select your account with AWS_PROFILE. The remote wrapper reads the runtime ARN from infra/cdk.out/outputs.json or SLIDEPILOT_RUNTIME_ARN. It adds --remote to the CLI command. No local server is needed.

~~~sh
export AWS_PROFILE=your-profile
./scripts/remote.sh doctor
./scripts/remote.sh demo
~~~

The remote demo verifies the signed WebSocket using scripted text. To test real AWS speech recognition and inference, use the synthetic probe. It requires the macOS say command and ffmpeg, sends about 11 seconds of generated English speech and silence and never opens a microphone.

~~~sh
export SLIDEPILOT_RUNTIME_ARN=$(node -p 'require("./infra/cdk.out/outputs.json").SlidePilot.RuntimeArn')
./scripts/probe.sh --remote
~~~

### Rehearse a talk

1. Open the Keynote file, select the starting slide and run **cli/.build/debug/slidepilot inspect**. Grant Automation access if macOS asks. Check the visible slide count and context lengths.
2. Run **./scripts/remote.sh rehearse --mic**. Allow microphone access. Start playback when prompted. Wait for the listening status before speaking. Keep the terminal on the presenter display.
3. Click normally. A suggestion never moves the deck in rehearsal. Type /pause for a demo, /resume to start a fresh visit and /quit to finish. Ending playback also stops the session.
4. Review the terminal report. It compares first cues to observed forward changes, using a ±1.5 second window. The Mac polls Keynote every 350 ms plus Apple Event time. This measures observed playback, not click hardware timestamps. A model reply within four seconds after a click can score that previous visit without moving a slide. Misses include results that never arrive. Reports live in memory only.

The CLI snapshots the deck on startup. Restart after editing. It reads presenter notes or the default body text. An optional [advance] after the last spoken sentence excludes trailing reminders. For separate Markdown notes, add **--notes talk.md** to inspect, rehearse or present. Numbered headings such as “## 01 / Introduction” must match Keynote’s visible numbers in order. An empty section uses the deck notes. Check the sequence before presenting. Standalone **--script talk.md** uses /next and /back instead of Keynote. Numbered timing lines, quoted directions and bold Extra paragraphs are omitted.

To see what the matcher hears, run `./scripts/remote.sh rehearse --mic --notes talk.md --transcript`. Omit `--notes talk.md` for embedded Keynote notes. Each **Heard** line shows stable words from Transcribe. A suggestion shows the closing phrase and how many words matched in order, or the weighted note coverage and closing terms. **Hold** means Bedrock declined the cue or was unavailable. The transcript stays off by default. When enabled, speech and note excerpts can remain in terminal scrollback.

### Automatic playback

Only use this experimental mode after rehearsing a linear deck with no builds or timed transitions. The --no-builds flag is your confirmation. Keynote's scripting interface does not reliably enumerate click builds. Check the mic and CLI with a sample rehearsal first.

~~~sh
./scripts/remote.sh present --auto --no-builds
~~~

Use `./scripts/remote.sh present --auto --no-builds --notes talk.md --transcript` to see live words and cue explanations during automatic playback. The microphone starts automatically. Keep Keynote in front while speaking. A fresh session waits for new speech and never acts on a previous rehearsal suggestion.

For windowed playback, add `--allow-terminal` to let Apple Terminal have focus while you read the transcript. This applies to any Apple Terminal window. The same Keynote document must still be playing on the expected slide. If another app has focus at the cue, SlidePilot drops that cue and keeps listening. Bring Keynote or the allowed terminal forward and repeat the ending.

- **Control-Option-P** pauses automatic playback globally. Use /pause in the terminal for either mode. A pause stops audio and invalidates outstanding decisions. If the event queue fills, the CLI stops the session and reports a backlog. Restart the session before continuing.
- **/resume** resumes suggestions. **/arm** explicitly enables automatic advancement again. A manual click disarms automatic control.
- The CLI checks deck identity, playback, focus, cue age, a two-second minimum dwell and the expected visible destination. It sets that specific slide once. Missing or unexpected readback stops the session. It never advances past the final slide.
- Two retry attempts are available for transient remote Keynote transport failures. A new session starts paused. Audio is never replayed. A long-running connection renews after 57 minutes. Other failures leave Keynote under manual control.

## Deployment and cost

The CDK stack targets eu-west-1. The infrastructure tests synthesize the stack locally and check the runtime identity, output and execution permissions. It packages a single Node.js 22 entry point for AgentCore, with one execution role. It uses Amazon Transcribe Streaming and the EU Nova Micro inference profile, which can route inference within the EU. Verify regional access and CDK bootstrap before deploying into a new account. Run bootstrap only if the account and Region have not been prepared.

~~~sh
export AWS_REGION=eu-west-1
export AWS_PROFILE=your-profile
npm --prefix runtime ci
npm --prefix infra ci
npm --prefix infra test
npm --prefix infra run synth
npm --prefix infra run deploy -- --profile "$AWS_PROFILE" --region "$AWS_REGION"
~~~

The deploying identity needs CDK deployment permissions. A separate CLI caller needs bedrock-agentcore:InvokeAgentRuntimeWithWebSocketStream on the selected runtime. The runtime assumes its own role. To remove the stack use **npm --prefix infra run destroy -- --profile "$AWS_PROFILE" --region "$AWS_REGION"**. CDK bootstrap assets and service-created logs may remain.

Remote sessions and service calls incur charges. The CLI sends microphone audio, current and next slide context and visit IDs to AgentCore over one signed WSS connection. It keeps notes and speech in memory. The app does not save audio or raw transcripts. Review account-level logging before using private material. The local alternative **npm --prefix runtime start -- --aws** requires AWS_REGION and BEDROCK_MODEL_ID. It calls Transcribe and Bedrock directly. Only use this unauthenticated loopback server on a trusted Mac.

## Matching, limits and tests

The runtime commits stable partial words and final words once. The baseline requires the final word and ordered coverage of at least 75% of the last eight words, with at least three words of context. In audio mode Bedrock also evaluates paraphrases when enough distinctive concepts have appeared in order near the end. The paraphrase check waits when a fragment ends in a connector like “and” or “when” or when three of its last four words align with an unfinished phrase in the final 15 words of the notes. A closing-word match takes priority. Markers use only the stricter closing-word test.

Bedrock can confirm a completed transition, preview or question as the final point of a slide. Every microphone advance requires model approval. Diagram-only slides without spoken context need manual control.

~~~sh
swift test --package-path cli
npm --prefix runtime test
./scripts/demo.sh
~~~

The normal suite uses synthetic events and loopback sockets. An opt-in test opens a disposable show and closes it after checking one advance over a skipped slide. Run it when no one is presenting.

~~~sh
SLIDEPILOT_KEYNOTE_TEST=1 swift test --package-path cli --filter KeynoteSmokeTests
~~~

For the complete AWS-to-Keynote test run **./scripts/test-live.sh** after deploying and selecting your AWS profile. It uses macOS speech synthesis and ffmpeg, briefly takes over the screen, checks a real automatic advance and closes its disposable deck. Let it finish without clicking or exiting playback. The microphone stays off.

[Implementation and evaluation plan](PLAN.md) · [Editable architecture](slidepilot-aws.excalidraw)

## License

SlidePilot is available under the [MIT License](LICENSE).
