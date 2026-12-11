import { createServer, type IncomingMessage } from "node:http";
import { WebSocketServer, WebSocket } from "ws";
import { SpeechStream } from "./aws.js";
import { Tracker, isVisit, type Judge } from "./tracker.js";

type AudioInput = Pick<SpeechStream, "listen" | "write" | "close">;

export function createRuntime(judge?: Judge, openStream: () => AudioInput = () => new SpeechStream(), managed = false) {
  const server = createServer((req, res) => {
    if (req.url !== "/ping") return res.writeHead(404).end();
    res.writeHead(200, { "Content-Type": "application/json" }).end('{"status":"Healthy"}');
  });
  const wss = new WebSocketServer({
    server, path: "/ws", maxPayload: 64 * 1024,
    // Only the native CLI connects. Refuse browser-originated connections to localhost.
    verifyClient: ({ req }: { req: IncomingMessage }) => managed || req.headers.origin === undefined
  });
  const local: Judge = async () => true;
  wss.on("connection", (ws) => {
    let current: Tracker | undefined;
    let speech: AudioInput | undefined;
    let samples = 0;
    let paused = false;
    function stopAudio() {
      const old = speech;
      speech = undefined;
      old?.close();
    }
    function send(message: object) {
      if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(message));
    }
    function hear(text: string, start: number, end: number) {
      const tracker = current;
      if (!tracker || paused || start < tracker.start) return;
      const { connection, visit, transcript, mode } = tracker.visit;
      // Send exactly the stable words the matcher consumes, even after a cue.
      if (transcript === true && mode === "mic") {
        send({ type: "transcript", connection, visit, offset: end, text });
      }
      void tracker.hear(text, end).catch(() => {
        if (!paused && current === tracker) ws.close(1011, "Inference unavailable");
      });
    }
    ws.on("message", (data: Buffer, binary) => {
      try {
        if (binary) {
          if (paused || current?.visit.mode !== "mic" || data.length !== 3200) throw Error();
          // Wait for macOS microphone permission before opening a billable stream.
          if (!speech) {
            const stream = speech = openStream();
            const base = samples;
            const ended = () => {
              if (speech === stream) ws.close(1011, "Transcription unavailable");
            };
            void stream.listen((text, start, end) => {
              if (speech === stream) hear(text, base + start, base + end);
            }).then(ended, ended);
          }
          speech.write(data);
          samples += data.length / 2;
          return;
        }
        const msg = JSON.parse(data.toString());
        const prev = current?.visit;
        if (msg?.type === "pause" && prev && msg.visit === prev.visit && msg.connection === prev.connection) {
          paused = true;
          stopAudio();
          send({type: "paused", visit: prev.visit, connection: prev.connection});
          return;
        }
        if (!paused && msg?.type === "text" && prev?.mode === "text" && typeof msg.text === "string") {
          if (msg.visit === prev.visit && msg.connection === prev.connection) hear(msg.text, 0, 0);
          return;
        }
        if (!isVisit(msg) || (prev && (msg.mode !== prev.mode || msg.connection !== prev.connection ||
            msg.visit <= prev.visit))) throw Error();
        if (msg.mode === "mic" && !judge) return ws.close(1008, "Microphone mode disabled");
        const { connection, visit } = msg;
        const tracker: Tracker = new Tracker(msg, samples, msg.mode === "mic" ? judge! : local, (offset, evidence) => {
          if (!paused && current === tracker) send({ type: "decision", connection, visit, action: "advance", offset,
            ...(msg.transcript === true ? { evidence } : {}) });
        }, assessment => {
          // A separate measurement can arrive after a click. It is never a command.
          if (msg.metrics === true && !paused) {
            const { evidence, ...metrics } = assessment;
            send({ type: "assessment", connection, visit, ...metrics,
              ...(msg.transcript === true ? { evidence } : {}) });
          }
        });
        current = tracker;
        paused = false;
        send({ type: "ready", connection, visit });
      } catch {
        ws.close(1008, "Invalid frame or audio backlog");
      }
    });
    ws.on("error", () => ws.terminate());
    ws.on("close", () => { current = undefined; stopAudio(); });
  });
  return server;
}
