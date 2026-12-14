import { beforeEach, describe, expect, it, vi } from 'vitest';

const cfg = vi.hoisted(() => ({
  appConfig: { ENVIRONMENT: 'dev', EMBED_PARENT_ORIGIN: undefined as string | undefined },
  serviceConfig: { CLIENT_URL: ['http://localhost:3000'] },
}));
vi.mock('../../src/config/env.config', () => cfg);

import { setupCors, setupSecurity } from '../../src/config/setups/security.setup';

function fakeApp() {
  const fastify = { register: vi.fn().mockResolvedValue(undefined), addHook: vi.fn() };
  const app = { getHttpAdapter: () => ({ getInstance: () => fastify }), enableCors: vi.fn() };
  return { app: app as never, fastify, raw: app };
}

function helmetOptions(fastify: { register: ReturnType<typeof vi.fn> }) {
  return fastify.register.mock.calls[0]?.[1] as {
    frameguard: unknown;
    contentSecurityPolicy: { directives: Record<string, unknown> };
  };
}

describe('setupSecurity', () => {
  beforeEach(() => {
    cfg.appConfig.ENVIRONMENT = 'dev';
    cfg.appConfig.EMBED_PARENT_ORIGIN = undefined;
  });

  it('omits frame protection in dev', async () => {
    const { app, fastify } = fakeApp();
    await setupSecurity(app);
    const options = helmetOptions(fastify);
    expect(options.frameguard).toBe(false);
    expect(options.contentSecurityPolicy.directives['frame-ancestors']).toBeNull();
  });

  it('denies framing outside dev when no portal origin is set', async () => {
    cfg.appConfig.ENVIRONMENT = 'prod';
    const { app, fastify } = fakeApp();
    await setupSecurity(app);
    const options = helmetOptions(fastify);
    expect(options.frameguard).toEqual({ action: 'deny' });
    expect(options.contentSecurityPolicy.directives['frame-ancestors']).toEqual(["'none'"]);
  });

  it('allows only the portal origin outside dev', async () => {
    cfg.appConfig.ENVIRONMENT = 'prod';
    cfg.appConfig.EMBED_PARENT_ORIGIN = 'https://portal.example.com';
    const { app, fastify } = fakeApp();
    await setupSecurity(app);
    const options = helmetOptions(fastify);
    expect(options.frameguard).toBe(false);
    expect(options.contentSecurityPolicy.directives['frame-ancestors']).toEqual([
      'https://portal.example.com',
    ]);
  });

  it('adds the cache and permissions headers on every response', async () => {
    const { app, fastify } = fakeApp();
    await setupSecurity(app);
    const hook = fastify.addHook.mock.calls[0]?.[1] as (
      req: unknown,
      reply: { header: ReturnType<typeof vi.fn> },
      payload: string
    ) => Promise<string>;
    const reply = { header: vi.fn() };
    await expect(hook({}, reply, 'body')).resolves.toBe('body');
    expect(reply.header).toHaveBeenCalledTimes(2);
  });
});

describe('setupCors', () => {
  it('enables CORS for the configured client origins', () => {
    const { app, raw } = fakeApp();
    setupCors(app);
    expect(raw.enableCors).toHaveBeenCalledWith(
      expect.objectContaining({ origin: ['http://localhost:3000'], credentials: true })
    );
  });
});
