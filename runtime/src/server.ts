import { createServer, type IncomingMessage } from "node:http";
import { WebSocketServer } from "ws";
import { Connection, type AudioServices } from "./connection.js";

interface RuntimeOptions {
  audio?: AudioServices;
  managed?: boolean;
}

export function createRuntime({ audio, managed = false }: RuntimeOptions = {}) {
  const server = createServer((req, res) => {
    if (req.url !== "/ping") return res.writeHead(404).end();
    res.writeHead(200, { "Content-Type": "application/json" }).end('{"status":"Healthy"}');
  });
  const sockets = new WebSocketServer({
    server,
    path: "/ws",
    maxPayload: 64 * 1024,
    // Only the native CLI connects. Refuse browser-originated connections to localhost.
    verifyClient: ({ req }: { req: IncomingMessage }) => managed || req.headers.origin === undefined,
  });
  sockets.on("connection", (socket) => new Connection(socket, audio));
  return server;
}
