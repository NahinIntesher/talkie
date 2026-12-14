import { createRequire } from 'node:module'; const require = createRequire(import.meta.url);

// services/media/src/main.ts
import { randomBytes as randomBytes2 } from "node:crypto";
import sharp from "sharp";
import { z as z3 } from "zod";

// packages/core/src/config.ts
import { existsSync, readFileSync } from "node:fs";
import { networkInterfaces } from "node:os";
import { isAbsolute, resolve } from "node:path";
import { config as loadDotenv } from "dotenv";
import { z } from "zod";
var loaded = false;
var envDirectory = process.cwd();
function loadEnvFile() {
  if (loaded) return;
  loaded = true;
  for (const directory of [process.cwd(), resolve(process.cwd(), "../..")]) {
    const candidate = resolve(directory, ".env");
    if (existsSync(candidate)) {
      loadDotenv({ path: candidate, quiet: true });
      envDirectory = directory;
      return;
    }
  }
}
var configPath = (path) => isAbsolute(path) ? path : resolve(envDirectory, path);
var bool = z.enum(["true", "false", "1", "0"]).transform((value) => value === "true" || value === "1");
var baseEnvSchema = z.object({
  NODE_ENV: z.enum(["development", "test", "production"]).default("development"),
  LOG_LEVEL: z.enum(["fatal", "error", "warn", "info", "debug", "trace"]).default("info"),
  HOST: z.string().default("0.0.0.0"),
  PUBLIC_ORIGIN: z.url().default("http://localhost:3000"),
  /** Extra allowed browser origins, comma separated. */
  CORS_ORIGINS: z.string().default(""),
  DB_HOST: z.string().default("127.0.0.1"),
  DB_PORT: z.coerce.number().int().positive().default(3306),
  DB_USER: z.string().default("root"),
  DB_PASSWORD: z.string().default(""),
  /** Read the database password from this file (Docker secret) when DB_PASSWORD is empty. */
  DB_PASSWORD_FILE: z.string().optional(),
  /**
   * Hosting that dictates database names (cPanel: `account_…`): `talkie_auth` becomes `<prefix>auth`, and so on.
   * Empty keeps the default `talkie_<service>` names.
   */
  DB_NAME_PREFIX: z.string().regex(/^[A-Za-z0-9_]*$/).default(""),
  /**
   * Hosting with a single database: every service uses this one. The few table names two services share
   * (outbox, processed_events, poll_votes) get the service's name in front, e.g. `chat_outbox`.
   */
  DB_SHARED_NAME: z.string().regex(/^[A-Za-z0-9_]*$/).default(""),
  DB_POOL_SIZE: z.coerce.number().int().positive().default(10),
  DB_POOL_SHARED: z.enum(["true", "false"]).default("false").transform((value) => value === "true"),
  AUTH_URL: z.url().default("http://127.0.0.1:4101"),
  DB_SSL: bool.default(false),
  REDIS_URL: z.string().optional(),
  /**
   * `redis` with Docker (several processes and replicas); `process` when every service runs in one Node.js process
   * (cPanel); `mysql` lets separate local processes share events without Redis (development).
   */
  BUS_DRIVER: z.enum(["redis", "mysql", "memory", "process"]).default("mysql"),
  /** Snowflake worker id, unique per running replica (0–1023). `auto` derives it from the container's IP address. */
  WORKER_ID: z.union([z.literal("auto"), z.coerce.number().int().min(0).max(1023)]).default(0),
  JWT_PUBLIC_KEY: z.string().optional(),
  JWT_PUBLIC_KEY_FILE: z.string().optional(),
  JWT_ISSUER: z.string().default("talkie-auth"),
  JWT_AUDIENCE: z.string().default("talkie"),
  /** Shared secret for service-to-service calls on the private network. */
  INTERNAL_TOKEN: z.string().min(32).default("development-internal-token-change-me-0000"),
  /**
   * Which proxies are believed about the client address: `true` (all, unsafe), `false`, or addresses and presets
   * (comma separated). The default believes only proxies on this machine or the private network, so a client cannot
   * fake its address with its own X-Forwarded-For header.
   */
  TRUST_PROXY: z.string().default("loopback, linklocal, uniquelocal").transform((value) => value === "true" ? true : value === "false" ? false : value)
});
var databaseName = (env2, name) => env2.DB_SHARED_NAME && name.startsWith("talkie_") ? env2.DB_SHARED_NAME : env2.DB_NAME_PREFIX && name.startsWith("talkie_") ? env2.DB_NAME_PREFIX + name.slice("talkie_".length) : name;
function sharedTableNames(env2, name) {
  if (!env2.DB_SHARED_NAME || !name.startsWith("talkie_")) return null;
  const service2 = name.slice("talkie_".length);
  const renames = { outbox: `${service2}_outbox`, processed_events: `${service2}_processed_events`, schema_migrations: `${service2}_schema_migrations` };
  if (service2 === "meet") renames.poll_votes = "meet_poll_votes";
  if (service2 === "bus") Object.assign(renames, { events: "bus_events", consumer_offsets: "bus_consumer_offsets" });
  return renames;
}
function tableRewriter(renames) {
  if (!renames || !Object.keys(renames).length) return (sql) => sql;
  const pattern = new RegExp(String.raw`(?<![\w` + "`" + String.raw`.])(` + Object.keys(renames).join("|") + String.raw`)(?![\w` + "`" + String.raw`])`, "g");
  const cache = /* @__PURE__ */ new Map();
  return (sql) => {
    let out = cache.get(sql);
    if (out === void 0) {
      out = sql.replace(pattern, (word) => renames[word]);
      if (cache.size < 5e3) cache.set(sql, out);
    }
    return out;
  };
}
function workerIdFromAddress() {
  for (const list of Object.values(networkInterfaces())) {
    for (const address of list ?? []) {
      if (address.family === "IPv4" && !address.internal) {
        const [, , c, d] = address.address.split(".").map(Number);
        return (c & 3) << 8 | d;
      }
    }
  }
  return 0;
}
function loadConfig(extra) {
  loadEnvFile();
  const schema = baseEnvSchema.extend(extra);
  const parsed = schema.safeParse(process.env);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((issue) => `  ${issue.path.join(".")}: ${issue.message}`);
    throw new Error(`Invalid configuration:
${issues.join("\n")}`);
  }
  const value = parsed.data;
  if (value.WORKER_ID === "auto") value.WORKER_ID = workerIdFromAddress();
  if (!value.DB_PASSWORD && value.DB_PASSWORD_FILE) value.DB_PASSWORD = readFileSync(configPath(value.DB_PASSWORD_FILE), "utf8").trim();
  if (value.NODE_ENV === "production" && value.INTERNAL_TOKEN.startsWith("development-"))
    throw new Error("Invalid configuration:\n  INTERNAL_TOKEN must be set to a strong secret in production");
  return value;
}

// packages/core/src/errors.ts
var statusOf = {
  bad_request: 400,
  validation_failed: 422,
  unauthorized: 401,
  forbidden: 403,
  not_found: 404,
  conflict: 409,
  rate_limited: 429,
  otp_invalid: 400,
  otp_expired: 410,
  otp_attempts_exceeded: 429,
  username_taken: 409,
  username_reserved: 409,
  device_limit: 409,
  session_revoked: 401,
  blocked: 403,
  devices_changed: 409,
  unavailable: 503,
  internal: 500
};
var AppError = class extends Error {
  constructor(code, message, details) {
    super(message);
    this.code = code;
    this.details = details;
    this.name = "AppError";
    this.status = statusOf[code];
  }
  code;
  details;
  status;
};
var fail = (code, message, details) => {
  throw new AppError(code, message, details);
};

