# SlidePilot

SlidePilot follows a Keynote rehearsal and suggests a manual slide change when you finish the current thought. The first prototype runs on macOS 14+ with Swift 5.10+ and Node.js 22+. It never sends navigation commands.

## Try it locally

From the repository root, build both components and run three simulated slides.

~~~sh
npm --prefix runtime ci
npm --prefix runtime run build
swift build --package-path cli
./scripts/demo.sh
~~~

The demo starts a temporary loopback server and sends two scripted endings over WebSocket. Expect two suggestions followed by a hold on the final slide. No AWS credentials, microphone or open presentation are required.

For interactive rehearsal, start the local server in one terminal.

~~~sh
npm --prefix runtime start
~~~

In another terminal, run the CLI.

~~~sh
cli/.build/debug/slidepilot rehearse --sample
~~~

Enter these lines one at a time. The first topic mention should hold. The second sentence should suggest the next slide.

~~~text
Each consumer subscribes independently.
This decouples producers from consumers.
/next
Retries handle temporary errors. Failed events go to a dead letter queue.
/next
/quit
~~~

Use /back to revisit a slide. A new visit can trigger a new cue. Set PORT in both terminals to override 8080.

## Use your own material

- **Keynote** — Open a deck, run the two checks below, then start playback before running the third command. Keynote handles navigation. The CLI polls the front presentation and exits if playback stops or the deck changes. Grant Automation access when macOS asks. Restart rehearsal after editing the deck.
- **Markdown** — Append --script path/to/talk.md to inspect or rehearse to use numbered sections instead. Each heading looks like “## 01 / Introduction”. Quoted stage directions, timing lines and paragraphs beginning with **Extra** in bold are excluded. Use /next and /back in this mode.

~~~sh
cli/.build/debug/slidepilot doctor
cli/.build/debug/slidepilot inspect
cli/.build/debug/slidepilot rehearse
~~~

The tracker uses presenter notes or the default body text. Put [advance] after the last spoken sentence to exclude trailing reminders. The matcher checks the final word and at least 75% of the last eight words in order, with at least three words of context. It can miss paraphrases or short endings. Slides without sufficient text need manual navigation.

## Optional AWS microphone rehearsal

This path is experimental and incurs AWS charges. The runtime currently runs **on the Mac**. It uses the SDK credential chain to stream microphone audio to Amazon Transcribe and ask Bedrock to confirm candidate endings. The app keeps no audio files or transcript logs. Check your AWS account’s logging settings before using private material.

Use a profile with Transcribe streaming and Bedrock model invocation access. Select a Region and a Converse model or inference profile supporting temperature and maxTokens. Stop the text-only server, then run in the first terminal, replacing the example values.

~~~sh
AWS_PROFILE=your-profile AWS_REGION=your-region BEDROCK_MODEL_ID=your-model \
  npm --prefix runtime start -- --aws
~~~

In the second terminal, start with the sample deck. Remove --sample for an active Keynote show.

~~~sh
cli/.build/debug/slidepilot rehearse --sample --mic
~~~

Allow microphone access. Say the sample sentences aloud and pause between thoughts. Use /quit or Ctrl-C to stop. Stop the server after use. This development server listens on loopback without authentication. Use it on a trusted local machine only.

## Implementation and tests

- The CLI and local runtime share one WebSocket at ws://127.0.0.1:8080/ws. JSON messages carry slide visits, typed text, acknowledgements and decisions. Microphone mode sends binary 100 ms frames of mono 16 kHz PCM.
- The runtime uses final transcript segments. A candidate ending triggers a Bedrock request in microphone mode only. Old visits, duplicate suggestions, decisions older than four seconds of audio and final-slide cues are suppressed.
- [Implementation plan](PLAN.md) and [editable diagram](slidepilot-aws.excalidraw) describe the target deployment. AgentCore hosting, SigV4 WebSocket signing, rehearsal timing reports and opt-in automatic advancement remain planned.

~~~sh
swift test --package-path cli
npm --prefix runtime test
~~~

Tests use local sockets, synthetic audio and stubbed cloud services. Live Keynote and AWS behavior require separate validation.
