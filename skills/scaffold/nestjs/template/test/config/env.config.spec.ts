import { afterEach, describe, expect, it, vi } from 'vitest';

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

describe('env.config', () => {
  it('reads defaults and splits CLIENT_URL on commas', async () => {
    vi.stubEnv('CLIENT_URL', 'http://a.test, http://b.test');
    vi.stubEnv('PROJECT_NAME', '');
    vi.resetModules();
    const { appConfig, serviceConfig } = await import('../../src/config/env.config');
    expect(serviceConfig.CLIENT_URL).toEqual(['http://a.test', 'http://b.test']);
    expect(appConfig.PROJECT_NAME).toBe('My Project');
  });

  it('refuses to start on an invalid environment', async () => {
    vi.stubEnv('PORT', 'not-a-port');
    vi.resetModules();
    await expect(import('../../src/config/env.config')).rejects.toThrow(
      'Invalid environment configuration'
    );
  });
});
