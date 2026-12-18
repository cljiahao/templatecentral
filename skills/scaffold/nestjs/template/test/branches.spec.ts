import { Logger } from '@nestjs/common';
import { ZodSerializationException } from 'nestjs-zod';
import { expect, it, vi } from 'vitest';
import { ZodError } from 'zod';
import { HttpExceptionFilter } from '../src/common/filters/http-exception.filter';

it('logs a serialisation failure, zod or not, and answers', () => {
  const reply = { status: vi.fn().mockReturnValue({ send: vi.fn() }) };
  const host = { switchToHttp: () => ({ getResponse: () => reply }) } as never;
  const logged = vi.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
  const error = new ZodSerializationException(new ZodError([]));
  const run = () => new HttpExceptionFilter().catch(error, host);
  run();
  vi.spyOn(error, 'getZodError').mockReturnValue(0);
  run();
  expect(reply.status).toHaveBeenCalledTimes(2);
  expect(logged).toHaveBeenCalledTimes(3);
});
