<!-- ref: add/database/typescript/nestjs-kysely.md
     loaded-by: add/database/typescript.md → add/SKILL.md
     prereq: Stack = NestJS, ORM = Kysely (SQL, supports standard + AWS IAM auth). Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## NestJS + Kysely (SQL)

Kysely: a type-safe SQL query builder, password auth by default. IAM auth and auth-stub completion are sibling add-ons (`nestjs-kysely-iam.md`, `nestjs-kysely-auth.md`).

#### B1. Install Dependencies

`tsx` pulls in `esbuild`, whose install script pnpm 12 blocks (`ERR_PNPM_IGNORED_BUILDS`). Its binary ships as an optional dependency, so deny the script under the existing `allowBuilds:` in `pnpm-workspace.yaml`:

```yaml
  esbuild: false
```

```bash
pnpm add kysely pg
pnpm add -D @types/pg tsx
```

Add a migration script to `package.json`:

```json
{
  "scripts": {
    "migrate": "tsx src/database/migrate.ts"
  }
}
```

#### B2. Create KyselyService

Run `TC_PART=leaf TC_LEAF=add/database/typescript/nestjs-kysely bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies every file in `<skill-dir>/database/typescript/nestjs-kysely/template/` (listed in `<skill-dir>/database/typescript/nestjs-kysely/template.manifest`) into the project, and writes nothing, ending with a `STOP:` line, when a path is in the way. A later step that names one of those files only explains it.

> The copied `kysely.service.ts` reads `serviceConfig.DATABASE_URL`, which B7 (Configure Environment) adds; the build fails until B7 is done.

**`src/database/kysely.service.ts`**

> **TLS against a managed Postgres.** `rejectUnauthorized: true` verifies the server
> certificate against Node's default trust store. Providers whose certs chain to a public
> CA (Neon, Supabase, most Azure/GCP endpoints) work as-is. **AWS RDS does not** — its
> certs chain to the Amazon RDS root CA, which Node does not ship, so verification fails
> with `SELF_SIGNED_CERT_IN_CHAIN`. Install the CA bundle rather than reaching for
> `rejectUnauthorized: false`, which disables authentication entirely and leaves the
> connection open to MITM:
>
> ```bash
> mkdir -p certs
> curl -fsSL -o certs/rds-global-bundle.pem \
>   https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
> ```
>
> Commit it (a public certificate, not a secret) or bake it into the image, and set
> `RDS_CA_BUNDLE_PATH=certs/rds-global-bundle.pem` in `.env` and `.env.example`. Pass it as
> `ssl: { rejectUnauthorized: true, ca: readFileSync(process.env.RDS_CA_BUNDLE_PATH!, 'utf8') }`,
> or set `NODE_EXTRA_CA_CERTS=/app/certs/rds-global-bundle.pem` process-wide in a container.
>
> Appending `?sslmode=require` to `DATABASE_URL` is **not** a substitute: `require` only
> asks for encryption, it does not verify the server's identity.

#### B3. Define Database Types

**`src/database/types.ts`**

> **Tip**: `pnpm dlx kysely-codegen` generates these types from a live database. Run it ad hoc, not as a devDependency — its `micromatch → braces` chain has an unfixed High advisory that fails `pnpm audit --audit-level=high`.

#### B4. Create DatabaseModule

**`src/database/database.module.ts`**

#### B5. Register in AppModule

Import `DatabaseModule` in `src/app.module.ts`:

```typescript
import { DatabaseModule } from './database/database.module';

@Module({
  imports: [
    DatabaseModule,
    // ...existing modules
  ],
})
export class AppModule {}
```

#### B6. Create First Migration

**`src/database/migrations/001_initial.ts`**

Migration runner, **`src/database/migrate.ts`** (copied above):

Run migrations with: `pnpm migrate`

#### B7. Configure Environment

Add `DATABASE_URL` to `envSchema` in `src/config/env.config.ts` — validated at import, so boot fails when it is missing:

```typescript
const envSchema = z.object({
  // ... existing fields ...
  DATABASE_URL: z.string().min(1),
  DB_POOL_MAX: z.coerce.number().int().positive().default(10),
  DB_IDLE_TIMEOUT_MS: z.coerce.number().int().min(0).default(10000),
  DB_CONNECT_TIMEOUT_MS: z.coerce.number().int().min(0).default(10000),
  DB_MAX_LIFETIME_SECONDS: z.coerce.number().int().min(0).default(1800),
});
```

```typescript
export const serviceConfig = {
  // ... existing fields ...
  DATABASE_URL: env.DATABASE_URL,
  DB_POOL_MAX: env.DB_POOL_MAX,
  DB_IDLE_TIMEOUT_MS: env.DB_IDLE_TIMEOUT_MS,
  DB_CONNECT_TIMEOUT_MS: env.DB_CONNECT_TIMEOUT_MS,
  DB_MAX_LIFETIME_SECONDS: env.DB_MAX_LIFETIME_SECONDS,
};
```

Add to `.env` and `.env.example`:

```env
DATABASE_URL="postgresql://DBUSER:DBPASSWORD@localhost:5432/DBNAME"