// packages/core/src/logger.ts
import pino from "pino";
function createLogger(service2, level = "info") {
  return pino({
    name: service2,
    level,
    base: { service: service2 },
    timestamp: pino.stdTimeFunctions.isoTime,
    redact: {
      paths: [
        "req.headers.authorization",
        "req.headers.cookie",
        'req.headers["x-internal-token"]',
        'res.headers["set-cookie"]',
        "*.password",
        "*.code",
        "*.refreshToken",
        "*.accessToken",
        "*.token"
      ],
      censor: "[redacted]"
    }
  });
}

// packages/core/src/server.ts
import Fastify from "fastify";
import cors from "@fastify/cors";
import helmet from "@fastify/helmet";
import rateLimit from "@fastify/rate-limit";
import { Redis } from "ioredis";
import { randomUUID } from "node:crypto";
import { ZodError } from "zod";

// packages/core/src/crypto.ts
import { createHash, createHmac, randomBytes, randomInt, timingSafeEqual } from "node:crypto";
var safeEqual = (a, b) => a.length === b.length && timingSafeEqual(a, b);

// packages/core/src/server.ts
async function createService(options) {
  const { env: env2, name } = options;
  const log = createLogger(name, env2.LOG_LEVEL);
  const fastifyOptions = {
    loggerInstance: log,
    trustProxy: env2.TRUST_PROXY,
    bodyLimit: options.bodyLimit ?? 1024 * 1024,
    genReqId: (req) => {
      const given = req.headers["x-request-id"];
      return typeof given === "string" && /^[\w-]{8,64}$/.test(given) ? given : randomUUID();
    },
    ajv: { customOptions: { removeAdditional: "all", coerceTypes: false } }
  };
  const app2 = Fastify(fastifyOptions);
  const internalToken = Buffer.from(env2.INTERNAL_TOKEN);
  const redis = env2.REDIS_URL ? new Redis(env2.REDIS_URL, { lazyConnect: false, maxRetriesPerRequest: 2, enableAutoPipelining: true }) : null;
  redis?.on("error", (error) => log.warn({ err: error }, "redis error"));
  app2.addHook("onSend", async (request, reply) => {
    reply.header("x-request-id", request.id);
  });
  await app2.register(helmet, { contentSecurityPolicy: false, crossOriginResourcePolicy: { policy: "same-site" } });
  const origins = /* @__PURE__ */ new Set([env2.PUBLIC_ORIGIN, ...env2.CORS_ORIGINS.split(",").map((o) => o.trim()).filter(Boolean)]);
  await app2.register(cors, {
    origin: (origin, callback) => callback(null, !origin || origins.has(origin)),
    credentials: true,
    methods: ["GET", "POST", "PUT", "PATCH", "DELETE"],
    maxAge: 600
  });
  await app2.register(rateLimit, {
    global: true,
    max: options.rateLimitPerMinute ?? 300,
    timeWindow: "1 minute",
    ...redis ? { redis, nameSpace: `rl:${name}:` } : {},
    keyGenerator: (request) => request.auth?.userId ?? request.ip,
    allowList: (request) => {
      const token = request.headers["x-internal-token"];
      return request.routeOptions.url?.startsWith("/internal/") === true && typeof token === "string" && safeEqual(Buffer.from(token), internalToken);
    },
    errorResponseBuilder: (_request, context) => new AppError("rate_limited", "Too many requests. Please slow down.", { retryAfterSeconds: Math.ceil(context.ttl / 1e3) })
  });
  app2.setErrorHandler((error, request, reply) => {
    if (error instanceof AppError) {
      return reply.status(error.status).send({ error: { code: error.code, message: error.message, details: error.details } });
    }
    if (error instanceof ZodError) {
      return reply.status(422).send({
        error: {
          code: "validation_failed",
          message: "Some fields are not valid.",
          details: { fields: error.issues.map((issue) => ({ path: issue.path.join("."), message: issue.message })) }
        }
      });
    }
    const err = error;
    if (err.validation) {
      return reply.status(422).send({ error: { code: "validation_failed", message: err.message ?? "Invalid request." } });
    }
    if (err.statusCode && err.statusCode >= 400 && err.statusCode < 500) {
      return reply.status(err.statusCode).send({ error: { code: "bad_request", message: err.message ?? "Bad request." } });
    }
    request.log.error({ err: error }, "unhandled error");
    return reply.status(500).send({ error: { code: "internal", message: "Something went wrong. Please try again." } });
  });
  app2.setNotFoundHandler(
    (_request, reply) => reply.status(404).send({ error: { code: "not_found", message: "Not found." } })
  );
  app2.get("/healthz", { config: { rateLimit: false } }, async () => ({ status: "ok", service: name }));
  app2.get("/readyz", { config: { rateLimit: false } }, async (_request, reply) => {
    try {
      await options.ready?.();
      if (redis) await redis.ping();
      return { status: "ready", service: name };
    } catch (error) {
      log.warn({ err: error }, "not ready");
      return reply.status(503).send({ status: "not_ready", service: name });
    }
  });
  const steps = [];
  let stopping = false;
  const shutdown = async (signal) => {
    if (stopping) return;
    stopping = true;
    log.info({ signal }, "shutting down");
    const timer = setTimeout(() => process.exit(1), 15e3);
    timer.unref();
    try {
      await app2.close();
      for (const step of steps.reverse()) await step();
      await redis?.quit();
    } catch (error) {
      log.error({ err: error }, "shutdown failed");
    }
    process.exit(0);
  };
  process.once("SIGTERM", () => void shutdown("SIGTERM"));
  process.once("SIGINT", () => void shutdown("SIGINT"));
  return {
    app: app2,
    log,
    redis,
    onShutdown: (step) => void steps.push(step),
    listen: async (port) => {
      await app2.listen({ port, host: env2.HOST });
    }
  };
}

// packages/core/src/snowflake.ts
var EPOCH = 1767225600000n;
var WORKER_BITS = 10n;
var SEQUENCE_BITS = 12n;
var MAX_SEQUENCE = (1n << SEQUENCE_BITS) - 1n;
var Snowflake = class {
  last = -1n;
  sequence = 0n;
  worker;
  constructor(workerId) {
    if (!Number.isInteger(workerId) || workerId < 0 || workerId > 1023) throw new Error("Worker id must be 0\u20131023");
    this.worker = BigInt(workerId);
  }
  next() {
    let now = BigInt(Date.now());
    if (now < this.last) now = this.last;
    if (now === this.last) {
      this.sequence = this.sequence + 1n & MAX_SEQUENCE;
      if (this.sequence === 0n) {
        while (now <= this.last) now = BigInt(Date.now());
      }
    } else {
      this.sequence = 0n;
    }
    this.last = now;
    return (now - EPOCH << WORKER_BITS + SEQUENCE_BITS | this.worker << SEQUENCE_BITS | this.sequence).toString();
  }
  /** The smallest id that could have been made at `date`, for range scans over time-ordered primary keys. */
  static floor(date) {
    const ms = BigInt(Math.max(date.getTime(), Number(EPOCH)));
    return (ms - EPOCH << WORKER_BITS + SEQUENCE_BITS).toString();
  }
  /** Creation time encoded in an id. */
  static timeOf(id2) {
    return new Date(Number((BigInt(id2) >> WORKER_BITS + SEQUENCE_BITS) + EPOCH));
  }
};

// packages/db/src/index.ts
import mysql2 from "mysql2/promise";

