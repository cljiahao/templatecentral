import { Injectable, Logger, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { Kysely, PostgresDialect, sql } from 'kysely';
import { Pool } from 'pg';

import { appConfig, serviceConfig } from '../config/env.config';
import type { Database } from './types';

@Injectable()
export class KyselyService extends Kysely<Database> implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(KyselyService.name);

  constructor() {
    const pool = new Pool({
      connectionString: serviceConfig.DATABASE_URL,
      max: serviceConfig.DB_POOL_MAX,
      idleTimeoutMillis: serviceConfig.DB_IDLE_TIMEOUT_MS,
      connectionTimeoutMillis: serviceConfig.DB_CONNECT_TIMEOUT_MS,
      maxLifetimeSeconds: serviceConfig.DB_MAX_LIFETIME_SECONDS,
      // node-postgres does not negotiate TLS itself; disabled in dev only, never for remote databases.
      ssl: appConfig.ENVIRONMENT === 'dev' ? false : { rejectUnauthorized: true },
    });

    // An idle client failing emits on the pool; unhandled it would crash the process.
    pool.on('error', (error) => new Logger(KyselyService.name).error('Idle database client failed', error));

    super({ dialect: new PostgresDialect({ pool }) });
  }

  async onModuleInit() {
    try {
      await sql`SELECT 1`.execute(this);
      this.logger.log('Database connection verified');
    } catch (error) {
      this.logger.error('Database connection failed', error);
      throw error;
    }
  }

  async onModuleDestroy() {
    await this.destroy();
  }
}
