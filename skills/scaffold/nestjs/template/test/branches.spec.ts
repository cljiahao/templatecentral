import { ZodSerializationException } from 'nestjs-zod';
import { expect, it, vi } from 'vitest';
import { ZodError } from 'zod';
import { HttpExceptionFilter } from '../src/common/filters/http-exception.filter';
import { toISOString } from '../src/common/utils/date.utils';
import { convertStrToList } from '../src/common/utils/string.utils';

it('defaults the date to now and trims a list, empty input gives undefined', () => {
  expect(toISOString()).toMatch(/^\d{4}-/);
  expect(convertStrToList(' a, ,b ', ',')).toEqual(['a', 'b']);
  expect(convertStrToList('', ',')).toBeUndefined();
});

it('logs a serialisation failure, zod or not, and answers', () => {
  const reply = { status: vi.fn().mockReturnValue({ send: vi.fn() }) };
  const host = { switchToHttp: () => ({ getResponse: () => reply }) } as never;
  const error = new ZodSerializationException(new ZodError([]));
  const run = () => new HttpExceptionFilter().catch(error, host);
  run();
  vi.spyOn(error, 'getZodError').mockReturnValue(0);
  run();
  expect(reply.status).toHaveBeenCalledTimes(2);
});
