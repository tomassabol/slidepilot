function words(text: string) {
  return text.toLowerCase().match(/[a-z0-9]+/g) ?? [];
}

export function endingMatch(notes: string, speech: string) {
  const cue = words(notes).slice(-8);
  const recent = words(speech).slice(-14);
  if (cue.length < 3 || recent.at(-1) !== cue.at(-1)) return undefined;
  let cursor = recent.length - 1;
  let matches = 0;
  for (const word of cue.toReversed()) {
    if (cursor < 0) break;
    const pos = recent.lastIndexOf(word, cursor);
    if (pos >= 0) {
      matches++;
      cursor = pos - 1;
    }
  }
  if (matches < Math.ceil(cue.length * 0.75)) return undefined;
  return { matches, total: cue.length, ending: cue.join(" ") };
}

// Stable chunks can stop mid-clause, including a misheard connector
// ("result and" instead of "result when"). Only gate the paraphrase path.
const connectors = new Set("and or but because when while if unless although that which".split(" "));
export function insideEnding(notes: string, speech: string) {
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

const fillers = new Set(
  "this that them have will with each when where from they into other more what then about just only your there".split(
    " ",
  ),
);
function concepts(text: string) {
  return words(text).filter(
    (w) => (w.length >= 4 || /\d/.test(w) || ["aws", "sqs", "api"].includes(w)) && !fillers.has(w),
  );
}

export function paraphraseMatch(notes: string, speech: string) {
  const script = concepts(notes).slice(-180);
  const recent = concepts(speech).slice(-300);
  if (script.length < 4 || recent.length < script.length * 0.85) return;
  const closing = new Set(script.slice(-4));
  const tail = new Set(recent.slice(-9).filter((word) => closing.has(word)));
  if (tail.size < 2) return;
  const coverage = orderedCoverage(script, recent);
  if (coverage >= 0.6) return { coverage, terms: Array.from(tail) };
}

function orderedCoverage(script: string[], recent: string[]) {
  // Longest ordered subsequence. Weight uncommon technical terms more heavily.
  const weights = script.map((w) => (w.length >= 8 || /\d/.test(w) ? 2 : 1));
  const scores = new Uint16Array(script.length + 1);
  for (const word of recent) {
    let diagonal = 0;
    for (let i = 0; i < script.length; i++) {
      const before = scores[i + 1]!;
      scores[i + 1] = Math.max(before, scores[i]!, word === script[i] ? diagonal + weights[i]! : 0);
      diagonal = before;
    }
  }
  return scores[script.length]! / weights.reduce((sum, weight) => sum + weight, 0);
}
