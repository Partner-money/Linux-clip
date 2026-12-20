#!/usr/bin/env node
/**
 * Expose a loopback-only dev server on 0.0.0.0 so the sandbox live preview can reach it.
 *
 *   node scripts/expose.mjs <listenPort> <targetPort> [--target-host 127.0.0.1]
 *
 * HyperFrames' `preview` binds 127.0.0.1 only, which a browser outside the sandbox
 * cannot reach. This is a plain HTTP/1.1 reverse proxy: it rewrites the Host header to
 * the target and streams both directions, so websockets (Studio's live reload) and
 * range requests keep working. No dependencies.
 */
import http from "node:http";
import net from "node:net";
import process from "node:process";

const [, , listenArg, targetArg, ...rest] = process.argv;
const listenPort = Number(listenArg ?? 8080);
const targetPort = Number(targetArg ?? 3002);
const hostFlag = rest.indexOf("--target-host");
const targetHost = hostFlag === -1 ? "127.0.0.1" : rest[hostFlag + 1];

if (!Number.isInteger(listenPort) || !Number.isInteger(targetPort)) {
  console.error("usage: node scripts/expose.mjs <listenPort> <targetPort> [--target-host 127.0.0.1]");
  process.exit(2);
}

const HOP_BY_HOP = new Set([
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
]);

const server = http.createServer((req, res) => {
  const headers = {};
  for (const [key, value] of Object.entries(req.headers)) {
    if (HOP_BY_HOP.has(key)) continue;
    headers[key] = value;
  }
  // The upstream dev server may validate Host / Origin; present it as a local request.
  headers.host = `${targetHost}:${targetPort}`;
  if (headers.origin) headers.origin = `http://${targetHost}:${targetPort}`;
  if (headers.referer) {
    headers.referer = String(headers.referer).replace(/^https?:\/\/[^/]+/, `http://${targetHost}:${targetPort}`);
  }

  const upstream = http.request(
    { host: targetHost, port: targetPort, method: req.method, path: req.url, headers },
    (up) => {
      const outHeaders = {};
      for (const [key, value] of Object.entries(up.headers)) {
        if (HOP_BY_HOP.has(key)) continue;
        outHeaders[key] = value;
      }
      res.writeHead(up.statusCode ?? 502, outHeaders);
      up.pipe(res);
    },
  );

  upstream.on("error", (err) => {
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain; charset=utf-8" });
    res.end(`upstream ${targetHost}:${targetPort} error: ${err.message}\n`);
  });

  req.pipe(upstream);
});

// Upgrade (websocket) — used by the Studio live-reload channel.
server.on("upgrade", (req, socket, head) => {
  const upstream = net.connect(targetPort, targetHost, () => {
    const lines = [`${req.method} ${req.url} HTTP/1.1`];
    for (const [key, value] of Object.entries(req.headers)) {
      lines.push(key.toLowerCase() === "host" ? `Host: ${targetHost}:${targetPort}` : `${key}: ${value}`);
    }
    upstream.write(lines.join("\r\n") + "\r\n\r\n");
    if (head?.length) upstream.write(head);
    upstream.pipe(socket);
    socket.pipe(upstream);
  });
  upstream.on("error", () => socket.destroy());
  socket.on("error", () => upstream.destroy());
});

server.on("error", (err) => {
  console.error(`[expose] ${err.message}`);
  process.exit(1);
});

server.listen(listenPort, "0.0.0.0", () => {
  console.log(`[expose] http://0.0.0.0:${listenPort} -> http://${targetHost}:${targetPort}`);
});