// packages/db/src/outbox.ts
async function writeOutbox(tx, event) {
  await tx.run("INSERT INTO outbox (id, event_type, event_key, payload) VALUES (?, ?, ?, ?)", [
    event.id,
    event.type,
    event.key,
    JSON.stringify(event.payload)
  ]);
}

// packages/db/src/migrate.ts
import mysql from "mysql2/promise";

// packages/db/src/index.ts
var wrap = (target, rewrite) => ({
  async query(sql, params = []) {
    const [rows] = await target.execute(rewrite(sql), params);
    return rows;
  },
  async one(sql, params = []) {
    const [rows] = await target.execute(rewrite(sql), params);
    return rows[0];
  },
  async run(sql, params = []) {
    const [result] = await target.execute(rewrite(sql), params);
    return result;
  }
});
var poolRegistryKey = /* @__PURE__ */ Symbol.for("talkie.database.pools");
var processGlobals = globalThis;
var pools = processGlobals[poolRegistryKey] ??= /* @__PURE__ */ new Map();
function createPool(env2, name) {
  const pool = mysql2.createPool({
    host: env2.DB_HOST,
    port: env2.DB_PORT,
    user: env2.DB_USER,
    password: env2.DB_PASSWORD,
    database: name,
    connectionLimit: env2.DB_POOL_SIZE,
    waitForConnections: true,
    queueLimit: 0,
    enableKeepAlive: true,
    keepAliveInitialDelay: 1e4,
    charset: "utf8mb4",
    timezone: "Z",
    dateStrings: false,
    supportBigNumbers: true,
    bigNumberStrings: true,
    namedPlaceholders: false,
    ...env2.DB_SSL ? { ssl: { rejectUnauthorized: true } } : {}
  });
  pool.pool.on(
    "connection",
    (connection) => connection.query("SET time_zone = '+00:00'")
  );
  return pool;
}
function connectDatabase(env2, database) {
  const rewrite = tableRewriter(sharedTableNames(env2, database));
  const name = databaseName(env2, database);
  const key = env2.DB_POOL_SHARED && env2.DB_SHARED_NAME && name === env2.DB_SHARED_NAME ? JSON.stringify([env2.DB_HOST, env2.DB_PORT, env2.DB_USER, env2.DB_PASSWORD, name, env2.DB_SSL, env2.DB_POOL_SIZE]) : void 0;
  const shared = key === void 0 ? void 0 : pools.get(key);
  const entry = shared ?? { pool: createPool(env2, name), references: 0 };
  if (key !== void 0 && !shared) pools.set(key, entry);
  entry.references++;
  const { pool } = entry;
  let closed = false;
  const executor = wrap(pool, rewrite);
  return {
    ...executor,
    pool,
    name: database,
    async tx(work) {
      for (let attempt = 0; ; attempt++) {
        const connection = await pool.getConnection();
        try {
          await connection.beginTransaction();
          const result = await work(wrap(connection, rewrite));
          await connection.commit();
          return result;
        } catch (error) {
          await connection.rollback().catch(() => {
          });
          const code = error.code;
          if (attempt === 0 && (code === "ER_LOCK_DEADLOCK" || code === "ER_LOCK_WAIT_TIMEOUT")) continue;
          throw error;
        } finally {
          connection.release();
        }
      }
    },
    async ping() {
      await pool.query("SELECT 1");
    },
    async close() {
      if (closed) return;
      closed = true;
      if (--entry.references > 0) return;
      if (key !== void 0) pools.delete(key);
      await pool.end();
    }
  };
}
var isDuplicate = (error) => error.code === "ER_DUP_ENTRY";

// packages/bus/src/index.ts
import { Redis as Redis2 } from "ioredis";

// packages/bus/src/relay.ts
function startOutboxRelay(db2, bus2, log, intervalMs = Number(process.env.OUTBOX_POLL_MS) || 200) {
  let stopped = false;
  let timer;
  let lastCleanup = 0;
  let running = false;
  let again = false;
  let lockClause = "FOR UPDATE SKIP LOCKED";
  const tick = async () => {
    if (stopped) return;
    if (running) {
      again = true;
      return;
    }
    running = true;
    if (timer) clearTimeout(timer);
    let sent = 0;
    try {
      sent = await db2.tx(async (tx) => {
        const rows = await tx.query(
          `SELECT id, event_type, event_key, payload, created_at FROM outbox
           WHERE published_at IS NULL ORDER BY id LIMIT 100 ${lockClause}`
        );
        for (const row of rows) {
          await bus2.publish({
            id: row.id,
            type: row.event_type,
            key: row.event_key,
            payload: typeof row.payload === "string" ? JSON.parse(row.payload) : row.payload,
            occurredAt: row.created_at.toISOString()
          });
        }
        if (rows.length)
          await tx.run(
            `UPDATE outbox SET published_at = CURRENT_TIMESTAMP(3) WHERE id IN (${rows.map(() => "?").join(",")})`,
            rows.map((row) => row.id)
          );
        return rows.length;
      });
      if (Date.now() - lastCleanup > 36e5) {
        lastCleanup = Date.now();
        await db2.run("DELETE FROM outbox WHERE published_at < CURRENT_TIMESTAMP(3) - INTERVAL 1 DAY LIMIT 10000");
      }
    } catch (error) {
      if (error.code === "ER_PARSE_ERROR" && lockClause.includes("SKIP")) {
        lockClause = "FOR UPDATE";
        log.warn("database has no SKIP LOCKED; run a single relay replica");
      } else log.error({ err: error }, "outbox relay failed; will retry");
    }
    running = false;
    const soon = sent === 100 || again;
    again = false;
    if (!stopped) timer = setTimeout(tick, soon ? 0 : intervalMs);
  };
  void tick();
  return {
    stop: () => {
      stopped = true;
      if (timer) clearTimeout(timer);
    },
    kick: () => void tick()
  };
}

