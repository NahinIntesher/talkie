// scripts/cpanel-reset.ts
import { readdir, rm } from "node:fs/promises";
import { join } from "node:path";
import mysql from "mysql2/promise";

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
var databaseName = (env, name) => env.DB_SHARED_NAME && name.startsWith("talkie_") ? env.DB_SHARED_NAME : env.DB_NAME_PREFIX && name.startsWith("talkie_") ? env.DB_NAME_PREFIX + name.slice("talkie_".length) : name;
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

// packages/core/src/logger.ts
import pino from "pino";

// packages/core/src/server.ts
import Fastify from "fastify";
import cors from "@fastify/cors";
import helmet from "@fastify/helmet";
import rateLimit from "@fastify/rate-limit";
import { Redis } from "ioredis";
import { ZodError } from "zod";

// packages/core/src/snowflake.ts
var SEQUENCE_BITS = 12n;
var MAX_SEQUENCE = (1n << SEQUENCE_BITS) - 1n;

// scripts/cpanel-reset.ts
var SERVICES = ["bus", "auth", "users", "chat", "media", "meet", "notify", "admin"];
var KEEP = /((^|_)schema_migrations|^reserved_usernames)$/;
async function main() {
  const really = process.argv.includes("--delete-everything");
  const env = loadConfig({});
  const databases = [...new Set(SERVICES.map((service) => databaseName(env, `talkie_${service}`)))];
  const db = await mysql.createConnection({
    host: env.DB_HOST,
    port: env.DB_PORT,
    user: env.DB_USER,
    password: env.DB_PASSWORD,
    multipleStatements: false,
    ...env.DB_SSL ? { ssl: { rejectUnauthorized: true } } : {}
  });
  let tables = 0;
  let rows = 0;
  try {
    for (const database of databases) {
      if (!/^[A-Za-z0-9_]{1,64}$/.test(database)) throw new Error(`Unsafe database name: ${database}`);
      const [list] = await db.query(
        "SELECT TABLE_NAME AS name, TABLE_ROWS AS approx FROM information_schema.TABLES WHERE TABLE_SCHEMA = ? AND TABLE_TYPE = 'BASE TABLE' ORDER BY TABLE_NAME",
        [database]
      );
      const names = list.filter((t) => !KEEP.test(t.name));
      if (!names.length) {
        console.log(`${database}: no tables (skipped)`);
        continue;
      }
      console.log(`
${database}`);
      if (really) await db.query("SET FOREIGN_KEY_CHECKS = 0");
      try {
        for (const { name } of names) {
          const [[count]] = await db.query(`SELECT COUNT(*) AS n FROM \`${database}\`.\`${name}\``);
          rows += Number(count.n);
          tables++;
          if (really) await db.query(`TRUNCATE TABLE \`${database}\`.\`${name}\``);
          console.log(`  ${really ? "emptied" : "would empty"} ${name} (${count.n} rows)`);
        }
      } finally {
        if (really) await db.query("SET FOREIGN_KEY_CHECKS = 1");
      }
    }
  } finally {
    await db.end();
  }
  const media = configPath(process.env.STORAGE_DIR || "data/media");
  let files = 0;
  if (process.env.STORAGE_DRIVER === "s3") {
    console.log("\nFiles are kept in S3 storage: empty that bucket in its own console.");
  } else {
    const entries = await readdir(media).catch(() => []);
    files = entries.length;
    if (really) for (const entry of entries) await rm(join(media, entry), { recursive: true, force: true });
    console.log(`
${really ? "Deleted" : "Would delete"} ${entries.length} item(s) in ${media}`);
  }
  console.log(`
${really ? "Done" : "Dry run"}: ${tables} tables, ${rows} rows${files ? `, ${files} upload folder item(s)` : ""}.`);
  if (!really) console.log("Nothing was changed. To delete it all for good: node reset.mjs --delete-everything");
  else console.log("Talkie is empty. Start the app again, then sign up with the email in OWNER_EMAILS to become the owner.");
}
main().catch((error) => {
  console.error("Reset failed:", error instanceof Error ? error.message : error);
  process.exit(1);
});
