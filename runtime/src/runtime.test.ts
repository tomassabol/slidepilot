import { on, once } from "node:events";
import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import { WebSocket } from "ws";
import { createRuntime } from "./server.js";
import { atEnding, Tracker, type Visit } from "./tracker.js";

const current = { number: 1, title: "Events", text: "This decouples producers from consumers.", marked: true };
const next = { ...current, number: 2, title: "Failures" };
const slide: Visit = { type: "slide", mode: "text", connection: "test", version: 1, visit: 1, current, next };

test("a mention or pause is insufficient, closing sentence matches", () => {
  assert.equal(atEnding(current.text, "we will cover consumers later"), false);
  assert.equal(atEnding("", ""), false);
  assert.equal(atEnding("a b c d", "d c b a"), false);
  assert.equal(atEnding(current.text, "That decouples producers from consumers!"), true);
});

for (const connector of ["when", "and"]) {
  test(`high coverage ending in "${connector}" waits for the rest of the clause`, async () => {
    const start = "Workers manage requests, process refunds, collect payments and handle returns. " +
      "These operations can give us a very strange result";
    const end = "when we put an agent in front of it";
    const text = start + " " + end;
    const cues: number[] = [];
    const checked: string[] = [];
    const tracker = new Tracker({ ...slide, mode: "mic", current: { ...current, marked: false, text } }, 0,
      async (_, speech) => { checked.push(speech); return true; }, offset => cues.push(offset));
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
  const tracker = new Tracker(slide, 2, async () => true, offset => cues.push(offset));
  await tracker.hear(current.text, 1);
  await tracker.hear("This decouples producers", 3);
  assert.deepEqual(cues, []);
  await tracker.hear("from consumers", 4);
  await tracker.hear(current.text, 5);
  assert.deepEqual(cues, [4]);
});

test("final slide cannot trigger inference", async () => {
  const tracker = new Tracker({ ...slide, next: undefined }, 0, async () => assert.fail(), () => assert.fail());
  await tracker.hear(current.text, 1);
});

async function connect(t: TestContext, server: ReturnType<typeof createRuntime>) {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const addr = server.address();
  assert.ok(addr && typeof addr !== "string");
  const ws = new WebSocket("ws://127.0.0.1:" + addr.port + "/ws");
  t.after(() => { ws.terminate(); server.close(); });
  await once(ws, "open");
  return ws;
}

async function reply(ws: WebSocket) {
  const [data] = await once(ws, "message");
  return JSON.parse(data.toString());
}

test("AWS disabled by default, mic rejected", { timeout: 3000 }, async t => {
  const ws = await connect(t, createRuntime());
  ws.send(JSON.stringify({ ...slide, mode: "mic" }));
  const [code] = await once(ws, "close");
  assert.equal(code, 1008);
});

test("binary audio and control share a socket, delayed inference is discarded after a click",
     { timeout: 3000 }, async t => {
  let transcript!: (text: string, start: number, end: number) => void;
  let frames = 0;
  let release!: (value: boolean) => void;
  const slow = new Promise<boolean>(resolve => { release = resolve; });
  const server = createRuntime(async m => m.visit === 1 ? slow : true, () => ({
    listen(emit) { transcript = emit; return new Promise<void>(() => {}); },
    write(data) {
      assert.equal(data.length, 3200);
      transcript(current.text, frames * 1600, ++frames * 1600);
    },
    close() {}
  }));
  const ws = await connect(t, server);
  ws.send(JSON.stringify({ ...slide, mode: "mic" }));
  assert.equal((await reply(ws)).type, "ready");
  ws.send(Buffer.alloc(3200));
  ws.send(JSON.stringify({ ...slide, mode: "mic", visit: 2 }));
  assert.equal((await reply(ws)).visit, 2);
  release(true);
  ws.send(Buffer.alloc(3200));
  assert.deepEqual(await reply(ws), { type: "decision", visit: 2, connection: "test", offset: 3200, action: "advance" });
});

test("pause closes the old stream and resume discards its delayed words",
    { timeout: 3000 }, async t => {
  const sources: ((s: string, a: number, b: number) => void)[] = [];
  let closed = 0;
  const server = createRuntime(async () => true, () => ({
    listen(emit) { sources.push(emit); return new Promise<void>(() => {}); },
    write() {
      if (sources.length === 2) {
        sources[0]!(current.text, 1600, 1700);
        sources[1]!(current.text, 0, 1600);
      }
    },
    close() { closed++; }
  }));
  const ws = await connect(t, server);
  ws.send(JSON.stringify({ ...slide, mode: "mic" }));
  await reply(ws);
  ws.send(Buffer.alloc(3200));
  ws.send(JSON.stringify({ type: "pause", visit: 1, connection: "test" }));
  assert.equal((await reply(ws)).type, "paused");
  assert.equal(closed, 1);
  ws.send(JSON.stringify({ ...slide, mode: "mic", visit: 2 }));
  await reply(ws);
  ws.send(Buffer.alloc(3200));
  assert.equal((await reply(ws)).offset, 3200);
});

test("coverage asks Bedrock about a paraphrase, while markers require matching closing words", async () => {
  const text = "Queues absorb traffic spikes. Background workers process events independently.";
  const speech = "Queues absorb traffic spikes. Workers process those events separately.";
  let attempts = 0;
  for (const marked of [true,false]) {
    const tracker = new Tracker({ ...slide, mode: "mic", current: { ...current, marked, text } }, 0,
      async () => { attempts++; return false; }, () => assert.fail());
    await tracker.hear("We will discuss workers later", 10000);
    assert.equal(attempts, 0);
    await tracker.hear(speech, 100000);
    await tracker.hear("afterwards", 110000);
    assert.equal(attempts, marked ? 0 : 1);
  }
});

test("thirty minutes of synthetic frames with a blocked inference and a pause",
     { timeout: 15000 }, async t => {
  let chunks = 0, closed = 0, calls = 0;
  let finish!: () => void;
  const drained = new Promise<void>(resolve => { finish = resolve; });
  const server = createRuntime(async () => {
    calls++;
    return new Promise<boolean>(() => {}); // Deliberately never resolves.
  }, () => {
    let push!: (text: string, start: number, end: number) => void;
    let segment = 0;
    return {
      listen(emit) { push = emit; return new Promise<void>(() => {}); },
      write() {
        if (++chunks === 18000) finish();
        if (segment++ % 10 === 0) push(current.text, (segment-1)*1600, segment*1600);
      },
      close() { closed++; }
    };
  });
  const ws = await connect(t, server);
  const chunk = Buffer.alloc(3200);
  for (const visit of [1,2]) {
    ws.send(JSON.stringify({ ...slide, mode: "mic", visit }));
    await reply(ws);
    for (let i = 0; i < 9000; i++) {
      ws.send(chunk);
      if (i % 50 === 0) await new Promise<void>(r => setImmediate(r));
    }
    ws.send(JSON.stringify({ type: "pause", visit, connection: "test" }));
    assert.equal((await reply(ws)).type, "paused");
  }
  await drained;
  assert.equal(chunks, 18000);
  assert.equal(calls, 2);
  assert.equal(closed, 2);
});

test("opt-in transcript reflects matcher input, including after a suggestion", {timeout: 3000}, async t => {
  let emit!: (text: string, start: number, end: number) => void;
  let frames = 0;
  const server = createRuntime(async () => true, () => ({
    listen(push) { emit = push; return new Promise<void>(() => {}); },
    write() { emit(frames ? "More speech" : current.text, frames * 1600, ++frames * 1600); },
    close() {}
  }));
  const ws = await connect(t, server);
  // Multiple replies can arrive in a single WebSocket read.
  const messages = on(ws, "message");
  const read = async () => JSON.parse((await messages.next()).value[0].toString());
  ws.send(JSON.stringify({...slide, mode: "mic", metrics: true, transcript: true}));
  await read();
  ws.send(Buffer.alloc(3200));
  assert.deepEqual(await read(), {type: "transcript", connection:"test", visit:1, offset:1600, text:current.text});
  const assessment = await read();
  assert.equal(assessment.evidence.matches, 5);
  const cue = await read();
  assert.equal(cue.action, "advance");
  assert.deepEqual(cue.evidence, {reason:"closing_words", matches:5, total:5, ending:"this decouples producers from consumers"});
  ws.send(Buffer.alloc(3200));
  assert.equal((await read()).text, "More speech");
});

test("paraphrase explains weighted coverage and the matching closing terms", async () => {
  const text = "Queues absorb traffic spikes. Background workers process events independently.";
  const tracker = new Tracker({...slide, mode:"mic", current:{...current, text, marked:false}}, 0,
    async () => false, () => assert.fail(), assessment => {
      assert.equal(assessment.approved, false);
      assert.equal(assessment.evidence.reason, "coverage");
      assert.deepEqual(assessment.evidence.terms, ["workers", "process", "events"]);
      assert.ok(assessment.evidence.coverage >= 0.6);
    });
  await tracker.hear("Queues absorb traffic spikes. Workers process those events separately.", 16000);
});
