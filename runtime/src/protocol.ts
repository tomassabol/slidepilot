export type Context = { number: number; title: string; text: string; marked: boolean };
type Identity = { connection: string; visit: number };

type Slide = Identity & {
  type: "slide";
  version: 1;
  mode: "text" | "mic";
  current: Context;
  next?: Context;
};

export type Visit = Slide & { metrics?: boolean; transcript?: boolean };

type Command = Visit | (Identity & { type: "pause" }) | (Identity & { type: "text"; text: string });

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

function isContext(value: unknown): value is Context {
  return (
    isRecord(value) &&
    Number.isSafeInteger(value.number) &&
    typeof value.title === "string" &&
    typeof value.text === "string" &&
    typeof value.marked === "boolean"
  );
}

function isSlide(value: Record<string, unknown>): value is Slide & Record<string, unknown> {
  return (
    value.type === "slide" &&
    value.version === 1 &&
    (value.mode === "mic" || value.mode === "text") &&
    typeof value.connection === "string" &&
    value.connection.length > 0 &&
    typeof value.visit === "number" &&
    Number.isSafeInteger(value.visit) &&
    value.visit > 0 &&
    isContext(value.current) &&
    (value.next === undefined || isContext(value.next))
  );
}

export function parseCommand(
  data: Buffer,
  previous: Visit | undefined,
  paused: boolean,
): Command | undefined {
  const message: unknown = JSON.parse(data.toString());
  if (!isRecord(message)) throw new Error("Expected a command");

  if (isSlide(message)) {
    if (
      previous &&
      (message.mode !== previous.mode ||
        message.connection !== previous.connection ||
        message.visit <= previous.visit)
    ) {
      throw new Error("Invalid slide sequence");
    }
    return { ...message, metrics: message.metrics === true, transcript: message.transcript === true };
  }

  if (!previous) throw new Error("Missing slide");
  const { connection, visit } = previous;
  const current = message.connection === connection && message.visit === visit;
  if (current && message.type === "pause") return { type: "pause", connection, visit };
  if (!paused && message.type === "text" && previous.mode === "text" && typeof message.text === "string") {
    if (!current) return undefined;
    return { type: "text", connection, visit, text: message.text };
  }
  throw new Error("Unexpected command");
}
