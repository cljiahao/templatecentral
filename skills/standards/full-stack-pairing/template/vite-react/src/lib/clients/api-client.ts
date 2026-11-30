// src/lib/clients/api-client.ts
import { FetchClient } from './fetch-client';
import { getApiBaseUrl } from '@/lib/constants/env';

export class ApiClient extends FetchClient {
  constructor() {
    // getApiBaseUrl() throws if VITE_API_BASE_URL is missing: construct clients lazily, never at module scope, or the throw blanks the page.
    super(getApiBaseUrl(), {});
  }

  getHealth(): Promise<{ status: string }> {
    return this.request('health');
  }
}
