import { once } from "node:events";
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
