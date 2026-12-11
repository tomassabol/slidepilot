import { Segments } from "./segments.js";
import {
  StartStreamTranscriptionCommand,
  TranscribeStreamingClient,
} from "@aws-sdk/client-transcribe-streaming";
import { PassThrough } from "node:stream";
import { sampleRate, type SpeechStream, type TranscriptHandler } from "../speech/audio.js";

async function* audio(input: PassThrough) {
  for await (const chunk of input) yield { AudioEvent: { AudioChunk: chunk } };
}

export class TranscribeStream implements SpeechStream {
  private input = new PassThrough({ objectMode: true, highWaterMark: 10 });
  private abort = new AbortController();
  private client = new TranscribeStreamingClient({ maxAttempts: 1 });

  write(audio: Buffer) {
    if (!this.input.write(audio)) throw new Error("Audio backlog");
  }

  close() {
    this.abort.abort();
    this.input.destroy();
    this.client.destroy();
  }

  async listen(emit: TranscriptHandler) {
    const result = await this.client.send(
      new StartStreamTranscriptionCommand({
        LanguageCode: "en-US",
        MediaEncoding: "pcm",
        MediaSampleRateHertz: sampleRate,
        EnablePartialResultsStabilization: true,
        PartialResultsStability: "medium",
        AudioStream: audio(this.input),
      }),
      { abortSignal: this.abort.signal },
    );
    const segments = new Segments();
    for await (const event of result.TranscriptResultStream ?? []) {
      for (const part of event.TranscriptEvent?.Transcript?.Results ?? []) {
        segments.push(part, emit);
      }
    }
  }
}
