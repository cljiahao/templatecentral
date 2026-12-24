<!-- ref: standards/full-stack-pairing/implementation.md
     loaded-by: standards/SKILL.md
     prereq: Multi-stack pairing workflow. Do not invoke this file directly — it is loaded at runtime by the templatecentral:standards skill. -->

# Full-Stack Pairing Guide

Connect a templateCentral frontend to a templateCentral backend through a same-origin proxy.

## Inputs

Scan the current directory and its immediate subdirectories for `AGENTS.md` files whose line 1 is a `<!-- protostar: <stack>@` (older: `<!-- templateCentral:`) marker; the stack says which is frontend and backend. Ask only if either side has zero or several candidates. A side without the marker is not a templateCentral project: run `templatecentral:migrate`, and if it is still absent, exit without generating files.

## Supported Pairings

| Frontend | Backend | Proxy Method |
|----------|---------|-------------|
| Vite + React | FastAPI | Vite `server.proxy` |
| Vite + React | NestJS | Vite `server.proxy` |
| Next.js | FastAPI | Next.js `rewrites` in `next.config.ts` |
| Next.js | NestJS | Next.js `rewrites` in `next.config.ts` |

## Steps

### 1. Backend CORS — Not Needed for the Paired Frontend

Every pairing is **same-origin**: the browser calls its own origin (`/api` or `/api/external`) and the proxy (Step 2 dev, Step 6 prod) forwards server-side, so the frontend's origin does **not** go into the backend's CORS list. Cookie auth (Step 5) *requires* this. Leave `CORS_ORIGINS` (FastAPI, `src/.env`) / `CLIENT_URL` (NestJS, `.env`) as they are.

### 2. Configure Frontend Proxy (Development)

#### Vite + React (`vite.config.ts`)

Merge the `server.proxy` block from `<skill-dir>/full-stack-pairing/template/vite-react/vite.config.ts` into the `defineConfig` of the project's existing `vite.config.ts`; never replace the file (it keeps the react plugin, the `@` alias and the test config).

> Backend scaffolds serve routes at root; if you add a global `/api` prefix to the backend, drop the rewrite. Cookies the backend sets through the proxy carry no `Domain`, so the browser stores them for the SPA's own origin (`localhost:3000`) — where `csrfHeader()` can read `XSRF-TOKEN`.

#### Next.js (`next.config.ts`)

Merge the `rewrites()` method from `<skill-dir>/full-stack-pairing/template/nextjs/next.config.ts` into `nextConfig` in the project's existing `next.config.ts`; never replace the file (it keeps `headers()` and `output`).

> Backend scaffolds serve routes at root; if you add a global `/api` prefix to the backend, append `/api` before `/:path*` in the destination.

Add the browser path to `src/lib/constants/routes.ts` — a fixed same-origin path, so it is a constant, not a `NEXT_PUBLIC_*` variable:

Merge the `BACKEND` entry from `<skill-dir>/full-stack-pairing/template/nextjs/src/lib/constants/routes.ts` into `API_ROUTES` in the project's existing `src/lib/constants/routes.ts`; never replace the file (it keeps `PAGE_ROUTES`).

What the rewrite does:

- **`proxy.ts` runs first**, so the auth proxy gates `/api/external/*` (401 without a session cookie) before anything is forwarded. Add the backend's unauthenticated endpoints to `proxy.ts` as **exact paths** (`/api/external/auth/session`, `/api/external/health`), never `PUBLIC_API_PREFIXES` entries (a prefix also matches `…/auth/sessionX` and `…/auth/session/..%2Fx`). The backend's own check is the one that counts
- **Passed through unchanged:** `Cookie`, `Authorization`, `X-CSRF-Token`, body, response status and `Set-Cookie` (no `Domain`, so cookies stay on the Next origin where `XSRF-TOKEN` is readable). Every Next-origin cookie reaches the backend, so only rewrite to a backend you own
- **Rewritten:** `Host` (backend), `X-Forwarded-Host` (Next's host), `X-Forwarded-Proto`/`-Port`. A client-sent `X-Forwarded-For` is forwarded **as-is**, so list Next in the backend's `TRUST_PROXY` only when an ingress in front of Next overwrites it — otherwise any client picks its own rate-limit key
- **Not applied:** `headers()` and `applyFrameProtection` (`src/lib/security/frame-protection.ts`) skip `/api/external` and `/api/external/*`, keeping the backend's stricter `default-src 'none'` CSP — leave the backend's own headers on (FastAPI `SecurityHeadersMiddleware`, NestJS `@fastify/helmet`). Renaming `API_ROUTES.BACKEND` means changing `BACKEND_PROXY_PATH` in `frame-protection.ts` too
- **Fixed at build time:** changing `BACKEND_URL` at `next start` does not move the rewrite

### 3. Environment Variables

Show the user the contents to paste into the `.env` files; the agent does not write `.env` (agent edits are hook-blocked). Document placeholders in `.env.example`/`.env.default`.

#### Frontend `.env`

Show `<skill-dir>/full-stack-pairing/template/frontend-env.txt` to the user to paste into the frontend `.env`.

> **Security**: Next.js has **no** `NEXT_PUBLIC_*` backend variable. The browser uses the fixed same-origin path `API_ROUTES.BACKEND` (`/api/external`). The real backend address goes only in `BACKEND_URL`, which the rewrite and server code read and the client bundle never contains.

> **Port alignment**: FastAPI defaults to `8000`; NestJS, Vite (template-configured), and Next.js all default to `3000`. When pairing NestJS with either frontend, move NestJS (`PORT=3001`) and point the proxy target at it.

### 4. Frontend HTTP Client

Both templates ship an abstract `FetchClient` whose `request()` is `protected` — subclass it and expose one typed public method per backend endpoint (`getHealth()` below hits the `/health` route both backend scaffolds ship).

#### Vite + React

`ApiClient` is the **one** backend client class in the SPA — this is its only definition. Feature services extend it (`templatecentral:add (feature)`); `templatecentral:add (auth)` adds cookie `credentials` + `X-CSRF-Token` on non-GET, so every subclass inherits browser auth.

Copy `<skill-dir>/full-stack-pairing/template/vite-react/src/lib/clients/api-client.ts` to `src/lib/clients/api-client.ts`.

#### Next.js

Server-side only (route handlers, server components). Reach for `createAxiosClient` only for mTLS / pinning / interceptor chains, per `src/integrations/factories.ts`.

Copy `<skill-dir>/full-stack-pairing/template/nextjs/src/integrations/clients/backend-client.ts` to `src/integrations/clients/backend-client.ts`.

**Server calls on behalf of the signed-in user** forward the browser's cookies, and echo the `XSRF-TOKEN` cookie as `X-CSRF-Token` on a non-GET:

Copy `<skill-dir>/full-stack-pairing/template/nextjs/src/lib/session.ts` to `src/lib/session.ts`.

**Client components** call the same-origin path with this helper (`FetchClient` is server-only); `fetch`'s default `credentials: 'same-origin'` sends the session cookie:

Copy `<skill-dir>/full-stack-pairing/template/nextjs/src/lib/clients/backend-browser.ts` to `src/lib/clients/backend-browser.ts`.

### 5. Browser Auth: Enable Backend Cookie Mode

Backend auth reads only `Authorization: Bearer` by default; the Vite auth skill sends the session cookie plus `X-CSRF-Token`. **When auth exists on both sides, apply the backend auth skill's "Browser Client (Cookie Mode)" section** — otherwise every guarded route returns 401 to the SPA:

| Frontend | Enable cookie mode on the backend? |
|----------|-----------------------------------|
| Vite + React | **Always** (once both sides have auth) |
| Next.js | When the backend owns the user session: client components then call it with that session through `API_ROUTES.BACKEND` (`backendFetch`, Step 4), and server code forwards the same cookies (`getCurrentUser`). Not needed if Next keeps its own auth and makes only service-to-service calls to `BACKEND_URL` |

Cookie mode gives the contract the Vite auth service targets: `POST /auth/session` (204 + cookies), `GET /auth/me`, `POST /auth/logout`, with `X-CSRF-Token` required on every other cookie-authenticated non-GET. The session cookie is `HttpOnly`, `Secure` (off only in dev), `SameSite=Strict`, `Path=/`, `__Host-` outside dev; the CSRF token is HMAC-signed and session-bound. Bearer keeps working. Then:

- **Same-origin is required:** the SPA calls `VITE_API_BASE_URL=/api` (Vite proxy / nginx forwards); a Next.js app calls `/api/external` (rewrite forwards). `XSRF-TOKEN` is host-only, so a cross-host SPA cannot read it and every non-GET 403s. Do not "fix" that with `SameSite=None`, a `Domain` attribute or credentialed CORS
- Every SPA call goes through `ApiClient` (Step 4); the Vite auth skill makes it send `credentials: 'include'` and, on every non-GET, `X-CSRF-Token` from `csrfHeader()`. A raw `fetch` that bypasses it gets 401/403

### 6. Production Deployment

Route `/api` to the backend from the frontend's own origin.

#### Vite + React — `nginx.conf.template`

Add inside the `server` block, next to `location /` (the scaffold marks the spot). Set `BACKEND_URL` (e.g. `http://api:8000`, no trailing slash) on the frontend container; nginx refuses to start without it:

Insert `<skill-dir>/full-stack-pairing/template/vite-react/nginx-api-location.conf` into the `server` block of the project's `nginx.conf.template`, next to `location /`; never replace the file.

Add nginx's IP/CIDR to the backend's `TRUST_PROXY`, or rate limits and logs see nginx's address for every client.

#### Next.js

The `rewrites` from Step 2 already run in production; set `BACKEND_URL` in the build environment. Any ingress (ALB, Traefik) in front stays unchanged. For `TRUST_PROXY` with Next as a hop, see the `X-Forwarded-For` caveat in Step 2.

## Rules

- Never hardcode the backend address or put it in `NEXT_PUBLIC_*` / `VITE_*` (Step 3).
