export const sampleRate = 16_000;
const samplesPerFrame = sampleRate / 10;
const frameBytes = samplesPerFrame * 2;

export type TranscriptHandler = (text: string, start: number, end: number) => void;

export interface SpeechStream {
  listen(emit: TranscriptHandler): Promise<void>;
  write(data: Buffer): void;
  close(): void;
}

// Transcribe restarts at zero after a pause. Visit offsets span the whole connection.
export class AudioTimeline {
  private stream?: SpeechStream;
  private sent = 0;

  constructor(
    private readonly open: () => SpeechStream,
    private readonly hear: TranscriptHandler,
    private readonly onFailure: () => void,
  ) {}

  get samples() {
    return this.sent;
  }

  write(data: Buffer) {
    if (data.length !== frameBytes) throw new Error("Invalid PCM frame size");
    // Open a billable stream only after the client sends its first frame.
    const stream = this.stream ?? this.start();
    stream.write(data);
    this.sent += samplesPerFrame;
  }

  stop() {
    const previous = this.stream;
    this.stream = undefined;
    previous?.close();
  }

  private start() {
    const stream = this.open();
    this.stream = stream;
    const base = this.sent;
    const ended = () => {
      if (this.stream === stream) this.onFailure();
    };
    void stream
      .listen((text, start, end) => {
        if (this.stream === stream) this.hear(text, base + start, base + end);
      })
      .then(ended, ended);
    return stream;
  }
}
