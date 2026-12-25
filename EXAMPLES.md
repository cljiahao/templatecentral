# Examples

Practical walkthroughs for each scaffold. All assume Protostar is installed:

```
claude plugin marketplace add cljiahao/protostar
claude plugin install protostar
```

Every scaffold also ships `AGENTS.md` + `CLAUDE.md`, the `.agents → .claude` symlink, and the AI harness hook kit (see [README → Four stacks](README.md#four-stacks)), so the per-stack lists below omit them.

---

## Next.js (App Router + shadcn/ui)

```
User: scaffold a Next.js app called "dashboard"
```

What ships: App Router, shadcn/ui, TanStack Query, Vitest, ESLint, Prettier, Docker.

**Add auth after scaffolding:**
```
User: add authentication
→ protostar:add
```

**Add a database:**
```
User: add a PostgreSQL database with Drizzle
→ protostar:add
```

**Add a page:**
```
User: add a settings page
→ protostar:add
```

---

## FastAPI (Python 3.14 + Pydantic v2)

```
User: scaffold a FastAPI backend called "api"
```

What ships: layered `src/` layout, pydantic-settings config, structlog, Ruff, pytest, Docker.

**Add JWT auth (argon2 hashing; stubbed until a database exists):**
```
User: add authentication
→ protostar:add
```

**Add a database (completes the auth stub):**
```
User: add a PostgreSQL database with SQLAlchemy
→ protostar:add
```

**Auth + database together — order matters:**
```
User: add auth and a database
→ protostar:add (auth first, then database)
```

---

## NestJS (TypeScript + Fastify + Vitest)

```
User: scaffold a NestJS API called "service"
```

What ships: Fastify adapter, nestjs-zod, Vitest, ESLint, Docker.

**Add an endpoint (NestJS module):**
```
User: add a users endpoint
→ protostar:add
```

**Add auth:**
```
User: add authentication
→ protostar:add
```

---

## Vite + React (SPA + TanStack Query + shadcn/ui)

```
User: scaffold a Vite React app called "frontend"
```

What ships: React 19, TanStack Query, shadcn/ui, React Hook Form, Zod, Vitest, Docker.

**Add a page:**
```
User: add a settings page
→ protostar:add
```

**Add a component (routed via feature):**
```
User: add a data table component
→ protostar:add
```

---

## Full-stack: Next.js frontend + FastAPI backend

```
User: scaffold a Next.js frontend and a FastAPI backend
→ protostar:scaffold (run twice — once per project)

User: connect the frontend to the backend
→ protostar:standards (full-stack-pairing)

User: check the frontend and backend types agree
→ protostar:standards (full-stack-pairing)
```

---

## Mutation Testing (all stacks)

```
User: add mutation testing
→ protostar:add
```

Adds a gate with StrykerJS (TypeScript stacks) or mutmut (FastAPI), run at pre-push and in CI. It fails when a mutant on a changed line survives.
See the generated `stryker.config.mjs` or `pyproject.toml [tool.mutmut]` for configuration.

---

## Drift Check (session hygiene)

```
User: check for drift
→ protostar:standards
```

Checks whether dependencies, patterns, and conventions still match current Protostar standards — run it at the start of a session on an existing project.