// packages/bus/src/index.ts
var STREAM_PREFIX = "talkie:events:";
var MAX_STREAM_LENGTH = 1e5;
function redisBus(url, log, consumer) {
  const publisher = new Redis2(url, { maxRetriesPerRequest: 3 });
  const readers = [];
  let closed = false;
  return {
    async publish(event) {
      await publisher.xadd(STREAM_PREFIX + event.type, "MAXLEN", "~", MAX_STREAM_LENGTH, "*", "event", JSON.stringify(event));
    },
    subscribe(group, types, handler) {
      const reader = new Redis2(url, { maxRetriesPerRequest: null });
      readers.push(reader);
      const streams = types.map((type) => STREAM_PREFIX + type);
      const loop = async () => {
        for (const stream of streams) {
          try {
            await reader.xgroup("CREATE", stream, group, "0", "MKSTREAM");
          } catch (error) {
            if (!String(error.message).includes("BUSYGROUP")) throw error;
          }
        }
        let cursor = "0";
        while (!closed) {
          try {
            const result = await reader.xreadgroup(
              "GROUP",
              group,
              consumer,
              "COUNT",
              50,
              "BLOCK",
              5e3,
              "STREAMS",
              ...streams,
              ...streams.map(() => cursor)
            );
            if (!result) {
              cursor = ">";
              continue;
            }
            let any = false;
            for (const [stream, entries] of result) {
              for (const [entryId, fields] of entries) {
                any = true;
                const raw = fields[1];
                try {
                  if (raw) await handler(JSON.parse(raw));
                  await reader.xack(stream, group, entryId);
                } catch (error) {
                  log.error({ err: error, stream, entryId }, "event handler failed; will retry");
                }
              }
            }
            if (!any) cursor = ">";
          } catch (error) {
            if (closed) return;
            log.warn({ err: error }, "bus read failed; retrying");
            await new Promise((resolve3) => setTimeout(resolve3, 1e3));
          }
        }
      };
      void loop();
    },
    async close() {
      closed = true;
      await Promise.allSettled([publisher.quit(), ...readers.map((reader) => reader.disconnect())]);
    }
  };
}
function mysqlBus(db2, log) {
  const timers = [];
  let closed = false;
  return {
    async publish(event) {
      await db2.run(
        "INSERT IGNORE INTO events (id, event_type, event_key, payload, occurred_at) VALUES (?, ?, ?, ?, ?)",
        [event.id, event.type, event.key, JSON.stringify(event.payload), new Date(event.occurredAt)]
      );
    },
    subscribe(group, types, handler) {
      const placeholders = types.map(() => "?").join(",");
      const tick = async () => {
        if (closed) return;
        try {
          await db2.run("INSERT IGNORE INTO consumer_offsets (consumer_group, last_event_id) VALUES (?, 0)", [group]);
          const offset = await db2.one(
            "SELECT last_event_id FROM consumer_offsets WHERE consumer_group = ?",
            [group]
          );
          const rows = await db2.query(
            `SELECT id, event_type, event_key, payload, occurred_at FROM events
             WHERE id > ? AND event_type IN (${placeholders}) ORDER BY id LIMIT 100`,
            [offset?.last_event_id ?? "0", ...types]
          );
          for (const row of rows) {
            await handler({
              id: row.id,
              type: row.event_type,
              key: row.event_key,
              payload: typeof row.payload === "string" ? JSON.parse(row.payload) : row.payload,
              occurredAt: row.occurred_at.toISOString()
            });
            await db2.run("UPDATE consumer_offsets SET last_event_id = ? WHERE consumer_group = ?", [row.id, group]);
          }
        } catch (error) {
          log.error({ err: error, group }, "event handler failed; will retry");
        }
        if (!closed) timers.push(setTimeout(tick, 250));
      };
      void tick();
    },
    async close() {
      closed = true;
      for (const timer of timers) clearTimeout(timer);
      await db2.close();
    }
  };
}
function memoryBus() {
  const handlers = [];
  return {
    async publish(event) {
      for (const entry of handlers) if (entry.types.includes(event.type)) await entry.handler(event);
    },
    subscribe(_group, types, handler) {
      handlers.push({ types, handler });
    },
    async close() {
    }
  };
}
function processBus(log) {
  const registry = globalThis;
  const key = /* @__PURE__ */ Symbol.for("talkie.bus.subscribers");
  const subscribers = registry[key] ??= [];
  const mine = [];
  const deliver = async (entry, event, attempt = 0) => {
    try {
      await entry.handler(event);
    } catch (error) {
      if (attempt >= 6) return log.error({ err: error, group: entry.group, type: event.type }, "event handler gave up");
      log.warn({ err: error, group: entry.group, type: event.type }, "event handler failed; retrying");
      setTimeout(() => void deliver(entry, event, attempt + 1), 500 * 2 ** attempt).unref();
    }
  };
  return {
    async publish(event) {
      await Promise.all(subscribers.filter((entry) => entry.types.includes(event.type)).map((entry) => deliver(entry, event)));
    },
    subscribe(group, types, handler) {
      const entry = { group, types, handler };
      subscribers.push(entry);
      mine.push(entry);
    },
    async close() {
      for (const entry of mine) subscribers.splice(subscribers.indexOf(entry), 1);
    }
  };
}
function createBus(env2, log, consumerName) {
  if (env2.BUS_DRIVER === "process") return processBus(log);
  if (env2.BUS_DRIVER === "redis") {
    if (!env2.REDIS_URL) throw new Error("BUS_DRIVER=redis needs REDIS_URL");
    return redisBus(env2.REDIS_URL, log, `${consumerName}-${process.pid}`);
  }
  if (env2.BUS_DRIVER === "memory") return memoryBus();
  return mysqlBus(connectDatabase(env2.DB_POOL_SHARED ? env2 : { ...env2, DB_POOL_SIZE: 2 }, "talkie_bus"), log);
}

// packages/auth-kit/src/index.ts
import { readFileSync as readFileSync2 } from "node:fs";
import { timingSafeEqual as timingSafeEqual2 } from "node:crypto";
import { importSPKI, jwtVerify } from "jose";
var ACCESS_TOKEN_ALG = "EdDSA";
function readPublicKey(env2) {
  if (env2.JWT_PUBLIC_KEY) return env2.JWT_PUBLIC_KEY.replace(/\\n/g, "\n");
  if (env2.JWT_PUBLIC_KEY_FILE) return readFileSync2(configPath(env2.JWT_PUBLIC_KEY_FILE), "utf8");
  throw new Error("JWT_PUBLIC_KEY or JWT_PUBLIC_KEY_FILE is required");
}
var SESSION_CHECK_TTL_MS = 15e3;
var SESSION_CHECK_MAX = 2e4;
var remoteSessionCheck = (env2, ask = async (auth) => (await internalFetch(env2, `${env2.AUTH_URL}/internal/sessions/check`, {
  method: "POST",
  body: { userId: auth.userId, deviceId: auth.deviceId, sessionId: auth.sessionId }
})).active === true, now = Date.now) => {
  const active = /* @__PURE__ */ new Map();
  return async (auth) => {
    const key = `${auth.sessionId}:${auth.deviceId}:${auth.userId}`;
    const until = active.get(key);
    if (until !== void 0 && until > now()) return true;
    let ok;
    try {
      ok = await ask(auth);
    } catch {
      throw new AppError("unavailable", "Could not check your session. Try again.");
    }
    if (ok) {
      active.delete(key);
      if (active.size >= SESSION_CHECK_MAX) active.delete(active.keys().next().value);
      active.set(key, now() + SESSION_CHECK_TTL_MS);
    } else active.delete(key);
    return ok;
  };
};
async function createVerifier(env2, publicKeyPem = readPublicKey(env2), check = remoteSessionCheck(env2)) {
  const key = await importSPKI(publicKeyPem, ACCESS_TOKEN_ALG);
  return {
    async verify(token) {
      let auth;
      try {
        const { payload } = await jwtVerify(token, key, {
          algorithms: [ACCESS_TOKEN_ALG],
          issuer: env2.JWT_ISSUER,
          audience: env2.JWT_AUDIENCE,
          clockTolerance: 5
        });
        if (!payload.sub || !payload.did || !payload.sid) throw new Error("incomplete token");
        auth = { userId: payload.sub, deviceId: payload.did, sessionId: payload.sid, role: payload.role ?? "user" };
      } catch {
        throw new AppError("unauthorized", "Your session has expired. Please sign in again.");
      }
      if (!await check(auth)) throw new AppError("session_revoked", "This device has been signed out.");
      return auth;
    }
  };
}
var bearer = (request) => {
  const header = request.headers.authorization;
  if (typeof header === "string" && header.startsWith("Bearer ")) return header.slice(7).trim() || null;
  return null;
};
function installAuth(app2, verifier, env2, publicRoutes = /* @__PURE__ */ new Set()) {
  app2.decorateRequest("auth", void 0);
  app2.addHook("onRequest", async (request) => {
    if (publicRoutes.has(request.url.split("?")[0])) return;
    const token = bearer(request);
    if (token) request.auth = await verifier.verify(token);
  });
  const internal = Buffer.from(env2.INTERNAL_TOKEN);
  return {
    requireAuth: async (request, _reply) => {
      if (!request.auth) throw new AppError("unauthorized", "Please sign in.");
    },
    requireRole: (...roles) => async (request, _reply) => {
      if (!request.auth) throw new AppError("unauthorized", "Please sign in.");
      if (!roles.includes(request.auth.role)) throw new AppError("forbidden", "You do not have access to this.");
    },
    /** Service-to-service routes. Nginx never forwards `/internal/*` from the internet. */
    requireInternal: async (request, _reply) => {
      const given = Buffer.from(String(request.headers["x-internal-token"] ?? ""));
      if (given.length !== internal.length || !timingSafeEqual2(given, internal))
        throw new AppError("forbidden", "Internal route.");
    }
  };
}
var caller = (request) => {
  if (!request.auth) throw new AppError("unauthorized", "Please sign in.");
  return request.auth;
};
async function internalFetch(env2, url, init = {}) {
  const response = await fetch(url, {
    method: init.method ?? "GET",
    headers: {
      "x-internal-token": env2.INTERNAL_TOKEN,
      ...init.body === void 0 ? {} : { "content-type": "application/json" }
    },
    body: init.body === void 0 ? void 0 : JSON.stringify(init.body),
    signal: AbortSignal.timeout(5e3)
  });
  if (!response.ok) throw new AppError("unavailable", `Internal call failed (${response.status})`);
  return await response.json();
}

