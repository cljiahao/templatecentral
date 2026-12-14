import { BadRequestException, HttpException, InternalServerErrorException } from '@nestjs/common';
import { ZodSerializationException } from 'nestjs-zod';
import { describe, expect, it, vi } from 'vitest';
import { ZodError } from 'zod';
import { HTTP_STATUS_MESSAGES } from '../../src/common/constants';
import { HttpExceptionFilter } from '../../src/common/filters/http-exception.filter';

function run(exception: HttpException) {
  const send = vi.fn();
  const status = vi.fn(() => ({ send }));
  const host = { switchToHttp: () => ({ getResponse: () => ({ status }) }) };
  new HttpExceptionFilter().catch(exception, host as never);
  return { status, send };
}

describe('HttpExceptionFilter', () => {
  it('passes a client error message through', () => {
    const { status, send } = run(new BadRequestException('bad input'));
    expect(status).toHaveBeenCalledWith(400);
    expect(send).toHaveBeenCalledWith({ statusCode: 400, message: 'bad input' });
  });

  it('hides the message of a server error', () => {
    const { status, send } = run(new InternalServerErrorException('db password leaked'));
    expect(status).toHaveBeenCalledWith(500);
    expect(send).toHaveBeenCalledWith({
      statusCode: 500,
      message: HTTP_STATUS_MESSAGES.INTERNAL_ERROR,
    });
  });

  it('logs a response serialisation failure with a zod error and still answers', () => {
    const exception = new ZodSerializationException(new ZodError([]));
    const { send } = run(exception);
    expect(send).toHaveBeenCalledTimes(1);
  });

  it('answers a serialisation failure whose cause is not a zod error', () => {
    const exception = new ZodSerializationException(new ZodError([]));
    vi.spyOn(exception, 'getZodError').mockReturnValue(new Error('other') as never);
    const { send } = run(exception);
    expect(send).toHaveBeenCalledTimes(1);
  });
});
