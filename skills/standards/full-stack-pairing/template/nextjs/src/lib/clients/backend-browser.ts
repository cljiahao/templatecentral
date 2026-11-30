// src/lib/clients/backend-browser.ts — 'use client' callers only
import { API_ROUTES } from '@/lib/constants/routes';

function csrfHeader(): Record<string, string> {
  const token = document.cookie
    .split('; ')
    .find((c) => c.startsWith('XSRF-TOKEN='))
    ?.slice('XSRF-TOKEN='.length);
  return token ? { 'X-CSRF-Token': decodeURIComponent(token) } : {};
}

export function backendFetch(path: string, init: RequestInit = {}): Promise<Response> {
  const method = (init.method ?? 'GET').toUpperCase();
  const headers = new Headers(init.headers);
  if (method !== 'GET' && method !== 'HEAD') {
    for (const [k, v] of Object.entries(csrfHeader())) headers.set(k, v);
  }
  return fetch(`${API_ROUTES.BACKEND}/${path}`, { ...init, method, headers });
}