// packages/contracts/src/index.ts
import { z as z2 } from "zod";
var USERNAME_MIN = 3;
var USERNAME_MAX = 32;
var DISPLAY_NAME_MAX = 64;
var ABOUT_MAX = 140;
var OTP_LENGTH = 6;
var id = z2.string().regex(/^[1-9]\d{0,19}$/, "Invalid id");
var email = z2.string().trim().toLowerCase().max(254).pipe(z2.email("Enter a valid email address"));
var username = z2.string().trim().toLowerCase().min(USERNAME_MIN, `At least ${USERNAME_MIN} characters`).max(USERNAME_MAX, `At most ${USERNAME_MAX} characters`).regex(/^[a-z0-9._]+$/, "Use only letters, numbers, dot and underscore").refine((value) => !value.startsWith(".") && !value.endsWith(".") && !value.includes(".."), "Dots cannot be at the start, end or next to each other").refine((value) => /[a-z]/.test(value), "Include at least one letter");
var displayName = z2.string().trim().min(1, "Enter your name").max(DISPLAY_NAME_MAX, `At most ${DISPLAY_NAME_MAX} characters`).refine((value) => !/[\u0000-\u001f\u007f]/.test(value), "Remove special control characters");
var about = z2.string().trim().max(ABOUT_MAX, `At most ${ABOUT_MAX} characters`);
var otpCode = z2.string().trim().regex(new RegExp(`^\\d{${OTP_LENGTH}}$`), `Enter the ${OTP_LENGTH}-digit code`);
var platform = z2.enum(["web", "android", "ios", "desktop"]);
var locale = z2.enum(["bn", "en"]);
var publicKey = z2.string().regex(/^[A-Za-z0-9_-]{43}$/, "Invalid public key");
var device = z2.object({
  name: z2.string().trim().min(1).max(80),
  platform,
  /** Device identity key for end-to-end encryption, generated on the device. */
  identityKey: publicKey.optional()
});
var otpRequestKey = z2.string().regex(/^[A-Za-z0-9_-]{22}$/);
var otpRequest = z2.object({ email, locale: locale.default("bn"), requestKey: otpRequestKey.optional() });
var otpVerify = z2.union([
  z2.object({ challengeId: id, code: otpCode, device }),
  z2.object({ requestKey: otpRequestKey, code: otpCode, device })
]);
var signupComplete = z2.object({ signupToken: z2.string().min(20).max(512), username, displayName, device });
var usernameCheck = z2.object({ username });
var privacyAudience = z2.enum(["everyone", "contacts", "nobody"]);
var privacyKey = z2.enum(["last_seen", "online", "profile_photo", "about", "status", "groups_add"]);
var profileUpdate = z2.object({ displayName: displayName.optional(), about: about.optional(), locale: locale.optional() }).refine((value) => Object.keys(value).length > 0, "Nothing to update");
var privacyUpdate = z2.object({
  settings: z2.array(z2.object({ key: privacyKey, audience: privacyAudience })).min(1).max(6).optional(),
  readReceipts: z2.boolean().optional()
});
var userReport = z2.object({
  reason: z2.enum(["spam", "harassment", "impersonation", "inappropriate", "other"]),
  note: z2.string().trim().max(500).default("")
});
var GROUP_NAME_MAX = 100;
var GROUP_DESCRIPTION_MAX = 2048;
var GROUP_MAX_MEMBERS = 1024;
var EDIT_WINDOW_MS = 15 * 6e4;
var DELETE_FOR_EVERYONE_WINDOW_MS = 48 * 36e5;
var pinDuration = z2.union([z2.literal(86400), z2.literal(604800), z2.literal(2592e3), z2.null()]);
var b64 = (maxChars) => z2.string().regex(/^[A-Za-z0-9_-]*$/, "Invalid encoding").max(maxChars);
var messageKind = z2.enum(["text", "image", "video", "audio", "voice", "document", "sticker", "location", "contact", "poll"]);
var clientMessageId = z2.string().regex(/^[0-9A-Za-z]{26}$/, "Invalid client message id");
var sealedKeys = z2.array(z2.object({ deviceId: id, sealedKey: b64(200) })).min(1).max(GROUP_MAX_MEMBERS * 5);
var sendMessage = z2.object({
  clientMessageId,
  kind: messageKind,
  ciphertext: b64(14e4),
  nonce: b64(40),
  keys: sealedKeys,
  replyToId: id.optional(),
  forwardedCount: z2.number().int().min(0).max(255).default(0),
  /** Uploaded (encrypted) files this message carries; their keys travel inside the ciphertext. */
  mediaIds: z2.array(id).max(10).default([]),
  /** Routing hints for group mention notifications. Message text and mention positions stay encrypted. */
  mentionIds: z2.array(z2.union([id, z2.literal("all")])).max(GROUP_MAX_MEMBERS + 1).default([])
});
var pollRevision = z2.iso.datetime().nullable().optional();
var editMessage = z2.object({ ciphertext: b64(14e4), nonce: b64(40), keys: sealedKeys, pollRevision });
var createGroup = z2.object({
  name: z2.string().trim().min(1).max(GROUP_NAME_MAX),
  description: z2.string().trim().max(GROUP_DESCRIPTION_MAX).default(""),
  memberIds: z2.array(id).max(GROUP_MAX_MEMBERS - 1).default([])
});
var updateGroup = z2.object({
  name: z2.string().trim().min(1).max(GROUP_NAME_MAX).optional(),
  description: z2.string().trim().max(GROUP_DESCRIPTION_MAX).optional(),
  sendPolicy: z2.enum(["all", "admins"]).optional(),
  editInfoPolicy: z2.enum(["all", "admins"]).optional(),
  addMemberPolicy: z2.enum(["all", "admins"]).optional(),
  approvalRequired: z2.boolean().optional(),
  avatarMediaId: id.nullable().optional()
}).refine((value) => Object.keys(value).length > 0, "Nothing to update");
var conversationSettings = z2.object({
  mutedUntil: z2.iso.datetime().nullable().optional(),
  archived: z2.boolean().optional(),
  pinned: z2.boolean().optional(),
  markedUnread: z2.boolean().optional()
}).refine((value) => Object.keys(value).length > 0, "Nothing to update");
var MEDIA_PART_SIZE = 8 * 1024 * 1024;
var MEDIA_CHUNK_SIZE = 64 * 1024;
var MEDIA_LIMITS = {
  message: 2 * 1024 * 1024 * 1024 + 64 * 1024 * 1024,
  status: 64 * 1024 * 1024,
  avatar: 10 * 1024 * 1024,
  group_avatar: 10 * 1024 * 1024
};
var createUpload = z2.object({
  purpose: z2.enum(["message", "status", "avatar", "group_avatar"]),
  byteSize: z2.number().int().positive(),
  /** Encrypted media is always application/octet-stream on the server; avatars are images. */
  contentType: z2.string().regex(/^[\w.+-]+\/[\w.+-]+$/).max(127)
});
var pollVote = z2.object({ options: z2.array(z2.number().int().min(0).max(11)).max(12), pollRevision });
var STATUS_TTL_MS = 24 * 36e5;
var createStatus = z2.object({
  kind: z2.enum(["text", "image", "video"]),
  ciphertext: b64(2e4),
  nonce: b64(40),
  keys: sealedKeys,
  audience: z2.array(id).max(5e3),
  mediaId: id.optional()
});
var startCall = z2.object({
  conversationId: id,
  media: z2.enum(["audio", "video"]),
  /** The call's media key sealed for every invited device (end-to-end encrypted calls). */
  keys: sealedKeys
});
var meetingAccess = z2.enum(["open", "trusted", "restricted"]);
var createMeeting = z2.object({
  draftToken: z2.string().max(128).optional(),
  title: z2.string().trim().max(160).default(""),
  description: z2.string().trim().max(2048).default(""),
  scheduledStartAt: z2.iso.datetime().nullable().default(null),
  scheduledEndAt: z2.iso.datetime().nullable().default(null),
  access: meetingAccess.default("trusted"),
  inviteeIds: z2.array(id).max(500).default([]),
  /** Started with "Start an instant meeting": removed from the list when it ends. */
  instant: z2.boolean().default(false)
});
var meetingControls = z2.object({
  hostManagement: z2.boolean(),
  allowScreenShare: z2.boolean(),
  allowChat: z2.boolean(),
  allowReactions: z2.boolean(),
  allowUnmute: z2.boolean(),
  allowVideo: z2.boolean(),
  locked: z2.boolean()
}).partial();
var updateMeeting = z2.object({
  title: z2.string().trim().max(160).optional(),
  description: z2.string().trim().max(2048).optional(),
  access: meetingAccess.optional(),
  controls: meetingControls.optional(),
  scheduledStartAt: z2.iso.datetime().nullable().optional(),
  scheduledEndAt: z2.iso.datetime().nullable().optional()
}).refine((value) => Object.keys(value).length > 0, "Nothing to update");
var meetingChat = z2.object({ body: z2.string().trim().min(1).max(2e3) });
var createMeetingPoll = z2.object({
  question: z2.string().trim().min(1).max(300),
  options: z2.array(z2.string().trim().min(1).max(120)).min(2).max(10),
  multipleChoice: z2.boolean().default(false),
  anonymous: z2.boolean().default(false)
});
var askQuestion = z2.object({ body: z2.string().trim().min(1).max(500), anonymous: z2.boolean().default(false) });
var breakoutPlan = z2.object({
  rooms: z2.array(z2.object({ name: z2.string().trim().min(1).max(60), participantIds: z2.array(id).max(500) })).min(1).max(50),
  minutes: z2.number().int().min(1).max(240).nullable().default(null)
});
var clientError = z2.object({
  platform: z2.enum(["web", "android", "ios"]),
  version: z2.string().trim().max(40).default(""),
  message: z2.string().trim().min(1).max(500),
  stack: z2.string().max(4e3).default(""),
  path: z2.string().max(200).default("")
});