# Pool per process: instances x DB_POOL_MAX must stay under the database connection limit.
DB_POOL_MAX=10
DB_IDLE_TIMEOUT_MS=10000
DB_CONNECT_TIMEOUT_MS=10000
DB_MAX_LIFETIME_SECONDS=1800
```

> **Connection pooling**: the service builds one `pg` `Pool` per process and Kysely shares it, so never create a pool per request. `max` caps connections (default 10), `idleTimeoutMillis` closes idle ones (default 10000), `connectionTimeoutMillis` bounds waiting for a connection (default 0, no timeout) and `maxLifetimeSeconds` replaces old ones (default off). The pool has no ping option: attach `pool.on('error', ...)` so an idle client failing does not crash the process. Sizing: instances × `DB_POOL_MAX` must stay under the database `max_connections`; on serverless or many instances put PgBouncer in front.

#### B8. Usage

Inject `KyselyService` in any module's service:

```typescript
import { Injectable } from '@nestjs/common';

import { KyselyService } from '../../database/kysely.service';

@Injectable()
export class UserService {
  constructor(private readonly db: KyselyService) {}

  // Explicit columns, not selectAll(): once auth lands, users carries hashed_password.
  private static readonly PUBLIC_COLUMNS = ['id', 'email', 'name', 'created_at'] as const;

  findAll() {
    return this.db.selectFrom('users').select(UserService.PUBLIC_COLUMNS).execute();
  }

  findById(id: string) {
    return this.db
      .selectFrom('users')
      .select(UserService.PUBLIC_COLUMNS)
      .where('id', '=', id)
      .executeTakeFirst();
  }

  create(data: { email: string; name: string }) {
    return this.db
      .insertInto('users')
      .values(data)
      .returning(UserService.PUBLIC_COLUMNS)
      .executeTakeFirstOrThrow();
  }
}
```

#### B9. Keep Tests Runnable Without a Database

Vitest does not load `.env`, and `env.config.ts` now throws without `DATABASE_URL` — add it to `test.env` in **both** `vitest.config.mts` and `vitest.config.e2e.mts` (create the object if needed):

```typescript
    // pg connects lazily, so this placeholder is never dialled unless a test queries.
    env: { DATABASE_URL: 'postgresql://localhost:5432/test' },
```

`KyselyService.onModuleInit` probes the database, so every e2e suite that boots `AppModule` without one (`test/app.e2e-spec.ts`, `test/auth.e2e-spec.ts`, …) overrides it:

```typescript
import { KyselyService } from '../src/database/kysely.service';

const moduleFixture = await Test.createTestingModule({ imports: [AppModule] })
  // No database in this suite: skip KyselyService's connection probe.
  .overrideProvider(KyselyService)
  .useValue({})
  .compile();
```

Suites with real queries use a disposable Postgres (CI service container); the job's `DATABASE_URL` wins over `test.env`.

#### B10. Validate

```bash
pnpm check && pnpm build && pnpm test && pnpm test:e2e
```

---

## Rules

- **Kysely**: Write manual `up`/`down` migration files in `src/database/migrations/`, named `NNN_<description>.ts` with the next unused number — Kysely runs them in name order and fails on a file that sorts before an executed one. Use `kysely-codegen` to regenerate types after schema changes. For IAM auth, install `@aws-sdk/rds-signer` and use the IAM variant constructor from `nestjs-kysely-iam.md`; query code is unchanged.
- **Auth integration** — if `templatecentral:add` (auth) ran first, `nestjs-kysely-auth.md` replaces its 501 stubs; it is loaded alongside this guide, not from it.

---
