import type { Result } from "@aws-sdk/client-transcribe-streaming";

// Transcribe revises the tail of a partial result. Only consume the stable
// prefix, then use audio time to deduplicate it against the final result.
export class Segments {
  private through = 0;
  push(part: Result, emit: (text: string, start: number, end: number) => void) {
    const alternative = part.Alternatives?.[0];
    if (!alternative) return;
    if (!alternative.Items?.length) {
      if (part.IsPartial !== false || !alternative.Transcript ||
          part.StartTime == null || part.EndTime == null) return;
      const end = Math.round(part.EndTime * 16000);
      const start = Math.round(part.StartTime * 16000);
      if (end > this.through && start >= this.through) {
        this.through = end;
        emit(alternative.Transcript, start, end);
      }
      return;
    }
    const words: string[] = [];
    let first = -1;
    for (const word of alternative.Items) {
      if (word.Type === "punctuation") continue;
      if (part.IsPartial !== false && !word.Stable) break;
      if (word.StartTime == null || word.EndTime == null || !word.Content) continue;
      const start = Math.round(word.StartTime * 16000), end = Math.round(word.EndTime * 16000);
      if (end <= this.through) continue;
      if (first < 0) first = start;
      words.push(word.Content);
      this.through = end;
    }
    if (words.length) emit(words.join(" "), first, this.through);
  }
}