// services/media/src/storage.ts
import { createReadStream } from "node:fs";
import { copyFile, mkdir, open, rename, rm, stat, writeFile } from "node:fs/promises";
import { dirname, join, resolve as resolve2 } from "node:path";
import {
  AbortMultipartUploadCommand,
  CompleteMultipartUploadCommand,
  CopyObjectCommand,
  CreateMultipartUploadCommand,
  DeleteObjectCommand,
  GetObjectCommand,
  PutObjectCommand,
  S3Client,
  UploadPartCommand
} from "@aws-sdk/client-s3";
function diskStorage(root) {
  const base = resolve2(root);
  const path = (key) => {
    const full = resolve2(base, key);
    if (!full.startsWith(base)) throw new Error("Invalid storage key");
    return full;
  };
  return {
    async putPart(key, index, data) {
      const file = `${path(key)}.part`;
      await mkdir(dirname(file), { recursive: true });
      const handle = await open(file, index === 0 ? "w" : "a");
      try {
        await handle.write(data);
      } finally {
        await handle.close();
      }
      return { uploadId: null, etag: null };
    },
    async complete(key) {
      await rename(`${path(key)}.part`, path(key));
    },
    async abort(key) {
      await rm(`${path(key)}.part`, { force: true });
    },
    async put(key, data) {
      await mkdir(dirname(path(key)), { recursive: true });
      await writeFile(path(key), data);
    },
    async read(key, range) {
      await stat(path(key));
      return createReadStream(path(key), range);
    },
    async remove(key) {
      await rm(path(key), { force: true });
    },
    async copy(from, to) {
      await mkdir(dirname(path(to)), { recursive: true });
      await copyFile(path(from), path(to));
    }
  };
}
function s3Storage(options) {
  const client = new S3Client({
    region: options.region,
    endpoint: options.endpoint,
    forcePathStyle: !!options.endpoint,
    credentials: { accessKeyId: options.accessKeyId, secretAccessKey: options.secretAccessKey }
  });
  const Bucket = options.bucket;
  return {
    async putPart(key, index, data, uploadId) {
      let id2 = uploadId;
      if (!id2) id2 = (await client.send(new CreateMultipartUploadCommand({ Bucket, Key: key, ContentType: "application/octet-stream" }))).UploadId ?? null;
      const result = await client.send(new UploadPartCommand({ Bucket, Key: key, UploadId: id2, PartNumber: index + 1, Body: data }));
      return { uploadId: id2, etag: result.ETag ?? null };
    },
    async complete(key, uploadId, etags) {
      await client.send(
        new CompleteMultipartUploadCommand({ Bucket, Key: key, UploadId: uploadId, MultipartUpload: { Parts: etags.map((ETag, i) => ({ ETag, PartNumber: i + 1 })) } })
      );
    },
    async abort(key, uploadId) {
      if (uploadId) await client.send(new AbortMultipartUploadCommand({ Bucket, Key: key, UploadId: uploadId })).catch(() => {
      });
    },
    async put(key, data, contentType) {
      await client.send(new PutObjectCommand({ Bucket, Key: key, Body: data, ContentType: contentType }));
    },
    async read(key, range) {
      const result = await client.send(new GetObjectCommand({ Bucket, Key: key, Range: range ? `bytes=${range.start}-${range.end}` : void 0 }));
      return result.Body;
    },
    async remove(key) {
      await client.send(new DeleteObjectCommand({ Bucket, Key: key }));
    },
    async copy(from, to) {
      await client.send(new CopyObjectCommand({ Bucket, Key: to, CopySource: `${Bucket}/${encodeURI(from)}` }));
    }
  };
}
var joinKey = (...parts) => join(...parts).replace(/\\/g, "/");

