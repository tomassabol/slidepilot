import { sampleRate, type TranscriptHandler } from "../speech/audio.js";
import type { Result } from "@aws-sdk/client-transcribe-streaming";

// Transcribe revises the tail of a partial result. Only consume the stable
// prefix, then use audio time to deduplicate it against the final result.
export class Segments {
  private through = 0;

  push(part: Result, emit: TranscriptHandler) {
    const alternative = part.Alternatives?.[0];
    if (!alternative) return;
    if (!alternative.Items?.length) {
      this.emitFinal(part, alternative.Transcript, emit);
      return;
    }

    const words: string[] = [];
    let first: number | undefined;
    for (const word of alternative.Items) {
      if (word.Type === "punctuation") continue;
      if (part.IsPartial !== false && !word.Stable) break;
      if (word.StartTime == null || word.EndTime == null || !word.Content) continue;
      const end = Math.round(word.EndTime * sampleRate);
      if (end <= this.through) continue;
      first ??= Math.round(word.StartTime * sampleRate);
      words.push(word.Content);
      this.through = end;
    }
    if (first !== undefined) emit(words.join(" "), first, this.through);
  }

  private emitFinal(part: Result, text: string | undefined, emit: TranscriptHandler) {
    if (part.IsPartial !== false || !text || part.StartTime == null || part.EndTime == null) return;
    const start = Math.round(part.StartTime * sampleRate);
    const end = Math.round(part.EndTime * sampleRate);
    if (start < this.through || end <= this.through) return;
    this.through = end;
    emit(text, start, end);
  }
}
