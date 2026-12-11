import type { Visit } from "../protocol.js";

export const current = {
  number: 1,
  title: "Events",
  text: "This decouples producers from consumers.",
  marked: true,
};
const next = { ...current, number: 2, title: "Failures" };
export const slide: Visit = {
  type: "slide",
  mode: "text",
  connection: "test",
  version: 1,
  visit: 1,
  current,
  next,
};
