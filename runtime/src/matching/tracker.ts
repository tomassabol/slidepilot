import type { Visit } from "../protocol.js";
import { sampleRate } from "../speech/audio.js";
import { endingMatch, insideEnding, paraphraseMatch } from "./phrases.js";

export type Verdict = { approved: boolean; inputTokens?: number; outputTokens?: number };
export type Judge = (visit: Visit, speech: string) => Promise<Verdict>;
type Evidence =
  | { reason: "closing_words"; matches: number; total: number; ending: string }
  | { reason: "coverage"; coverage: number; terms: string[] };
export type Assessment = Required<Verdict> & {
  reason: Evidence["reason"];
  evidence: Evidence;
  unavailable: boolean;
  latencyMs: number;
};

const transientErrors = new Set(["AbortError", "TimeoutError", "ThrottlingException"]);
const paraphraseInterval = 3 * sampleRate;

export class Tracker {
  private recent = "";
  private history = "";
  private lastParaphrase = -Infinity;
  private suggested = false;
  private busy = false;
  private pendingOffset?: number;

  constructor(
    readonly visit: Visit,
    readonly start: number,
    private readonly judge: Judge,
    private readonly suggest: (offset: number, evidence: Evidence) => void,
    private readonly assess?: (assessment: Assessment) => void,
  ) {}

  async hear(text: string, offset: number) {
    if (this.suggested || !this.visit.next || offset < this.start) return;
    this.recent = (this.recent + " " + text).trim().slice(-1200);
    this.history = (this.history + " " + text).slice(-4500);

    // Keep only the latest candidate while a model request is in flight.
    this.pendingOffset = offset;
    if (this.busy) return;
    this.busy = true;
    try {
      while (this.pendingOffset !== undefined && !this.suggested) {
        const candidate = this.pendingOffset;
        this.pendingOffset = undefined;
        const evidence = this.match(candidate);
        if (!evidence) continue;
        const assessment = await this.evaluate(this.recent, evidence);
        this.assess?.(assessment);
        if (assessment.approved) {
          this.suggested = true;
          this.suggest(candidate, evidence);
        }
      }
    } finally {
      this.busy = false;
    }
  }

  private match(offset: number): Evidence | undefined {
    const { current, mode } = this.visit;
    const ending = endingMatch(current.text, this.recent);
    if (ending) return { reason: "closing_words", ...ending };

    if (mode !== "mic" || current.marked || offset - this.lastParaphrase < paraphraseInterval) return;
    const match = paraphraseMatch(current.text, this.history);
    if (!match || insideEnding(current.text, this.recent)) return;
    this.lastParaphrase = offset;
    return { reason: "coverage", ...match };
  }

  private async evaluate(speech: string, evidence: Evidence): Promise<Assessment> {
    const start = performance.now();
    let verdict: Verdict;
    let unavailable = false;
    try {
      verdict = await this.judge(this.visit, speech);
    } catch (error) {
      if (!(error instanceof Error && transientErrors.has(error.name))) throw error;
      // Transient inference failures hold this slide and keep the audio stream alive.
      unavailable = true;
      verdict = { approved: false };
    }
    return {
      approved: verdict.approved,
      inputTokens: verdict.inputTokens ?? 0,
      outputTokens: verdict.outputTokens ?? 0,
      reason: evidence.reason,
      evidence,
      unavailable,
      latencyMs: Math.round(performance.now() - start),
    };
  }
}
