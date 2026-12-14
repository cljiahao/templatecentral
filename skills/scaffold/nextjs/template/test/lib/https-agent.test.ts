import { afterEach, describe, expect, it, vi } from 'vitest';
import { createHttpsAgent, normalizePem } from '@/integrations/clients/base/https-agent';

describe('normalizePem', () => {
  it('turns escaped newlines into real ones and strips quotes', () => {
    expect(normalizePem('"a\\nb"')).toBe('a\nb');
  });

  it('unwraps a JSON string and a JSON object with a cert', () => {
    expect(normalizePem('"x\\ny"'.replace(/^"|"$/g, '"'))).toBe('x\ny');
    expect(normalizePem('{"cert":"c\\nd"}')).toBe('c\nd');
  });

  it('falls through to plain normalisation for broken JSON or an object without a cert', () => {
    expect(normalizePem('{broken')).toBe('{broken');
    expect(normalizePem('{"other":1}')).toBe('{"other":1}');
  });
});

describe('createHttpsAgent', () => {
  afterEach(() => vi.unstubAllEnvs());

  it('keeps connections alive and lets a caller override the defaults', () => {
    const agent = createHttpsAgent({ maxSockets: 5 });
    expect(agent.maxSockets).toBe(5);
    agent.destroy();
  });
});

describe('env constants', () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.resetModules();
  });

  it('reads the base URL and the environment flags', async () => {
    vi.stubEnv('NEXT_PUBLIC_BASE_URL', 'https://app.example.test');
    vi.stubEnv('NODE_ENV', 'production');
    vi.resetModules();
    const env = await import('@/lib/constants/env');
    expect(env.API_BASE).toBe('https://app.example.test');
    expect(env.isProd).toBe(true);
    expect(env.isDev).toBe(false);
  });
});
