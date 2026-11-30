// src/integrations/clients/backend-client.ts
import { FetchClient } from './base/fetch-client';

class BackendClient extends FetchClient {
  getHealth(): Promise<{ status: string }> {
    return this.request('health');
  }
}

let client: BackendClient | undefined;

// Resolved on first use: next build evaluates route modules, so a module-scope throw fails builds where BACKEND_URL is only set at runtime; fail loudly, as a relative fallback has no origin server-side.
export function getBackendClient(): BackendClient {
  const backendUrl = process.env.BACKEND_URL;
  if (!backendUrl) {
    throw new Error('BACKEND_URL is not set — required for server-side backend calls');
  }
  client ??= new BackendClient(backendUrl, {});
  return client;
}
