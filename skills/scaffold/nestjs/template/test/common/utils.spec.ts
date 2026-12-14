import { describe, expect, it } from 'vitest';
import { addMinutes, isExpired, toISOString } from '../../src/common/utils/date.utils';
import { convertStrToList } from '../../src/common/utils/string.utils';

describe('date utils', () => {
  it('formats a given date and defaults to now', () => {
    expect(toISOString(new Date('2026-01-02T03:04:05.000Z'))).toBe('2026-01-02T03:04:05.000Z');
    expect(toISOString()).toMatch(/^\d{4}-\d{2}-\d{2}T/);
  });

  it('adds minutes to a date', () => {
    expect(addMinutes(new Date('2026-01-01T00:00:00.000Z'), 5).toISOString()).toBe(
      '2026-01-01T00:05:00.000Z'
    );
  });

  it('tells a past date from a future one', () => {
    expect(isExpired(new Date(Date.now() - 1000))).toBe(true);
    expect(isExpired(new Date(Date.now() + 60_000))).toBe(false);
  });
});

describe('convertStrToList', () => {
  it('returns undefined for an empty or missing value', () => {
    expect(convertStrToList(undefined, ',')).toBeUndefined();
    expect(convertStrToList('', ',')).toBeUndefined();
  });

  it('splits, trims and drops empty entries', () => {
    expect(convertStrToList(' a, b ,,c ', ',')).toEqual(['a', 'b', 'c']);
  });
});
