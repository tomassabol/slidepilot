import { test } from "node:test";
import assert from "node:assert/strict";
import { Segments } from "./segments.js";

test("stable words are consumed once, revised partial tails replace guesses", () => {
  const segments = new Segments();
  const heard: string[] = [];
  function push(partial: boolean, last: string) {
    segments.push({ IsPartial: partial, Alternatives: [{ Items: [
      { StartTime: 0, EndTime: 0.1, Content: "First", Stable: true },
      { StartTime: 0.1, EndTime: 0.3, Content: last, Stable: false }
    ] }] }, text => heard.push(text));
  }
  push(true, "guess");
  push(true, "revision");
  push(false, "final");
  push(false, "final");
  assert.deepEqual(heard, ["First", "final"]);
});
