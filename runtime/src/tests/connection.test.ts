import { on, once } from "node:events";
import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import { WebSocket } from "ws";
import { createRuntime } from "../server.js";
import { current, slide } from "./fixture.js";
import type { Visit } from "../protocol.js";
import type { SpeechStream } from "../speech/audio.js";

function audioServer(judge: (visit: Visit) => Promise<boolean>, openStream: () => SpeechStream) {
  return createRuntime({ audio: { judge: async (visit) => ({ approved: await judge(visit) }), openStream } });
}

async function connect(t: TestContext, server: ReturnType<typeof createRuntime>) {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const addr = server.address();
  assert.ok(addr && typeof addr !== "string");
  const ws = new WebSocket("ws://127.0.0.1:" + addr.port + "/ws");
  t.after(() => {
    ws.terminate();
    server.close();
  });
  await once(ws, "open");
  return ws;
}

async function reply(ws: WebSocket) {
  const [data] = await once(ws, "message");
  return JSON.parse(data.toString());
}

test("AWS disabled by default, mic rejected", { timeout: 3000 }, async (t) => {
  const ws = await connect(t, createRuntime());
  ws.send(JSON.stringify({ ...slide, mode: "mic" }));
  const [code] = await once(ws, "close");
  assert.equal(code, 1008);
});

test(
  "binary audio and control share a socket, delayed inference is discarded after a click",
  { timeout: 3000 },
  async (t) => {
    let transcript!: (text: string, start: number, end: number) => void;
    let frames = 0;
    let release!: (value: boolean) => void;
    const slow = new Promise<boolean>((resolve) => {
      release = resolve;
    });
    const server = audioServer(
      async (m) => (m.visit === 1 ? slow : true),
      () => ({
        listen(emit) {
          transcript = emit;
          return new Promise<void>(() => {});
        },
        write(data) {
          assert.equal(data.length, 3200);
          transcript(current.text, frames * 1600, ++frames * 1600);
        },
        close() {},
      }),
    );
    const ws = await connect(t, server);
    ws.send(JSON.stringify({ ...slide, mode: "mic" }));
    assert.equal((await reply(ws)).type, "ready");
    ws.send(Buffer.alloc(3200));
    ws.send(JSON.stringify({ ...slide, mode: "mic", visit: 2 }));
    assert.equal((await reply(ws)).visit, 2);
    release(true);
    ws.send(Buffer.alloc(3200));
    assert.deepEqual(await reply(ws), {
      type: "decision",
      visit: 2,
      connection: "test",
      offset: 3200,
      action: "advance",
    });
  },
);

test("pause closes the old stream and resume discards its delayed words", { timeout: 3000 }, async (t) => {
  const sources: ((s: string, a: number, b: number) => void)[] = [];
  let closed = 0;
  const server = audioServer(
    async () => true,
    () => ({
      listen(emit) {
        sources.push(emit);
        return new Promise<void>(() => {});
      },
      write() {
        if (sources.length === 2) {
          sources[0]!(current.text, 1600, 1700);
          sources[1]!(current.text, 0, 1600);
        }
      },
      close() {
        closed++;
      },
    }),
  );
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

test(
  "thirty minutes of synthetic frames with a blocked inference and a pause",
  { timeout: 15000 },
  async (t) => {
    let chunks = 0,
      closed = 0,
      calls = 0;
    const server = audioServer(
      async () => {
        calls++;
        return new Promise<boolean>(() => {}); // Deliberately never resolves.
      },
      () => {
        let push!: (text: string, start: number, end: number) => void;
        let segment = 0;
        return {
          listen(emit) {
            push = emit;
            return new Promise<void>(() => {});
          },
          write() {
            chunks++;
            if (segment++ % 10 === 0) push(current.text, (segment - 1) * 1600, segment * 1600);
          },
          close() {
            closed++;
          },
        };
      },
    );
    const ws = await connect(t, server);
    const chunk = Buffer.alloc(3200);
    for (const visit of [1, 2]) {
      ws.send(JSON.stringify({ ...slide, mode: "mic", visit }));
      await reply(ws);
      for (let i = 0; i < 9000; i++) {
        ws.send(chunk);
        if (i % 50 === 0) await new Promise<void>((r) => setImmediate(r));
      }
      ws.send(JSON.stringify({ type: "pause", visit, connection: "test" }));
      assert.equal((await reply(ws)).type, "paused");
    }
    assert.equal(chunks, 18000);
    assert.equal(calls, 2);
    assert.equal(closed, 2);
  },
);

test(
  "opt-in transcript reflects matcher input, including after a suggestion",
  { timeout: 3000 },
  async (t) => {
    let emit!: (text: string, start: number, end: number) => void;
    let frames = 0;
    const server = audioServer(
      async () => true,
      () => ({
        listen(push) {
          emit = push;
          return new Promise<void>(() => {});
        },
        write() {
          emit(frames ? "More speech" : current.text, frames * 1600, ++frames * 1600);
        },
        close() {},
      }),
    );
    const ws = await connect(t, server);
    // Multiple replies can arrive in a single WebSocket read.
    const messages = on(ws, "message");
    const read = async () => JSON.parse((await messages.next()).value[0].toString());
    ws.send(JSON.stringify({ ...slide, mode: "mic", metrics: true, transcript: true }));
    await read();
    ws.send(Buffer.alloc(3200));
    assert.deepEqual(await read(), {
      type: "transcript",
      connection: "test",
      visit: 1,
      offset: 1600,
      text: current.text,
    });
    const assessment = await read();
    assert.equal(assessment.evidence.matches, 5);
    const cue = await read();
    assert.equal(cue.action, "advance");
    assert.deepEqual(cue.evidence, {
      reason: "closing_words",
      matches: 5,
      total: 5,
      ending: "this decouples producers from consumers",
    });
    ws.send(Buffer.alloc(3200));
    assert.equal((await read()).text, "More speech");
  },
);

test("paused connections reject even stale text", { timeout: 3000 }, async (t) => {
  const ws = await connect(t, createRuntime());
  ws.send(JSON.stringify(slide));
  assert.equal((await reply(ws)).type, "ready");
  ws.send(JSON.stringify({ type: "pause", visit: 1, connection: "test" }));
  assert.equal((await reply(ws)).type, "paused");
  ws.send(JSON.stringify({ type: "text", visit: 0, connection: "test", text: current.text }));
  const [code] = await once(ws, "close");
  assert.equal(code, 1008);
});

test("only explicit opt-in can expose evidence in a decision", { timeout: 3000 }, async (t) => {
  const ws = await connect(t, createRuntime());
  ws.send(JSON.stringify({ ...slide, transcript: "true", metrics: 1 }));
  assert.equal((await reply(ws)).type, "ready");
  ws.send(JSON.stringify({ type: "text", visit: 1, connection: "test", text: current.text }));
  assert.deepEqual(await reply(ws), {
    type: "decision",
    visit: 1,
    connection: "test",
    offset: 0,
    action: "advance",
  });
});
