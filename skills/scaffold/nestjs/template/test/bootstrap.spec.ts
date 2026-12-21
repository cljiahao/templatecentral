import { expect, it, vi } from 'vitest';
import { bootstrap, runBootstrap } from '../src/bootstrap';
import { appConfig } from '../src/config';

it.each([true, false])('listens on all interfaces, docs logged: %s', async (docs) => {
  const listen = vi.fn().mockResolvedValue(undefined);
  const log = vi.fn();
  const created = { app: { listen }, logger: { log }, docsEnabled: docs };
  await bootstrap(() => Promise.resolve(created as never));
  expect(listen).toHaveBeenCalledWith(appConfig.PORT, '0.0.0.0');
  expect(log).toHaveBeenCalledTimes(docs ? 2 : 1);
});

it('logs the failure and exits with code 1 when startup rejects', async () => {
  const exit = vi.fn();
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
  await runBootstrap(() => Promise.reject(new Error('boom')), exit);
  expect(exit).toHaveBeenCalledWith(1);
});

it('main.ts starts the app through runBootstrap', async () => {
  const start = vi.fn();
  vi.doMock('../src/bootstrap', () => ({ runBootstrap: start }));
  await import('../src/main.js');
  expect(start).toHaveBeenCalledTimes(1);
});
