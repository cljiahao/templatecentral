import { afterEach, describe, expect, it, vi } from 'vitest';

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

describe('getApiBaseUrl', () => {
  it('throws when VITE_API_BASE_URL is not set', async () => {
    vi.stubEnv('VITE_API_BASE_URL', '');
    vi.resetModules();
    const { getApiBaseUrl } = await import('./env');
    expect(() => getApiBaseUrl()).toThrow('VITE_API_BASE_URL is not set');
  });

  it('returns the configured URL', async () => {
    vi.stubEnv('VITE_API_BASE_URL', 'https://api.example.test');
    vi.resetModules();
    const { getApiBaseUrl } = await import('./env');
    expect(getApiBaseUrl()).toBe('https://api.example.test');
  });
});
