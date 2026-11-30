<!-- ref: add/database/typescript/nextjs-drizzle.md
     loaded-by: add/database/typescript.md → add/SKILL.md
     prereq: Stack = Next.js, ORM = Drizzle (SQL, standard auth). Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## Next.js + Drizzle (SQL)

> **Pre-release notice**: Drizzle ORM v1 is still pre-release — pin the RC exactly. `drizzle-zod` is merged into `drizzle-orm/zod` — import from there, not the old `drizzle-zod` package.

#### A1. Install Dependencies

Read the exact RC from `cat "<skill-dir>/../../.claude/rules/nextjs.md"` (projects have no copy) and install it exactly, never the floating `@rc` tag:

```bash
pnpm add --save-exact drizzle-orm@<exact-rc-from-rules> postgres
pnpm add -D --save-exact drizzle-kit@<exact-rc-from-rules>
```

Keep both on the same RC — a mismatched `drizzle-kit` writes migrations the runtime cannot read.

`drizzle-kit` pulls in `esbuild`, whose install script pnpm 12 blocks — `pnpm install` fails with `ERR_PNPM_IGNORED_BUILDS` until you record a decision. Its binary ships as an optional dependency, so deny the script under `allowBuilds:` in `pnpm-workspace.yaml`:

```yaml
  esbuild: false
```

#### A2. Add Database Scripts

Add to `package.json`:

```json
{
  "scripts": {
    "db:generate": "drizzle-kit generate",
    "db:migrate": "drizzle-kit migrate",
    "db:push": "drizzle-kit push",
    "db:studio": "drizzle-kit studio"
  }
}
```

#### A3. Create Drizzle Config

Run `TC_PART=leaf TC_LEAF=add/database/typescript/nextjs-drizzle bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies every file in `<skill-dir>/database/typescript/nextjs-drizzle/template/` (listed in `<skill-dir>/database/typescript/nextjs-drizzle/template.manifest`) into the project, and writes nothing, ending with a `STOP:` line, when a path is in the way. A later step that names one of those files only explains it.

**`drizzle.config.ts`** (project root)

#### A4. Define Schema

**`src/integrations/database/schema.ts`**

#### A5. Create Database Client

**`src/integrations/database/db-client.ts`**

> **TLS**: the `ssl` option is the enforcement point for the app (`next build`/`next start` run with `NODE_ENV=production`). `drizzle.config.ts` runs as a standalone CLI outside Next.js and uses only the URL — against any non-local database, end that `DATABASE_URL` with `?sslmode=verify-full` so `drizzle-kit migrate` verifies the server certificate (`require` encrypts without verifying identity).

> **Why the singleton**: dev hot reload would open a new pool each time; the `globalThis` cache prevents connection exhaustion.

#### A6. Create Barrel Export

**`src/integrations/database/index.ts`**

#### A7. Add Factory Function

Add to **`src/integrations/factories.ts`**:

```ts
import { db } from './database/db-client';

export function DB() {
  return db;
}
```

#### A8. Configure Environment

Add to `.env.local` and `.env.example`:

```env
DATABASE_URL="postgresql://DBUSER:DBPASSWORD@localhost:5432/DBNAME"

# Pool per process, timeouts in seconds: instances x DB_POOL_MAX must stay under the database connection limit.
DB_POOL_MAX=10
DB_IDLE_TIMEOUT=20
DB_CONNECT_TIMEOUT=10
DB_MAX_LIFETIME=1800
```

> **Connection pooling**: `db-client.ts` keeps one postgres.js client per process and, in dev, reuses it across hot reloads through `globalThis`, so reloads do not leak connections; never create a client per request. postgres.js `max` caps connections (default 10), `idle_timeout` closes idle ones (default 0, never), `connect_timeout` bounds a new connection (default 30 s) and `max_lifetime` replaces old ones (default a random 30 to 60 minutes); all four are seconds except `max`. postgres.js has no health-check option: a dropped connection fails one query and is replaced. Sizing: instances × `DB_POOL_MAX` must stay under the database `max_connections`; every serverless instance holds its own pool, so put PgBouncer or a provider pooler in front and keep `DB_POOL_MAX` small. Behind PgBouncer in transaction mode also pass `prepare: false`.

#### A9. Generate & Run Migrations

```bash
pnpm db:generate
pnpm db:migrate
```

`pnpm db:push` applies the schema without migration files — dev only, never production.

#### A9b. Persist better-auth sessions (only if `src/lib/auth.ts` exists)

Without this, `templatecentral:add (auth)` keeps users and sessions in process memory. Drizzle v1 has no `relations()` export, so use the adapter's Relations v2 entry point (the default `better-auth/adapters/drizzle` entry generates v0.x `relations()` code that fails `tsc` and the build):

```bash
pnpm add @better-auth/drizzle-adapter
```

Keep it on the same version as `better-auth` — the two release in lockstep.

Export the schema namespace from `src/integrations/database/index.ts`:

```ts
export * as schema from './schema';
```

In `src/lib/auth.ts`, import `drizzleAdapter` from `@better-auth/drizzle-adapter/relations-v2` and `{ db, schema }` from `@/integrations/database`, then add `database: drizzleAdapter(db, { provider: 'pg', schema }),` after `secret`. Generate the auth tables with the CLI matching the installed `better-auth` version — it imports `src/lib/auth.ts`, so run it with `BETTER_AUTH_SECRET` exported (any `openssl rand -base64 32` value) — then re-export them and create the migration:

```bash
npx auth@<installed-better-auth-version> generate --output src/integrations/database/auth-schema.ts --yes
echo "export * from './auth-schema';" >> src/integrations/database/schema.ts
pnpm db:generate
```

`auth-schema.ts` is CLI-owned — regenerate it after every better-auth upgrade instead of editing it. Its exported `authRelations` only needs passing to `drizzle({ relations })` if you enable `advanced.database.joins`.

#### A10. Usage

**In API routes** (for client-side fetching via React Query):

```ts
// src/app/api/users/route.ts
import { NextResponse } from 'next/server';
import { db, users } from '@/integrations/database';
import { withLogging } from '@/lib/utils/with-logging';

export const GET = withLogging(async () => {
  // Explicit column list — never send full records to the browser.
  const all = await db
    .select({ id: users.id, email: users.email, name: users.name })
    .from(users);
  return NextResponse.json(all);
});
```

**In Server Components** (direct DB access, no API hop):

```tsx
// src/app/dashboard/users/page.tsx
import { db, users } from '@/integrations/database';

export default async function UsersPage() {
  const all = await db.select({ id: users.id, name: users.name }).from(users);
  return <UserList users={all} />;
}
```

**Via factory** (in feature services):

```ts
import { DB } from '@/integrations/factories';
import { users } from '@/integrations/database';

const all = await DB().select().from(users);
```

#### A11. Validate

```bash
pnpm db:generate && pnpm build
```

Confirm the migration file was generated and the build succeeds with no type errors.

> High compliance later: `templatecentral:migrate` (database) switches to Kysely + AWS IAM.

---

## Rules

- Keep the cached singleton — it prevents connection exhaustion on hot reload.
- **Drizzle**: Run `pnpm db:generate` after schema changes; run `pnpm db:migrate` to apply. `pnpm db:push` is dev-only, never production. Commit the migrations in `drizzle/`. No IAM variant — use Kysely for IAM auth.

---
