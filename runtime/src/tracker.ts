export type Context = { number: number; title: string; text: string; marked: boolean };
export type Visit = {
  type: "slide"; version: 1; mode: "text" | "mic";
  connection: string; visit: number; metrics?: boolean; current: Context; next?: Context;
};

function isContext(c: any): c is Context {
  return c && Number.isSafeInteger(c.number) && typeof c.title === "string" &&
    typeof c.text === "string" && typeof c.marked === "boolean";
}

export function isVisit(m: any): m is Visit {
  return m?.type === "slide" && m.version === 1 && ["mic", "text"].includes(m.mode) &&
    typeof m.connection === "string" && m.connection.length > 0 &&
    Number.isSafeInteger(m.visit) && m.visit > 0 && isContext(m.current) &&
    (m.next === undefined || isContext(m.next));
}

function words(s: string) {
  return s.toLowerCase().match(/[a-z0-9]+/g) ?? [];
}

// Compare the end of the spoken text with the last few words before [advance].
// Require the final word and ordered coverage, so a topic mention alone cannot trigger a cue.
export function atEnding(notes: string, speech: string) {
  const cue = words(notes).slice(-8);
  const recent = words(speech).slice(-14);
  if (cue.length < 3 || recent.at(-1) !== cue.at(-1)) return false;
  let i = recent.length - 1, matches = 0;
  for (const word of cue.reverse()) {
    if (i < 0) break;
    const pos = recent.lastIndexOf(word, i);
    if (pos >= 0) { matches++; i = pos - 1; }
  }
  return matches >= Math.ceil(cue.length * 0.75);
}

// Distinctive content words provide a second route to Bedrock for paraphrases.
// Track ordered coverage separately from the short transcript sent for inference.
const fillers = new Set("this that them have will with each when where from they into other more what then about just only your there".split(" "));
function concepts(text: string) {
  return words(text).filter(w => (w.length >= 4 || /\d/.test(w) || ["aws","sqs","api"].includes(w)) && !fillers.has(w));
}

export function progress(notes: string, speech: string) {
  const script = concepts(notes).slice(-180);
  const recent = concepts(speech).slice(-300);
  if (script.length < 4) return { coverage: 0, nearEnd: false };
  // Longest ordered subsequence. Weight uncommon technical terms more heavily.
  const weights = script.map(w => w.length >= 8 || /\d/.test(w) ? 2 : 1);
  const scores = new Uint16Array(script.length + 1);
  for (const word of recent) {
    let diagonal = 0;
    for (let i = 0; i < script.length; i++) {
      const before = scores[i+1]!;
      scores[i+1] = Math.max(before, scores[i]!, word === script[i] ? diagonal + weights[i]! : 0);
      diagonal = before;
    }
  }
  const closing = new Set(script.slice(-4));
  const tail = new Set(recent.slice(-9).filter(word => closing.has(word)));
  const coverage = scores[script.length]! / weights.reduce((sum,w) => sum + w, 0);
  return { coverage, nearEnd: coverage >= 0.6 && tail.size >= 2 && recent.length >= script.length * 0.85 };
}

export type Usage = { inputTokens: number; outputTokens: number };
export type Judge = (visit: Visit, speech: string, usage: (u: Usage) => void) => Promise<boolean>;
export type Assessment = Usage & { reason: string; latencyMs: number; approved: boolean };

export class Tracker {
  private recent = "";
  private busy = false;
  private lastSemantic = -Infinity;
  private history = "";
  private suggested = false;
  private pending?: { speech: string; offset: number };

  constructor(readonly visit: Visit, readonly start: number, private judge: Judge,
              private suggest: (offset: number) => void,
              private assess: (a: Assessment) => void = () => {}) {}

  async hear(text: string, offset: number) {
    if (this.suggested || !this.visit.next || offset < this.start) return;
    this.recent = (this.recent + " " + text).trim().slice(-1200);
    this.history = (this.history + " " + text).slice(-4500);
    this.pending = { speech: this.recent, offset };
    if (this.busy) return;
    this.busy = true;
    try {
      while (this.pending && !this.suggested) {
        const { speech, offset } = this.pending;
        this.pending = undefined;
        const cue = this.visit.current;
        const exact = atEnding(cue.text, speech);
        // Model checks on paraphrases are rate-limited. Never relax an explicit marker.
        if (!exact) {
          if (this.visit.mode !== "mic" || cue.marked || offset - this.lastSemantic < 48000 ||
              !progress(cue.text, this.history).nearEnd) continue;
          this.lastSemantic = offset;
        }
        const start = performance.now();
        let usage: Usage = { inputTokens: 0, outputTokens: 0 };
        let approved = false;
        try {
          approved = await this.judge(this.visit, speech, u => { usage = u; });
        } catch (error) {
          if (!(error instanceof Error && ["AbortError", "TimeoutError", "ThrottlingException"].includes(error.name))) throw error;
          // Transient inference failures hold this slide and keep the audio stream alive.
        }
        this.assess({ ...usage, approved, reason: exact ? "closing_words" : "coverage",
                      latencyMs: Math.round(performance.now()-start) });
        if (approved) {
          this.suggested = true;
          this.suggest(offset);
        }
      }
    } finally { this.busy = false; }
  }
}
