import { afterEach, expect, it } from 'vitest';
import { createApp } from '../src/app.factory';
import { appConfig, serviceConfig } from '../src/config';

const [origin = ''] = serviceConfig.CLIENT_URL;
const original = { ...appConfig };
let app: Awaited<ReturnType<typeof createApp>>['app'] | undefined;

type Config = Partial<typeof appConfig>;

async function request(url: string, headers: Record<string, string>, set: Config = {}) {
  Object.assign(appConfig, set);
  app = (await createApp()).app;
  const instance = app.getHttpAdapter().getInstance();
  instance.get('/__client-ip', (req) => ({ ip: req.ip }));
  await instance.ready();
  return app.inject({ method: 'GET', url, headers });
}

afterEach(async () => {
  Object.assign(appConfig, original);
  await app?.close();
});

it.each([
  [origin, origin, 'dev', 200],
  ['https://unlisted.invalid', undefined, 'prod', 404],
] as const)('GET /health from %s: CORS %s in %s, docs %s', async (from, granted, env, docs) => {
  const res = await request('/health', { origin: from }, { ENVIRONMENT: env });
  expect([res.statusCode, res.payload]).toEqual([200, '{"status":"ok"}']);
  expect(res.headers['x-content-type-options']).toBe('nosniff');
  expect(res.headers['access-control-allow-origin']).toBe(granted);
  expect((await app?.inject('/docs-json'))?.statusCode).toBe(docs);
});

it.each([
  [undefined, false],
  ['loopback', true],
  ['*', true],
])('TRUST_PROXY=%s honours X-Forwarded-For: %s', async (TRUST_PROXY, honoured) => {
  const xff = { 'x-forwarded-for': '203.0.113.9' };
  const result = await request('/__client-ip', xff, { TRUST_PROXY });
  expect(result.json<{ ip: string }>().ip === '203.0.113.9').toBe(honoured);
});
