import assert from "node:assert/strict";
import { test } from "node:test";
import { Tracker, type Assessment } from "../matching/tracker.js";
import { endingMatch } from "../matching/phrases.js";
import { current, slide } from "./fixture.js";

test("a mention or pause is insufficient, closing sentence matches", () => {
  assert.equal(endingMatch(current.text, "we will cover consumers later"), undefined);
  assert.equal(endingMatch("", ""), undefined);
  assert.equal(endingMatch("a b c d", "d c b a"), undefined);
  assert.ok(endingMatch(current.text, "That decouples producers from consumers!"));
});

for (const connector of ["when", "and"]) {
  test(`high coverage ending in "${connector}" waits for the rest of the clause`, async () => {
    const start =
      "Workers manage requests, process refunds, collect payments and handle returns. " +
      "These operations can give us a very strange result";
    const end = "when we put an agent in front of it";
    const text = start + " " + end;
    const cues: number[] = [];
    const checked: string[] = [];
    const tracker = new Tracker(
      { ...slide, mode: "mic", current: { ...current, marked: false, text } },
      0,
      async (_, speech) => {
        checked.push(speech);
        return { approved: true };
      },
      (offset) => cues.push(offset),
    );
    await tracker.hear(start, 100000);
    await tracker.hear(connector, 160000);
    await tracker.hear("we", 170000);
    await tracker.hear("put", 180000);
    await tracker.hear("an agent", 220000);
    assert.deepEqual(checked, []);
    await tracker.hear("in front of it", 235000);
    await tracker.hear("Next slide", 270000);
    assert.deepEqual(checked, [text.replace("result when", "result " + connector)]);
    assert.deepEqual(cues, [235000]);
  });
}

test("combine segments and emit once, ignoring speech from an earlier slide", async () => {
  const cues: number[] = [];
  const tracker = new Tracker(
    slide,
    2,
    async () => ({ approved: true }),
    (offset) => cues.push(offset),
  );
  await tracker.hear(current.text, 1);
  await tracker.hear("This decouples producers", 3);
  assert.deepEqual(cues, []);
  await tracker.hear("from consumers", 4);
  await tracker.hear(current.text, 5);
  assert.deepEqual(cues, [4]);
});

test("final slide cannot trigger inference", async () => {
  const tracker = new Tracker(
    { ...slide, next: undefined },
    0,
    async () => assert.fail(),
    () => assert.fail(),
  );
  await tracker.hear(current.text, 1);
});

test("coverage asks Bedrock about a paraphrase, while markers require matching closing words", async () => {
  const text = "Queues absorb traffic spikes. Background workers process events independently.";
  const speech = "Queues absorb traffic spikes. Workers process those events separately.";
  let attempts = 0;
  for (const marked of [true, false]) {
    const tracker = new Tracker(
      { ...slide, mode: "mic", current: { ...current, marked, text } },
      0,
      async () => {
        attempts++;
        return { approved: false };
      },
      () => assert.fail(),
    );
    await tracker.hear("We will discuss workers later", 10000);
    assert.equal(attempts, 0);
    await tracker.hear(speech, 100000);
    await tracker.hear("afterwards", 110000);
    assert.equal(attempts, marked ? 0 : 1);
  }
});

test("paraphrase explains weighted coverage and the matching closing terms", async () => {
  const text = "Queues absorb traffic spikes. Background workers process events independently.";
  const assessments: Assessment[] = [];
  const tracker = new Tracker(
    { ...slide, mode: "mic", current: { ...current, text, marked: false } },
    0,
    async () => ({ approved: false }),
    () => assert.fail(),
    (assessment) => assessments.push(assessment),
  );
  await tracker.hear("Queues absorb traffic spikes. Workers process those events separately.", 16000);
  assert.equal(assessments.length, 1);
  const assessment = assessments[0]!;
  assert.equal(assessment.approved, false);
  assert.equal(assessment.evidence.reason, "coverage");
  assert.deepEqual(assessment.evidence.terms, ["workers", "process", "events"]);
  assert.ok(assessment.evidence.coverage >= 0.6);
});

test("a timeout holds the slide and the latest queued ending gets a fresh verdict", async () => {
  let reject!: (error: Error) => void;
  const promise = new Promise<never>((_, fail) => {
    reject = fail;
  });
  const cues: number[] = [];
  const assessments: Assessment[] = [];
  let calls = 0;
  const tracker = new Tracker(
    { ...slide, mode: "mic" },
    0,
    async () => (++calls === 1 ? promise : { approved: true }),
    (offset) => cues.push(offset),
    (assessment) => assessments.push(assessment),
  );
  const pending = tracker.hear(current.text, 1600);
  await tracker.hear(current.text, 3200);
  await tracker.hear(current.text, 4800);
  assert.equal(calls, 1);
  reject(new DOMException("deadline", "TimeoutError"));
  await pending;
  assert.deepEqual(
    assessments.map((a) => [a.approved, a.unavailable]),
    [
      [false, true],
      [true, false],
    ],
  );
  assert.deepEqual(cues, [4800]);
});
