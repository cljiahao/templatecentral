// src/lib/session.ts — server-only: server components, layouts, route handlers
import 'server-only';
import { cookies } from 'next/headers';

export async function getCurrentUser(): Promise<{ id: string | number; email: string } | null> {
  const backendUrl = process.env.BACKEND_URL;
  if (!backendUrl) throw new Error('BACKEND_URL is not set — required for server-side backend calls');
  const res = await fetch(`${backendUrl}/auth/me`, {
    headers: { cookie: (await cookies()).toString() },
    cache: 'no-store',
    signal: AbortSignal.timeout(10_000),
  });
  return res.ok ? res.json() : null;
}
