import { createServer, type IncomingMessage } from "node:http";
import { pathToFileURL } from "node:url";
import { WebSocketServer, WebSocket } from "ws";
import { bedrock, SpeechStream } from "./aws.js";
import { Tracker, isVisit, type Judge } from "./tracker.js";

type AudioInput = Pick<SpeechStream, "listen" | "write" | "close">;

export function createRuntime(judge?: Judge, openStream: () => AudioInput = () => new SpeechStream()) {
  const server = createServer((req, res) => {
    if (req.url !== "/ping") return res.writeHead(404).end();
    res.writeHead(200, { "Content-Type": "application/json" }).end('{"status":"Healthy"}');
  });
  const wss = new WebSocketServer({
    server, path: "/ws", maxPayload: 64 * 1024,
    // Only the native CLI connects. Refuse browser-originated connections to localhost.
    verifyClient: ({ req }: { req: IncomingMessage }) => req.headers.origin === undefined
  });
  const local: Judge = async () => true;
  wss.on("connection", (ws) => {
    let current: Tracker | undefined;
    let speech: AudioInput | undefined;
    let samples = 0;
    function send(message: object) {
      if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(message));
    }
    function hear(text: string, start: number, end: number) {
      const tracker = current;
      if (!tracker || start < tracker.start) return;
      void tracker.hear(text, end).catch(() => {
        if (current === tracker) ws.close(1011, "Inference unavailable");
      });
    }
    ws.on("message", (data: Buffer, binary) => {
      try {
        if (binary) {
          if (current?.visit.mode !== "mic" || data.length !== 3200) throw Error();
          // Wait for macOS microphone permission before opening a billable stream.
          if (!speech) {
            speech = openStream();
            const ended = () => ws.close(1011, "Transcription unavailable");
            void speech.listen(hear).then(ended, ended);
          }
          speech.write(data);
          samples += data.length / 2;
          return;
        }
        const msg = JSON.parse(data.toString());
        const prev = current?.visit;
        if (msg?.type === "text" && prev?.mode === "text" && typeof msg.text === "string") {
          if (msg.visit === prev.visit && msg.connection === prev.connection) hear(msg.text, 0, 0);
          return;
        }
        if (!isVisit(msg) || (prev && (msg.mode !== prev.mode || msg.connection !== prev.connection ||
            msg.visit <= prev.visit))) throw Error();
        if (msg.mode === "mic" && !judge) return ws.close(1008, "Microphone mode disabled");
        const { connection, visit } = msg;
        const tracker: Tracker = new Tracker(msg, samples, msg.mode === "mic" ? judge! : local, offset => {
          if (current === tracker) send({ type: "decision", connection, visit, action: "advance", offset });
        });
        current = tracker;
        send({ type: "ready", connection, visit });
      } catch {
        ws.close(1008, "Invalid frame or audio backlog");
      }
    });
    ws.on("error", () => ws.terminate());
    ws.on("close", () => speech?.close());
  });
  return server;
}

if (import.meta.url === pathToFileURL(process.argv[1]!).href) {
  const live = process.argv.includes("--aws");
  const model = live ? process.env.BEDROCK_MODEL_ID : undefined;
  if (live && (!model || !process.env.AWS_REGION)) throw Error("Set AWS_REGION and BEDROCK_MODEL_ID.");
  const port = Number(process.env.PORT ?? 8080);
  createRuntime(model ? bedrock(model) : undefined).listen(port, "127.0.0.1", () => {
    console.log("SlidePilot listening at ws://127.0.0.1:%d/ws (%s)", port, live ? "AWS mic enabled" : "local text only");
  });
}