// services/media/src/main.ts
var env = loadConfig({
  PORT: z3.coerce.number().int().positive().default(4105),
  DB_NAME: z3.string().default("talkie_media"),
  STORAGE_DRIVER: z3.enum(["disk", "s3"]).default("disk"),
  STORAGE_DIR: z3.string().default("data/media"),
  S3_ENDPOINT: z3.string().optional(),
  S3_REGION: z3.string().default("auto"),
  S3_BUCKET: z3.string().optional(),
  S3_ACCESS_KEY_ID: z3.string().optional(),
  S3_SECRET_ACCESS_KEY: z3.string().optional(),
  /** Per-person storage for message and status media. */
  USER_QUOTA_BYTES: z3.coerce.number().int().positive().default(20 * 1024 ** 3)
});
var storage = env.STORAGE_DRIVER === "s3" ? s3Storage({ endpoint: env.S3_ENDPOINT, region: env.S3_REGION, bucket: env.S3_BUCKET ?? fail("internal", "S3_BUCKET is required"), accessKeyId: env.S3_ACCESS_KEY_ID ?? "", secretAccessKey: env.S3_SECRET_ACCESS_KEY ?? "" }) : diskStorage(configPath(env.STORAGE_DIR));
var db = connectDatabase(env, env.DB_NAME);
var service = await createService({ name: "media", env, ready: () => db.ping(), rateLimitPerMinute: 2e3, bodyLimit: MEDIA_PART_SIZE + 1024 });
var ids = new Snowflake(env.WORKER_ID);
var guards = installAuth(service.app, await createVerifier(env), env);
var bus = createBus(env, service.log, "media");
var relay = startOutboxRelay(db, bus, service.log);
var app = service.app;
app.addContentTypeParser("application/octet-stream", { parseAs: "buffer", bodyLimit: MEDIA_PART_SIZE + 1024 }, (_request, body, done) => done(null, body));
var progress = async (id2) => {
  const row = await db.one("SELECT COUNT(*) AS parts, SUM(byte_size) AS bytes FROM upload_parts WHERE media_id = ?", [id2]);
  return { parts: Number(row?.parts ?? 0), bytes: Number(row?.bytes ?? 0) };
};
var load = async (id2) => {
  const row = await db.one("SELECT * FROM media_objects WHERE id = ?", [id2]);
  if (!row || row.status === "deleted") fail("not_found", "File not found.");
  return row;
};
var isImage = (type) => /^image\/(jpeg|png|webp|gif|avif|heic|heif)$/.test(type);
app.post("/media/uploads", { preHandler: guards.requireAuth, config: { rateLimit: { max: 120, timeWindow: "1 minute" } } }, async (request, reply) => {
  const me = caller(request);
  const input = createUpload.parse(request.body);
  if (input.byteSize > MEDIA_LIMITS[input.purpose]) fail("bad_request", "This file is too large.");
  if ((input.purpose === "avatar" || input.purpose === "group_avatar") && !isImage(input.contentType)) fail("bad_request", "Choose a photo.");
  if (input.purpose === "message" || input.purpose === "status") {
    const usage = await db.one(
      // Unfinished uploads count too, so many parallel uploads cannot get past the quota.
      "SELECT SUM(byte_size) AS bytes_used FROM media_objects WHERE owner_id = ? AND status IN ('ready','pending') AND purpose IN ('message','status')",
      [me.userId]
    );
    if (Number(usage?.bytes_used ?? 0) + input.byteSize > env.USER_QUOTA_BYTES) fail("forbidden", "Your Talkie storage is full. Delete large chats to free space.");
  }
  const id2 = ids.next();
  const key = joinKey(input.purpose, me.userId.slice(-4), `${id2}-${randomBytes2(9).toString("base64url")}`);
  await db.run("INSERT INTO media_objects (id, owner_id, purpose, storage_key, content_type, byte_size, encrypted) VALUES (?, ?, ?, ?, ?, ?, ?)", [
    id2,
    me.userId,
    input.purpose,
    key,
    input.contentType,
    input.byteSize,
    input.purpose === "avatar" || input.purpose === "group_avatar" ? 0 : 1
  ]);
  reply.status(201);
  const body = { mediaId: id2, partSize: MEDIA_PART_SIZE, partsReceived: 0 };
  return body;
});
app.put("/media/uploads/:id/parts/:index", { preHandler: guards.requireAuth, config: { rateLimit: { max: 1200, timeWindow: "1 minute" } } }, async (request) => {
  const me = caller(request);
  const { id: id2, index } = z3.object({ id, index: z3.coerce.number().int().min(0).max(1e5) }).parse(request.params);
  const data = request.body;
  if (!Buffer.isBuffer(data) || !data.length) fail("bad_request", "Send the file part as application/octet-stream.");
  const row = await load(id2);
  if (row.owner_id !== me.userId) fail("not_found", "File not found.");
  if (row.status !== "pending") fail("conflict", "This upload is already finished.");
  const received = await progress(id2);
  if (index < received.parts) return { partsReceived: received.parts };
  if (index !== received.parts) fail("conflict", `Expected part ${received.parts}.`, { partsReceived: received.parts });
  const total = Number(row.byte_size);
  const expected = Math.min(MEDIA_PART_SIZE, total - received.bytes);
  if (data.length !== expected) fail("bad_request", `Part ${index} must be ${expected} bytes.`);
  const result = await storage.putPart(row.storage_key, index, data, row.s3_upload_id);
  try {
    await db.tx(async (tx) => {
      await tx.run("INSERT INTO upload_parts (media_id, part_number, byte_size, etag) VALUES (?, ?, ?, ?)", [id2, index + 1, data.length, result.etag ?? null]);
      if (result.uploadId) await tx.run("UPDATE media_objects SET s3_upload_id = COALESCE(s3_upload_id, ?) WHERE id = ?", [result.uploadId, id2]);
    });
  } catch (error) {
    if (!isDuplicate(error)) throw error;
  }
  return { partsReceived: index + 1 };
});
app.get("/media/uploads/:id", { preHandler: guards.requireAuth }, async (request) => {
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.owner_id !== caller(request).userId) fail("not_found", "File not found.");
  return { mediaId: id2, partSize: MEDIA_PART_SIZE, partsReceived: row.status === "pending" ? (await progress(id2)).parts : 0, status: row.status };
});
app.post("/media/uploads/:id/complete", { preHandler: guards.requireAuth }, async (request) => {
  const me = caller(request);
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.owner_id !== me.userId) fail("not_found", "File not found.");
  if (row.status === "ready") return { mediaId: id2, status: "ready" };
  const received = await progress(id2);
  if (received.bytes !== Number(row.byte_size)) fail("conflict", "The upload is not finished.", { partsReceived: received.parts });
  const parts = await db.query("SELECT etag FROM upload_parts WHERE media_id = ? AND etag IS NOT NULL ORDER BY part_number", [id2]);
  await storage.complete(row.storage_key, row.s3_upload_id, parts.map((p) => p.etag));
  let finalSize = Number(row.byte_size);
  let width = null;
  let height = null;
  if (row.purpose === "avatar" || row.purpose === "group_avatar") {
    const chunks = [];
    for await (const chunk of await storage.read(row.storage_key)) chunks.push(chunk);
    try {
      const output = await sharp(Buffer.concat(chunks), { failOn: "error", limitInputPixels: 5e7 }).rotate().resize(640, 640, { fit: "cover", position: "attention" }).jpeg({ quality: 84, mozjpeg: true }).toBuffer({ resolveWithObject: true });
      await storage.put(row.storage_key, output.data, "image/jpeg");
      finalSize = output.data.length;
      width = output.info.width;
      height = output.info.height;
    } catch {
      await storage.remove(row.storage_key);
      await db.run("UPDATE media_objects SET status = 'deleted', deleted_at = CURRENT_TIMESTAMP(3) WHERE id = ?", [id2]);
      fail("bad_request", "This photo could not be read. Try another one.");
    }
  }
  await db.tx(async (tx) => {
    await tx.run(
      "UPDATE media_objects SET status = 'ready', completed_at = CURRENT_TIMESTAMP(3), byte_size = ?, width = ?, height = ?, content_type = IF(purpose IN ('avatar','group_avatar'), 'image/jpeg', content_type) WHERE id = ?",
      [finalSize, width, height, id2]
    );
    await tx.run("DELETE FROM upload_parts WHERE media_id = ?", [id2]);
    await writeOutbox(tx, { id: ids.next(), type: "media.ready", key: me.userId, payload: { mediaId: id2, ownerId: me.userId, purpose: row.purpose, byteSize: finalSize } });
  });
  relay.kick();
  return { mediaId: id2, status: "ready" };
});
app.get("/media/files/:id", { preHandler: guards.requireAuth, config: { rateLimit: { max: 600, timeWindow: "1 minute" } } }, async (request, reply) => {
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.status !== "ready" || !["message", "status"].includes(row.purpose)) fail("not_found", "File not found.");
  const size = Number(row.byte_size);
  const range = /^bytes=(\d+)-(\d*)$/.exec(String(request.headers.range ?? ""));
  reply.header("accept-ranges", "bytes").header("cache-control", "private, max-age=31536000, immutable").type("application/octet-stream");
  if (range) {
    const start = Number(range[1]);
    const end = Math.min(range[2] ? Number(range[2]) : size - 1, size - 1);
    if (start > end) return reply.status(416).header("content-range", `bytes */${size}`).send();
    reply.status(206).header("content-range", `bytes ${start}-${end}/${size}`).header("content-length", end - start + 1);
    return reply.send(await storage.read(row.storage_key, { start, end }));
  }
  reply.header("content-length", size);
  return reply.send(await storage.read(row.storage_key));
});
app.post("/media/files/:id/forward", { preHandler: guards.requireAuth, config: { rateLimit: { max: 60, timeWindow: "1 minute" } } }, async (request, reply) => {
  const me = caller(request);
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.status !== "ready" || !["message", "status"].includes(row.purpose)) fail("not_found", "File not found.");
  const size = Number(row.byte_size);
  const usage = await db.one(
    "SELECT SUM(byte_size) AS bytes_used FROM media_objects WHERE owner_id = ? AND status IN ('ready','pending') AND purpose IN ('message','status')",
    [me.userId]
  );
  if (Number(usage?.bytes_used ?? 0) + size > env.USER_QUOTA_BYTES) fail("forbidden", "Your Talkie storage is full. Delete large chats to free space.");
  const copyId = ids.next();
  const key = joinKey("message", me.userId.slice(-4), `${copyId}-${randomBytes2(9).toString("base64url")}`);
  await storage.copy(row.storage_key, key);
  await db.tx(async (tx) => {
    await tx.run(
      "INSERT INTO media_objects (id, owner_id, purpose, storage_key, content_type, byte_size, encrypted, status, completed_at) VALUES (?, ?, 'message', ?, ?, ?, 1, 'ready', CURRENT_TIMESTAMP(3))",
      [copyId, me.userId, key, row.content_type, size]
    );
    await writeOutbox(tx, { id: ids.next(), type: "media.ready", key: me.userId, payload: { mediaId: copyId, ownerId: me.userId, purpose: "message", byteSize: size } });
  });
  relay.kick();
  reply.status(201);
  return { mediaId: copyId };
});
app.get("/media/avatars/:id", { config: { rateLimit: { max: 3e3, timeWindow: "1 minute" } } }, async (request, reply) => {
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.status !== "ready" || !["avatar", "group_avatar"].includes(row.purpose)) fail("not_found", "File not found.");
  reply.header("cache-control", "public, max-age=31536000, immutable").header("content-length", Number(row.byte_size)).type("image/jpeg");
  return reply.send(await storage.read(row.storage_key));
});
app.delete("/media/files/:id", { preHandler: guards.requireAuth }, async (request) => {
  const me = caller(request);
  const { id: id2 } = z3.object({ id }).parse(request.params);
  const row = await load(id2);
  if (row.owner_id !== me.userId) fail("not_found", "File not found.");
  await removeMedia(row);
  return { ok: true };
});
async function removeMedia(row) {
  if (row.status === "pending") await storage.abort(row.storage_key, row.s3_upload_id);
  else await storage.remove(row.storage_key).catch(() => {
  });
  await db.run("UPDATE media_objects SET status = 'deleted', deleted_at = CURRENT_TIMESTAMP(3) WHERE id = ? AND status <> 'deleted'", [row.id]);
}
app.post("/internal/media/verify", { preHandler: guards.requireInternal }, async (request) => {
  const { ownerId, mediaIds, purposes } = z3.object({ ownerId: id, mediaIds: z3.array(id).min(1).max(50), purposes: z3.array(z3.enum(["message", "status", "avatar", "group_avatar"])).min(1) }).parse(request.body);
  const rows = await db.query(
    `SELECT id FROM media_objects WHERE owner_id = ? AND status = 'ready' AND purpose IN (${purposes.map(() => "?").join(",")}) AND id IN (${mediaIds.map(() => "?").join(",")})`,
    [ownerId, ...purposes, ...mediaIds]
  );
  return { valid: rows.map((row) => row.id) };
});
app.post("/internal/media/release", { preHandler: guards.requireInternal }, async (request) => {
  const { mediaIds } = z3.object({ mediaIds: z3.array(id).min(1).max(500) }).parse(request.body);
  for (const id2 of mediaIds) {
    const row = await db.one("SELECT * FROM media_objects WHERE id = ?", [id2]);
    if (row && row.status !== "deleted") await removeMedia(row);
  }
  return { ok: true };
});
app.get("/internal/admin/stats", { preHandler: guards.requireInternal }, async () => {
  const rows = await db.query(
    "SELECT purpose, COUNT(*) AS files, SUM(byte_size) AS bytes FROM media_objects WHERE status = 'ready' GROUP BY purpose"
  );
  const byPurpose = Object.fromEntries(rows.map((row) => [row.purpose, { files: Number(row.files), bytes: Number(row.bytes ?? 0) }]));
  return {
    files: rows.reduce((sum, row) => sum + Number(row.files), 0),
    bytes: rows.reduce((sum, row) => sum + Number(row.bytes ?? 0), 0),
    byPurpose,
    driver: env.STORAGE_DRIVER
  };
});
app.get("/internal/admin/users/:userId", { preHandler: guards.requireInternal }, async (request) => {
  const { userId } = z3.object({ userId: id }).parse(request.params);
  const row = await db.one(
    "SELECT COUNT(*) AS files, SUM(byte_size) AS bytes FROM media_objects WHERE owner_id = ? AND status = 'ready'",
    [userId]
  );
  return { files: Number(row?.files ?? 0), bytes: Number(row?.bytes ?? 0) };
});
var sweep = setInterval(async () => {
  try {
    const stale = await db.query("SELECT * FROM media_objects WHERE status = 'pending' AND created_at < CURRENT_TIMESTAMP(3) - INTERVAL 1 DAY LIMIT 200");
    for (const row of stale) await removeMedia(row);
  } catch (error) {
    service.log.error({ err: error }, "media sweep failed");
  }
}, 15 * 6e4);
sweep.unref();
service.onShutdown(async () => {
  clearInterval(sweep);
  relay.stop();
  await bus.close();
  await db.close();
});
await service.listen(env.PORT);
//# sourceMappingURL=main.js.map
