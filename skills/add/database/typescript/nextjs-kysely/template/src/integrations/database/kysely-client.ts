import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';

import type { Database } from './types';

// Reads an integer setting. Unset or blank uses the default, a bad value throws.
function readInt(name: string, fallback: number, min: number): number {
  const raw = process.env[name];
  if (raw === undefined || raw.trim() === '') return fallback;
  const value = Number(raw);
  if (!Number.isInteger(value) || value < min) throw new Error(`${name} must be an integer >= ${min}`);
  return value;
}

function createPool() {
  return new Pool({
    connectionString: process.env.DATABASE_URL,
    // TLS required for non-local databases; rejectUnauthorized: false would accept a MITM proxy.
    ssl: process.env.NODE_ENV === 'production' ? { rejectUnauthorized: true } : undefined,
    max: readInt('DB_POOL_MAX', 10, 1),
    idleTimeoutMillis: readInt('DB_IDLE_TIMEOUT_MS', 10000, 0),
    connectionTimeoutMillis: readInt('DB_CONNECT_TIMEOUT_MS', 10000, 1),
    maxLifetimeSeconds: readInt('DB_MAX_LIFETIME_SECONDS', 1800, 1),
  });
}

const globalForKysely = globalThis as unknown as { db?: Kysely<Database> };

export const db =
  globalForKysely.db ?? new Kysely<Database>({ dialect: new PostgresDialect({ pool: createPool() }) });

if (process.env.NODE_ENV !== 'production') globalForKysely.db = db;
