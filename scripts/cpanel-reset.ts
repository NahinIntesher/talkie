// Bundled to reset.mjs for the cPanel build. Empties every Talkie table (accounts, chats, calls, meetings, statuses,
// sessions, the event log) and the uploaded files, but keeps the tables themselves and the record of applied
// migrations, so the app starts again as a fresh install.
//
//   node reset.mjs                       shows what would be deleted (nothing is changed)
//   node reset.mjs --delete-everything   deletes it, for good
//
// Stop the app first (cPanel → Setup Node.js App → Stop), run the command, then start it again.
import { readdir, rm } from 'node:fs/promises';
import { join } from 'node:path';
import mysql from 'mysql2/promise';
import { configPath, databaseName, loadConfig } from '@talkie/core';

const SERVICES = ['bus', 'auth', 'users', 'chat', 'media', 'meet', 'notify', 'admin'];
// Kept: which migrations ran (so tables are not rebuilt), and the reserved usernames the migrations put in.
const KEEP = /((^|_)schema_migrations|^reserved_usernames)$/;

async function main() {
  const really = process.argv.includes('--delete-everything');
  const env = loadConfig({});
  const databases = [...new Set(SERVICES.map((service) => databaseName(env, `talkie_${service}`)))];
  const db = await mysql.createConnection({
    host: env.DB_HOST,
    port: env.DB_PORT,
    user: env.DB_USER,
    password: env.DB_PASSWORD,
    multipleStatements: false,
    ...(env.DB_SSL ? { ssl: { rejectUnauthorized: true } } : {}),
  });
  let tables = 0;
  let rows = 0;
  try {
    for (const database of databases) {
      if (!/^[A-Za-z0-9_]{1,64}$/.test(database)) throw new Error(`Unsafe database name: ${database}`);
      const [list] = await db.query(
        "SELECT TABLE_NAME AS name, TABLE_ROWS AS approx FROM information_schema.TABLES WHERE TABLE_SCHEMA = ? AND TABLE_TYPE = 'BASE TABLE' ORDER BY TABLE_NAME",
        [database],
      );
      const names = (list as Array<{ name: string; approx: number | null }>).filter((t) => !KEEP.test(t.name));
      if (!names.length) {
        console.log(`${database}: no tables (skipped)`);
        continue;
      }
      console.log(`\n${database}`);
      if (really) await db.query('SET FOREIGN_KEY_CHECKS = 0');
      try {
        for (const { name } of names) {
          const [[count]] = (await db.query(`SELECT COUNT(*) AS n FROM \`${database}\`.\`${name}\``)) as unknown as [[{ n: number }]];
          rows += Number(count.n);
          tables++;
          if (really) await db.query(`TRUNCATE TABLE \`${database}\`.\`${name}\``);
          console.log(`  ${really ? 'emptied' : 'would empty'} ${name} (${count.n} rows)`);
        }
      } finally {
        if (really) await db.query('SET FOREIGN_KEY_CHECKS = 1');
      }
    }
  } finally {
    await db.end();
  }

  // Uploaded files (photos, videos, voice notes, documents, profile photos).
  const media = configPath(process.env.STORAGE_DIR || 'data/media');
  let files = 0;
  if (process.env.STORAGE_DRIVER === 's3') {
    console.log('\nFiles are kept in S3 storage: empty that bucket in its own console.');
  } else {
    const entries = await readdir(media).catch(() => [] as string[]);
    files = entries.length;
    if (really) for (const entry of entries) await rm(join(media, entry), { recursive: true, force: true });
    console.log(`\n${really ? 'Deleted' : 'Would delete'} ${entries.length} item(s) in ${media}`);
  }

  console.log(`\n${really ? 'Done' : 'Dry run'}: ${tables} tables, ${rows} rows${files ? `, ${files} upload folder item(s)` : ''}.`);
  if (!really) console.log('Nothing was changed. To delete it all for good: node reset.mjs --delete-everything');
  else console.log('Talkie is empty. Start the app again, then sign up with the email in OWNER_EMAILS to become the owner.');
}

main().catch((error) => {
  console.error('Reset failed:', error instanceof Error ? error.message : error);
  process.exit(1);
});
