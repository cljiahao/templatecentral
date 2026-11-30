import { drizzle } from 'drizzle-orm/postgres-js';
import postgres from 'postgres';

// Reads a non-negative integer setting from the environment.
function readInt(name: string, fallback: number): number {
  const value = Number(process.env[name] ?? fallback);
  return Number.isInteger(value) && value >= 0 ? value : fallback;
}

// v1's drizzle() generic is TRelations, not the schema; tables are passed per query.
const globalForDb = globalThis as unknown as { db?: ReturnType<typeof drizzle> };

export const db =
  globalForDb.db ??
  drizzle({
    client: postgres(process.env.DATABASE_URL!, {
      // postgres.js defaults to plaintext; only next dev skips TLS, verify-full checks chain and host.
      ssl: process.env.NODE_ENV === 'production' ? 'verify-full' : false,
      max: readInt('DB_POOL_MAX', 10),
      idle_timeout: readInt('DB_IDLE_TIMEOUT', 20),
      connect_timeout: readInt('DB_CONNECT_TIMEOUT', 10),
      max_lifetime: readInt('DB_MAX_LIFETIME', 1800),
    }),
  });

if (process.env.NODE_ENV !== 'production') globalForDb.db = db;
