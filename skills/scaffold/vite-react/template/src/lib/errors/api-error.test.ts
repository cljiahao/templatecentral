import { describe, expect, it } from 'vitest';
import { APIError } from './api-error';

describe('APIError message', () => {
  it('uses a non-blank string as is, trimmed', () => {
    expect(new APIError({ data: '  nope  ' }).message).toBe('nope');
  });

  it('uses the message of an Error', () => {
    expect(new APIError({ data: new Error('boom') }).message).toBe('boom');
  });

  it('prefers message, then error, from an object', () => {
    expect(new APIError({ data: { message: ' first ', error: 'second' } }).message).toBe('first');
    expect(new APIError({ data: { message: '   ', error: 'second' } }).message).toBe('second');
  });

  it('serialises an object with no usable text', () => {
    expect(new APIError({ data: { code: 7 } }).message).toBe('{"code":7}');
  });

  it('falls back when the object cannot be serialised', () => {
    const loop: Record<string, unknown> = {};
    loop['self'] = loop;
    expect(new APIError({ data: loop }).message).toBe('[unserializable]');
  });

  it('stringifies other values and a blank string', () => {
    expect(new APIError({ data: 42 }).message).toBe('42');
    expect(new APIError({ data: '   ' }).message).toBe('   ');
  });

  it('defaults the status to 500 and keeps a given one', () => {
    expect(new APIError().statusCode).toBe(500);
    expect(new APIError({ statusCode: 404, data: 'x' }).statusCode).toBe(404);
  });
});
