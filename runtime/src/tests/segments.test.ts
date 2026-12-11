import { test } from "node:test";
import assert from "node:assert/strict";
import { Segments } from "../aws/segments.js";

test("stable words are consumed once, revised partial tails replace guesses", () => {
  const segments = new Segments();
  const heard: string[] = [];
  function push(partial: boolean, last: string) {
    segments.push(
      {
        IsPartial: partial,
        Alternatives: [
          {
            Items: [
              { StartTime: 0, EndTime: 0.1, Content: "First", Stable: true },
              { StartTime: 0.1, EndTime: 0.3, Content: last, Stable: false },
            ],
          },
        ],
      },
      (text) => heard.push(text),
    );
  }
  push(true, "guess");
  push(true, "revision");
  push(false, "final");
  push(false, "final");
  assert.deepEqual(heard, ["First", "final"]);
});

test("itemless finals use sample offsets and cannot replay a partial", () => {
  const segments = new Segments();
  const heard: [string, number, number][] = [];
  const emit = (text: string, start: number, end: number) => heard.push([text, start, end]);
  segments.push(
    {
      IsPartial: true,
      Alternatives: [{ Items: [{ StartTime: 0, EndTime: 0.1, Content: "First", Stable: true }] }],
    },
    emit,
  );
  segments.push(
    { IsPartial: false, StartTime: 0, EndTime: 0.2, Alternatives: [{ Transcript: "First again" }] },
    emit,
  );
  segments.push(
    { IsPartial: false, StartTime: 0.2, EndTime: 0.3, Alternatives: [{ Transcript: "Second" }] },
    emit,
  );
  assert.deepEqual(heard, [
    ["First", 0, 1600],
    ["Second", 3200, 4800],
  ]);
});
