import { Kysely, PostgresDialect } from 'kysely';
import { Pool } from 'pg';

import type { Database } from './types';

// Reads a non-negative integer setting from the environment.
function readInt(name: string, fallback: number): number {
  const value = Number(process.env[name] ?? fallback);
  return Number.isInteger(value) && value >= 0 ? value : fallback;
}

function createPool() {
  return new Pool({
    connectionString: process.env.DATABASE_URL,
    // TLS required for non-local databases; rejectUnauthorized: false would accept a MITM proxy.
    ssl: process.env.NODE_ENV === 'production' ? { rejectUnauthorized: true } : undefined,
    max: readInt('DB_POOL_MAX', 10),
    idleTimeoutMillis: readInt('DB_IDLE_TIMEOUT_MS', 10000),
    connectionTimeoutMillis: readInt('DB_CONNECT_TIMEOUT_MS', 10000),
    maxLifetimeSeconds: readInt('DB_MAX_LIFETIME_SECONDS', 1800),
  });
}

const globalForKysely = globalThis as unknown as { db?: Kysely<Database> };

export const db =
  globalForKysely.db ?? new Kysely<Database>({ dialect: new PostgresDialect({ pool: createPool() }) });

if (process.env.NODE_ENV !== 'production') globalForKysely.db = db;
