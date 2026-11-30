// API-key gate for self-hosted Firecrawl, which has no auth of its own.
//
// Starts Firecrawl's harness (API and workers) with its API on localhost, then
// listens on $PORT and forwards only requests that send
// `Authorization: Bearer $FIRECRAWL_API_KEY`, the header every Firecrawl SDK sends.
// Open without the key: `/` and `/health/*`, so Railway's healthcheck works, and
// `/admin/*`, which Firecrawl itself guards with BULL_AUTH_KEY.
//
// The container exits when the harness exits, so Railway restarts both together.
import { spawn } from "node:child_process";
import { createHash, timingSafeEqual } from "node:crypto";
import http from "node:http";
import net from "node:net";

const log = (msg) => console.log(`[railway-gate] ${msg}`);
const PUBLIC_PORT = Number(process.env.PORT || 8080);
const API_PORT = Number(process.env.FIRECRAWL_INTERNAL_PORT || 3002);
const API_KEY = process.env.FIRECRAWL_API_KEY || "";

if (API_KEY.length < 16) {
  log("FIRECRAWL_API_KEY is missing or shorter than 16 characters. Refusing to start an open API.");
  process.exit(1);
}
for (const name of ["NUQ_DATABASE_URL", "REDIS_URL", "NUQ_RABBITMQ_URL", "PLAYWRIGHT_MICROSERVICE_URL"]) {
  if (!process.env[name]) log(`WARNING: ${name} is not set. Firecrawl will not work without it.`);
}

const digest = (s) => createHash("sha256").update(s).digest();
const KEY_DIGEST = digest(API_KEY);
const isOpen = (path) => path === "/" || path.startsWith("/health/") || path.startsWith("/admin/");
function allowed(req) {
  const path = (req.url || "/").split("?")[0];
  if (isOpen(path)) return true;
  const m = /^Bearer\s+(.+)$/i.exec(req.headers.authorization || "");
  return Boolean(m) && timingSafeEqual(digest(m[1].trim()), KEY_DIGEST);
}

const UNAUTHORIZED = JSON.stringify({
  success: false,
  error: "Unauthorized. Send the FIRECRAWL_API_KEY from Railway as 'Authorization: Bearer <key>'.",
});

const harness = spawn("node", ["dist/src/harness.js", "--start-docker"], {
  cwd: "/app",
  stdio: "inherit",
  env: { ...process.env, HOST: "127.0.0.1", PORT: String(API_PORT) },
});
harness.on("exit", (code, signal) => {
  log(`Firecrawl exited (${signal ?? code}). Stopping.`);
  process.exit(code ?? 1);
});
for (const sig of ["SIGTERM", "SIGINT"]) process.on(sig, () => harness.kill(sig));

const server = http.createServer((req, res) => {
  if (!allowed(req)) {
    res.writeHead(401, { "content-type": "application/json" }).end(UNAUTHORIZED);
    return;
  }
  const upstream = http.request(
    { host: "127.0.0.1", port: API_PORT, method: req.method, path: req.url, headers: req.headers },
    (up) => {
      res.writeHead(up.statusCode ?? 502, up.rawHeaders);
      up.pipe(res);
    },
  );
  upstream.on("error", () => {
    if (!res.headersSent) res.writeHead(502, { "content-type": "application/json" });
    res.end(JSON.stringify({ success: false, error: "Firecrawl is starting or not responding." }));
  });
  req.pipe(upstream);
});

// WebSocket upgrades (crawl status streams) get the same check, then a raw pipe.
server.on("upgrade", (req, socket, head) => {
  if (!allowed(req)) {
    socket.end(`HTTP/1.1 401 Unauthorized\r\ncontent-type: application/json\r\n\r\n${UNAUTHORIZED}`);
    return;
  }
  const upstream = net.connect(API_PORT, "127.0.0.1", () => {
    const lines = [`${req.method} ${req.url} HTTP/1.1`];
    for (let i = 0; i < req.rawHeaders.length; i += 2) lines.push(`${req.rawHeaders[i]}: ${req.rawHeaders[i + 1]}`);
    upstream.write(`${lines.join("\r\n")}\r\n\r\n`);
    if (head.length) upstream.write(head);
    upstream.pipe(socket).pipe(upstream);
  });
  upstream.on("error", () => socket.destroy());
  socket.on("error", () => upstream.destroy());
});

server.listen(PUBLIC_PORT, "::", () =>
  log(`Firecrawl ${process.env.FIRECRAWL_VERSION ?? ""} on port ${PUBLIC_PORT}; requests need the API key`),
);
