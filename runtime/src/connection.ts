import { WebSocket } from "ws";
import { Tracker, type Judge } from "./matching/tracker.js";
import { parseCommand, type Visit } from "./protocol.js";
import { AudioTimeline, type SpeechStream } from "./speech/audio.js";

export interface AudioServices {
  judge: Judge;
  openStream: () => SpeechStream;
}

const acceptTextMatch: Judge = async () => ({ approved: true });

export class Connection {
  private current?: Tracker;
  private paused = false;
  private readonly audio?: AudioTimeline;

  constructor(
    private readonly socket: WebSocket,
    private readonly services?: AudioServices,
  ) {
    if (services) {
      this.audio = new AudioTimeline(
        services.openStream,
        (text, start, end) => this.hear(text, start, end),
        () => socket.close(1011, "Transcription unavailable"),
      );
    }
    socket.on("message", (data: Buffer, binary) => {
      try {
        this.receive(data, binary);
      } catch {
        socket.close(1008, "Invalid frame or audio backlog");
      }
    });
    socket.on("error", () => socket.terminate());
    socket.on("close", () => {
      this.current = undefined;
      this.audio?.stop();
    });
  }

  private receive(data: Buffer, binary: boolean) {
    const previous = this.current?.visit;
    if (binary) {
      if (this.paused || previous?.mode !== "mic" || !this.audio) throw new Error("Unexpected audio");
      this.audio.write(data);
      return;
    }
    const command = parseCommand(data, previous, this.paused);
    if (!command) return;
    switch (command.type) {
      case "slide":
        this.enter(command);
        break;
      case "pause":
        this.paused = true;
        this.audio?.stop();
        this.send(command, { type: "paused" });
        break;
      case "text":
        this.hear(command.text, 0, 0);
        break;
    }
  }

  private enter(visit: Visit) {
    const judge = visit.mode === "mic" ? this.services?.judge : acceptTextMatch;
    if (!judge) return this.socket.close(1008, "Microphone mode disabled");

    const tracker: Tracker = new Tracker(
      visit,
      this.audio?.samples ?? 0,
      judge,
      (offset, evidence) => {
        if (this.paused || this.current !== tracker) return;
        this.send(visit, { type: "decision", action: "advance", offset, evidence });
      },
      (assessment) => {
        // A late measurement can score a previous visit. It must never move a slide.
        if (visit.metrics === true && !this.paused) {
          this.send(visit, { type: "assessment", ...assessment });
        }
      },
    );
    this.current = tracker;
    this.paused = false;
    this.send(visit, { type: "ready" });
  }

  private hear(text: string, start: number, end: number) {
    const tracker = this.current;
    if (!tracker || this.paused || start < tracker.start) return;
    const { visit } = tracker;
    if (visit.transcript === true && visit.mode === "mic") {
      this.send(visit, { type: "transcript", offset: end, text });
    }
    void tracker.hear(text, end).catch(() => {
      if (!this.paused && this.current === tracker) this.socket.close(1011, "Inference unavailable");
    });
  }

  private send(
    identity: Pick<Visit, "connection" | "visit" | "transcript">,
    message: Record<string, unknown>,
  ) {
    if (this.socket.readyState !== WebSocket.OPEN) return;
    const { connection, visit, transcript } = identity;
    const { evidence, ...fields } = message;
    this.socket.send(
      JSON.stringify({ connection, visit, ...fields, evidence: transcript ? evidence : undefined }),
    );
  }
}
