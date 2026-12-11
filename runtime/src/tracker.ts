export type Context = { number: number; title: string; text: string; marked: boolean };
export type Visit = {
  type: "slide"; version: 1; mode: "text" | "mic";
  connection: string; visit: number; metrics?: boolean; transcript?: boolean; current: Context; next?: Context;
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
function endingMatch(notes: string, speech: string) {
  const cue = words(notes).slice(-8);
  const recent = words(speech).slice(-14);
  if (cue.length < 3 || recent.at(-1) !== cue.at(-1)) return undefined;
  let i = recent.length - 1, matches = 0;
  for (const word of cue.reverse()) {
    if (i < 0) break;
    const pos = recent.lastIndexOf(word, i);
    if (pos >= 0) { matches++; i = pos - 1; }
  }
  if (matches < Math.ceil(cue.length * 0.75)) return undefined;
  return { matches, total: cue.length, ending: cue.reverse().join(" ") };
}

export function atEnding(notes: string, speech: string) {
  return endingMatch(notes, speech) !== undefined;
}

// Stable chunks can stop mid-clause, including a misheard connector
// ("result and" instead of "result when"). Only gate the paraphrase path.
const connectors = new Set("and or but because when while if unless although that which".split(" "));
function insideEnding(notes: string, speech: string) {
  const spoken = words(speech);
  const ending = words(notes).slice(-15);
  const last = spoken.at(-1);
  if (last && connectors.has(last) && last !== ending.at(-1)) return true;
  const tail = spoken.slice(-4);
  if (tail.length < 3) return false;
  for (let i = ending.length - tail.length; i >= 0; i--) {
    // Three aligned words tolerate one substitution in a four-word chunk.
    if (tail.filter((word, j) => word === ending[i + j]).length >= 3) {
      return i + tail.length < ending.length;
    }
  }
  return false;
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
  if (script.length < 4) return { coverage: 0, nearEnd: false, terms: [] as string[] };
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
  return { coverage, terms: Array.from(tail), nearEnd: coverage >= 0.6 && tail.size >= 2 && recent.length >= script.length * 0.85 };
}

export type Usage = { inputTokens: number; outputTokens: number };
export type Judge = (visit: Visit, speech: string, usage: (u: Usage) => void) => Promise<boolean>;
export type Evidence = { reason: "closing_words"; matches: number; total: number; ending: string } |
  { reason: "coverage"; coverage: number; terms: string[] };
export type Assessment = Usage & { reason: string; evidence: Evidence; unavailable: boolean; latencyMs: number; approved: boolean };

export class Tracker {
  private recent = "";
  private busy = false;
  private lastSemantic = -Infinity;
  private history = "";
  private suggested = false;
  private pending?: { speech: string; offset: number };

  constructor(readonly visit: Visit, readonly start: number, private judge: Judge,
              private suggest: (offset: number, evidence: Evidence) => void,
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
        const match = endingMatch(cue.text, speech);
        let evidence: Evidence;
        // Model checks on paraphrases are rate-limited. Never relax an explicit marker.
        if (match) {
          evidence = { reason: "closing_words", ...match };
        } else {
          if (this.visit.mode !== "mic" || cue.marked || offset - this.lastSemantic < 48000) continue;
          const { coverage, terms, nearEnd } = progress(cue.text, this.history);
          if (!nearEnd || insideEnding(cue.text, speech)) continue;
          evidence = { reason: "coverage", coverage, terms };
          this.lastSemantic = offset;
        }
        const start = performance.now();
        let usage: Usage = { inputTokens: 0, outputTokens: 0 };
        let approved = false, unavailable = false;
        try {
          approved = await this.judge(this.visit, speech, u => { usage = u; });
        } catch (error) {
          if (!(error instanceof Error && ["AbortError", "TimeoutError", "ThrottlingException"].includes(error.name))) throw error;
          unavailable = true;
          // Transient inference failures hold this slide and keep the audio stream alive.
        }
        this.assess({ ...usage, approved, reason: evidence.reason, evidence, unavailable,
                      latencyMs: Math.round(performance.now()-start) });
        if (approved) {
          this.suggested = true;
          this.suggest(offset, evidence);
        }
      }
    } finally { this.busy = false; }
  }
}
