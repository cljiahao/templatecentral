import { drizzle } from 'drizzle-orm/postgres-js';
import postgres from 'postgres';

// Reads an integer setting. Unset or blank uses the default, anything but a whole number throws.
function readInt(name: string, fallback: number, min: number): number {
  const raw = process.env[name]?.trim();
  if (raw === undefined || raw === '') return fallback;
  const value = /^\d+$/.test(raw) ? Number(raw) : NaN;
  if (!Number.isSafeInteger(value) || value < min) throw new Error(`${name} must be a whole number >= ${min}`);
  return value;
}

// v1's drizzle() generic is TRelations, not the schema; tables are passed per query.
const globalForDb = globalThis as unknown as { db?: ReturnType<typeof drizzle> };

export const db =
  globalForDb.db ??
  drizzle({
    client: postgres(process.env.DATABASE_URL!, {
      // postgres.js defaults to plaintext; only next dev skips TLS, verify-full checks chain and host.
      ssl: process.env.NODE_ENV === 'production' ? 'verify-full' : false,
      max: readInt('DB_POOL_MAX', 10, 1),
      idle_timeout: readInt('DB_IDLE_TIMEOUT', 20, 0),
      connect_timeout: readInt('DB_CONNECT_TIMEOUT', 10, 1),
      max_lifetime: readInt('DB_MAX_LIFETIME', 1800, 1),
    }),
  });

if (process.env.NODE_ENV !== 'production') globalForDb.db = db;
