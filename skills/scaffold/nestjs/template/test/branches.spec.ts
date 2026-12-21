import { ZodSerializationException } from 'nestjs-zod';
import { expect, it, vi } from 'vitest';
import { ZodError } from 'zod';
import { HttpExceptionFilter } from '../src/common/filters/http-exception.filter';

it('logs a serialisation failure, zod or not, and answers', () => {
  const reply = { status: vi.fn().mockReturnValue({ send: vi.fn() }) };
  const host = { switchToHttp: () => ({ getResponse: () => reply }) };
  vi.spyOn(process.stderr, 'write').mockImplementation(() => true);
  const error = new ZodSerializationException(new ZodError([]));
  const run = () => new HttpExceptionFilter().catch(error, host as never);
  run();
  vi.spyOn(error, 'getZodError').mockReturnValue(0);
  run();
  expect(reply.status).toHaveBeenCalledTimes(2);
});
