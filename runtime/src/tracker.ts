export type Context = { number: number; title: string; text: string; marked: boolean };
export type Visit = {
  type: "slide"; version: 1; mode: "text" | "mic";
  connection: string; visit: number; current: Context; next?: Context;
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

export type Judge = (visit: Visit, speech: string) => Promise<boolean>;

export class Tracker {
  private recent = "";
  private busy = false;
  private suggested = false;
  private pending?: { speech: string; offset: number };

  constructor(readonly visit: Visit, readonly start: number, private judge: Judge,
              private suggest: (offset: number) => void) {}

  async hear(text: string, offset: number) {
    if (this.suggested || !this.visit.next || offset < this.start) return;
    this.recent = (this.recent + " " + text).trim().slice(-1200);
    this.pending = { speech: this.recent, offset };
    if (this.busy) return;
    this.busy = true;
    try {
      while (this.pending && !this.suggested) {
        const { speech, offset } = this.pending;
        this.pending = undefined;
        if (!atEnding(this.visit.current.text, speech)) continue;
        if (await this.judge(this.visit, speech)) {
          this.suggested = true;
          this.suggest(offset);
        }
      }
    } finally { this.busy = false; }
  }
}
