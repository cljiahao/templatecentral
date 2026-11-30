<!-- ref: add/database/pooling.md
     loaded-by: add/database/python.md, add/database/typescript.md → add/SKILL.md
     prereq: A SQL or MongoDB database guide ran and copied its template. Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
# Database Connection Pooling

Run after the chosen database guide. The copied client or engine reads the settings below; add the block for your layer. Each template sets every value explicitly, and every value is a safe default, not a secret. FastAPI: a missing field is an `AttributeError` at import. NestJS: a missing `serviceConfig` key is a typecheck error. Next.js reads `process.env` at module load: an unset or blank variable uses the seeded value, and anything but a whole number, or a value below its minimum, throws naming the variable. Pool max and the timeouts must be at least 1; only the idle and minimum settings may be 0.

**Rules for every layer**

- One engine, pool or client per process, shared by all requests. Never create one per request.
- Next.js dev hot reload re-runs the module: the templates keep the client on `globalThis`, so keep that pattern.
- Sizing: instances × workers × pool size (plus overflow) must stay under the database connection limit. Each worker process has its own pool.
- Many instances or serverless: every instance holds its own pool, so keep it small and put an external connection pooler in front. Not a seeded dependency.
- IAM variants: their code keeps the library defaults or a fixed `max` or `maxPoolSize`; pass the same options from the standard template to the IAM `create_engine`, `Pool` or connect call.

## SQLAlchemy (FastAPI, `sqlalchemy.md` and `sqlalchemy-iam.md`)

The standard template sets `pool_size` 5, `max_overflow` 10, `pool_timeout` 30 s, `pool_recycle` 1800 s and `pool_pre_ping` on. Pre-ping tests a connection on checkout, so a restarted database does not fail a request. In-memory SQLite uses another pool class, so the template skips these arguments for SQLite. The IAM `create_engine` takes the same four arguments plus `pool_pre_ping=True`; recycling makes each reconnect sign a fresh token.

Add to `APISettings` in `src/core/config.py`:

```python
    DB_POOL_SIZE: int = Field(default=5, ge=1, description="Connections kept per process")
    DB_MAX_OVERFLOW: int = Field(default=10, ge=0, description="Extra connections allowed under burst")
    DB_POOL_TIMEOUT: int = Field(default=30, ge=1, description="Seconds to wait for a free connection")
    DB_POOL_RECYCLE: int = Field(default=1800, ge=-1, description="Seconds before a connection is replaced")
```

Document in `src/.env.default`: `DB_POOL_SIZE=5`, `DB_MAX_OVERFLOW=10`, `DB_POOL_TIMEOUT=30`, `DB_POOL_RECYCLE=1800`. Sizing: instances × workers × (`DB_POOL_SIZE` + `DB_MAX_OVERFLOW`).

## PyMongo async and Beanie (FastAPI)

The template sets `maxPoolSize` 20, `minPoolSize` 0, `maxIdleTimeMS` 60000 and `waitQueueTimeoutMS` 10000. Sizing: instances × workers × `MONGODB_MAX_POOL_SIZE` × servers.

Add to `APISettings`:

```python
    MONGODB_MAX_POOL_SIZE: int = Field(default=20, ge=1, description="Max connections per server, per process")
    MONGODB_MIN_POOL_SIZE: int = Field(default=0, ge=0, description="Connections kept warm per server")
    MONGODB_MAX_IDLE_TIME_MS: int = Field(default=60000, ge=0, description="Idle ms before a connection closes")
    MONGODB_WAIT_QUEUE_TIMEOUT_MS: int = Field(default=10000, ge=1, description="Ms to wait for a free connection")
```

Document in `src/.env.default`: `MONGODB_MAX_POOL_SIZE=20`, `MONGODB_MIN_POOL_SIZE=0`, `MONGODB_MAX_IDLE_TIME_MS=60000`, `MONGODB_WAIT_QUEUE_TIMEOUT_MS=10000`.

## Drizzle with postgres.js (NestJS and Next.js)

The templates set `max` 10, `idle_timeout` 20 s, `connect_timeout` 10 s and `max_lifetime` 1800 s, and reject a `max_lifetime` below 1. Behind a transaction-mode pooler, check the pooler's prepared-statement support.

NestJS: add to `envSchema` in `src/config/env.config.ts`, then add each key to `serviceConfig` as `KEY: env.KEY`:

```typescript
  DB_POOL_MAX: z.coerce.number().int().positive().default(10),
  DB_IDLE_TIMEOUT: z.coerce.number().int().min(0).default(20),
  DB_CONNECT_TIMEOUT: z.coerce.number().int().positive().default(10),
  DB_MAX_LIFETIME: z.coerce.number().int().positive().default(1800),
```

Next.js reads `process.env` in `db-client.ts`, so only the env file changes. Both: add to `.env.example`: `DB_POOL_MAX=10`, `DB_IDLE_TIMEOUT=20`, `DB_CONNECT_TIMEOUT=10`, `DB_MAX_LIFETIME=1800`. Sizing: instances × `DB_POOL_MAX`.

## Kysely with node-postgres (NestJS and Next.js)

The templates set `max` 10, `idleTimeoutMillis` 10000, `connectionTimeoutMillis` 10000 and `maxLifetimeSeconds` 1800. The NestJS service attaches `pool.on('error')` so a failing idle client does not crash the process.

NestJS: add to `envSchema` in `src/config/env.config.ts`, then add each key to `serviceConfig` as `KEY: env.KEY`:

```typescript
  DB_POOL_MAX: z.coerce.number().int().positive().default(10),
  DB_IDLE_TIMEOUT_MS: z.coerce.number().int().min(0).default(10000),
  DB_CONNECT_TIMEOUT_MS: z.coerce.number().int().positive().default(10000),
  DB_MAX_LIFETIME_SECONDS: z.coerce.number().int().positive().default(1800),
```

Next.js reads `process.env` in `kysely-client.ts`. Both: add to `.env.example`: `DB_POOL_MAX=10`, `DB_IDLE_TIMEOUT_MS=10000`, `DB_CONNECT_TIMEOUT_MS=10000`, `DB_MAX_LIFETIME_SECONDS=1800`. Sizing: instances × `DB_POOL_MAX`.

## Mongoose (NestJS and Next.js)

The templates set `maxPoolSize` 10, `minPoolSize` 0, `maxIdleTimeMS` 60000 and `waitQueueTimeoutMS` 10000, passed through `mongoose.connect` and `MongooseModule.forRoot`. Each extra Mongoose connection has its own pool. Sizing: instances × `MONGODB_MAX_POOL_SIZE` × servers. On serverless keep `serverSelectionTimeoutMS` low, as the Next.js template does.

NestJS: add to `envSchema` in `src/config/env.config.ts`, then add each key to `serviceConfig` as `KEY: env.KEY`:

```typescript
  MONGODB_MAX_POOL_SIZE: z.coerce.number().int().positive().default(10),
  MONGODB_MIN_POOL_SIZE: z.coerce.number().int().min(0).default(0),
  MONGODB_MAX_IDLE_TIME_MS: z.coerce.number().int().min(0).default(60000),
  MONGODB_WAIT_QUEUE_TIMEOUT_MS: z.coerce.number().int().positive().default(10000),
```

Next.js reads `process.env` in `mongoose-client.ts`. Both: add to `.env` or `.env.local` and `.env.example`: `MONGODB_MAX_POOL_SIZE=10`, `MONGODB_MIN_POOL_SIZE=0`, `MONGODB_MAX_IDLE_TIME_MS=60000`, `MONGODB_WAIT_QUEUE_TIMEOUT_MS=10000`.
