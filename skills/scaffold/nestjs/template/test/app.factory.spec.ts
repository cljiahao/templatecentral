import { afterEach, expect, it } from 'vitest';
import { NestFastifyApplication } from '@nestjs/platform-fastify';
import { createApp } from '../src/app.factory';
import { appConfig, serviceConfig } from '../src/config';

const [origin = ''] = serviceConfig.CLIENT_URL;
const clientIp = '203.0.113.9';
const original = { ...appConfig };
let app: NestFastifyApplication | undefined;

type Overrides = Partial<typeof appConfig>;

async function request(url: string, headers: Record<string, string>, set: Overrides = {}) {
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
  [origin, origin, 'dev'],
  ['https://unlisted.invalid', undefined, 'prod'],
] as const)('GET /health from %s: CORS grants %s, in %s', async (from, granted, env) => {
  const res = await request('/health', { origin: from }, { ENVIRONMENT: env });
  expect([res.statusCode, res.payload]).toEqual([200, '{"status":"ok"}']);
  expect(res.headers['x-content-type-options']).toBe('nosniff');
  expect(res.headers['access-control-allow-origin']).toBe(granted);
});

it.each([
  [undefined, false],
  ['loopback', true],
  ['*', true],
])('TRUST_PROXY=%s honours X-Forwarded-For: %s', async (TRUST_PROXY, honoured) => {
  const result = await request('/__client-ip', { 'x-forwarded-for': clientIp }, { TRUST_PROXY });
  expect(result.json<{ ip: string }>().ip === clientIp).toBe(honoured);
});
